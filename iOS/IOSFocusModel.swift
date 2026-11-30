import Combine
import FamilyControls
import Foundation

@MainActor
final class FocusModel: ObservableObject {
    @Published private(set) var access: FocusAccess = .checking
    @Published private(set) var session: FocusSession?
    @Published private(set) var isBusy = false
    @Published var message: String?
    @Published var selection: FamilyActivitySelection {
        didSet {
            message = nil
            if let data = try? JSONEncoder().encode(selection) {
                UserDefaults.standard.set(data, forKey: Self.selectionKey)
            }
        }
    }

    private static let selectionKey = "familyActivitySelection"
    private static let authorizedKey = "screenTimeAuthorized"
    private var tryRestoringAccess: Bool
    private var authorizationObservation: AnyCancellable?

    init() {
        let data = UserDefaults.standard.data(forKey: Self.selectionKey)
        selection = data.flatMap { try? JSONDecoder().decode(FamilyActivitySelection.self, from: $0) }
            ?? FamilyActivitySelection(includeEntireCategory: false)
        tryRestoringAccess = UserDefaults.standard.bool(forKey: Self.authorizedKey)
        authorizationObservation = AuthorizationCenter.shared.$authorizationStatus
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    await self?.refresh()
                }
            }
    }

    var hasSelection: Bool {
        !selection.applicationTokens.isEmpty || !selection.categoryTokens.isEmpty
    }

    var selectionIssue: String? { IOSBlocking.selectionIssue(selection) }

    func refresh() async {
        guard !isBusy else { return }
        let status = AuthorizationCenter.shared.authorizationStatus
        if status == .notDetermined, tryRestoringAccess {
            tryRestoringAccess = false
            await enableAccess()
        } else {
            updateState()
        }
    }

    func enableAccess() async {
        guard !isBusy else { return }
        isBusy = true
        message = nil
        tryRestoringAccess = false
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
            UserDefaults.standard.set(true, forKey: Self.authorizedKey)
        } catch {
            message = "Screen Time access is unavailable. \(error.localizedDescription)"
        }
        isBusy = false
        updateState()
    }

    func start(minutes: Int) async {
        guard !isBusy, access == .ready, session == nil, hasSelection, selectionIssue == nil else { return }
        guard AuthorizationCenter.shared.authorizationStatus == .approved else {
            updateState()
            return
        }

        isBusy = true
        message = nil
        let selection = selection
        do {
            let block = try await Task.detached(priority: .userInitiated) {
                try IOSBlocking.start(minutes: minutes, selection: selection)
            }.value
            session = block.session
        } catch {
            message = "Couldn’t start a focus session. \(error.localizedDescription)"
        }
        isBusy = false
        updateState()
    }

    private func updateState() {
        let status = AuthorizationCenter.shared.authorizationStatus
        guard status == .approved else {
            if status == .denied, UserDefaults.standard.bool(forKey: Self.authorizedKey) {
                selection = FamilyActivitySelection(includeEntireCategory: false)
                UserDefaults.standard.removeObject(forKey: Self.authorizedKey)
                try? IOSBlocking.clearAfterRevocation()
            }
            session = nil
            access = .required(
                title: "Connect Screen Time",
                detail: "Allow Screen Time access so iOS can shield the apps you choose.",
                button: "Allow Screen Time access"
            )
            return
        }
        do {
            session = try IOSBlocking.reconcile(restore: true)?.session
            access = .ready
        } catch {
            access = .required(title: "Check Screen Time setup", detail: error.localizedDescription, button: nil)
        }
    }
}
