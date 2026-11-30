import AppKit
import Combine
import Foundation
import SystemExtensions
import UniformTypeIdentifiers

@MainActor
final class FocusModel: NSObject, ObservableObject, OSSystemExtensionRequestDelegate {
    @Published private(set) var access: FocusAccess = .checking
    @Published private(set) var session: FocusSession?
    @Published private(set) var isBusy = false
    @Published var message: String?
    @Published private(set) var apps: [MacAppRule] = [] {
        didSet {
            message = nil
            if let data = try? JSONEncoder().encode(apps) {
                UserDefaults.standard.set(data, forKey: Self.appsKey)
            }
        }
    }

    private static let appsKey = "selectedApplications"
    private var protection: MacProtection?
    private var activationDetail: String?
    private var pendingActivation: OSSystemExtensionRequest?

    override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: Self.appsKey),
           let saved = try? JSONDecoder().decode([MacAppRule].self, from: data) {
            apps = saved.filter(\.isValid)
        }
    }

    var hasSelection: Bool { !apps.isEmpty }
    var selectionIssue: String? { apps.count > 50 ? "Choose up to 50 apps." : nil }

    func refresh() async {
        guard !isBusy else { return }
        do {
            let state = try await MacExtensionClient.status()
            guard !isBusy else { return }
            apply(state)
        } catch {
            guard !isBusy else { return }
            protection = nil
            let detail = activationDetail
                ?? "Install the system extension and approve it in System Settings to block apps before they open."
            if let problem = error as? MacExtensionClient.Issue, case .signing = problem {
                access = .required(title: "Sign the Mac app", detail: error.localizedDescription, button: nil)
            } else {
                access = .required(title: "Enable launch blocking", detail: detail, button: "Enable protection")
            }
            if let current = session, current.endsAt <= Date() {
                session = nil
            }
        }
    }

    func enableAccess() async {
        if protection == .needsFullDiskAccess {
            openSystemSettings()
            return
        }
        if pendingActivation != nil {
            openSystemSettings()
            return
        }
        let request = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: MacLink.extensionID, queue: .main)
        request.delegate = self
        pendingActivation = request
        message = nil
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    func chooseApps() {
        guard session == nil, !isBusy else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose apps to block"
        panel.prompt = "Add apps"
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.treatsFilePackagesAsDirectories = false
        guard panel.runModal() == .OK else { return }

        var additions: [MacAppRule] = []
        var skipped = false
        for url in panel.urls {
            guard let rule = makeRule(url: url) else {
                skipped = true
                continue
            }
            if !(apps + additions).contains(where: { $0.id == rule.id }) {
                additions.append(rule)
            }
        }
        apps = (apps + additions).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if skipped {
            message = "Choose installed apps with an executable. Focus Lock stays available during sessions."
        }
    }

    func remove(_ rule: MacAppRule) {
        guard session == nil, !isBusy else { return }
        apps.removeAll { $0.id == rule.id }
    }

    func start(minutes: Int) async {
        guard !isBusy, access == .ready, session == nil, hasSelection, selectionIssue == nil else { return }
        isBusy = true
        message = nil
        do {
            let state = try await MacExtensionClient.start(MacStartRequest(minutes: minutes, apps: apps))
            apply(state)
            message = state.message
        } catch {
            message = "Couldn’t confirm the session. \(error.localizedDescription)"
        }
        isBusy = false
        if session == nil { await refresh() }
    }

    private func apply(_ state: MacBlockResponse) {
        protection = state.protection
        session = state.session
        switch state.protection {
        case .ready:
            access = .ready
            activationDetail = nil
        case .starting:
            access = .checking
        case .needsFullDiskAccess:
            access = .required(
                title: "Grant Full Disk Access",
                detail: "In System Settings, open Privacy & Security, select Full Disk Access, and enable the Focus Lock extension.",
                button: "Open System Settings"
            )
        case .needsEntitlement:
            access = .required(
                title: "Endpoint Security entitlement required",
                detail: "Sign the extension with a provisioning profile approved by Apple for Endpoint Security.",
                button: nil
            )
        case .unavailable:
            access = .required(
                title: "Launch blocking unavailable",
                detail: state.message ?? "The extension couldn’t connect to Endpoint Security. Restart the Mac and try again.",
                button: nil
            )
        }
    }

    private func makeRule(url: URL) -> MacAppRule? {
        let path = url.standardizedFileURL.resolvingSymlinksInPath()
        guard let bundle = Bundle(url: path),
              let executable = bundle.executableURL,
              bundle.bundleIdentifier != MacLink.appID,
              path.path != Bundle.main.bundleURL.resolvingSymlinksInPath().path else { return nil }
        let displayName = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? path.deletingPathExtension().lastPathComponent
        let rule = MacAppRule(
            name: displayName,
            bundlePath: path.path,
            executablePath: executable.standardizedFileURL.resolvingSymlinksInPath().path,
            signing: SigningIdentity.at(executable) ?? SigningIdentity.at(path)
        )
        return rule.isValid ? rule : nil
    }

    private func openSystemSettings() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }

    nonisolated func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        Task { @MainActor in
            let detail = "Approve the Focus Lock extension in System Settings, then grant Full Disk Access."
            activationDetail = detail
            access = .required(title: "Approve the system extension", detail: detail, button: "Open System Settings")
        }
    }

    nonisolated func request(
        _ request: OSSystemExtensionRequest,
        actionForReplacingExtension existing: OSSystemExtensionProperties,
        withExtension replacement: OSSystemExtensionProperties
    ) -> OSSystemExtensionRequest.ReplacementAction {
        .replace
    }

    nonisolated func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        Task { @MainActor in
            pendingActivation = nil
            activationDetail = result == .willCompleteAfterReboot
                ? "Restart the Mac to finish enabling the system extension."
                : "Grant Full Disk Access to the Focus Lock extension in System Settings."
            await refresh()
        }
    }

    nonisolated func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        Task { @MainActor in
            pendingActivation = nil
            activationDetail = "Run Focus Lock from Applications and check the signing setup. \(error.localizedDescription)"
            await refresh()
        }
    }
}
