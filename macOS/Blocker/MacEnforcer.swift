import Darwin
import EndpointSecurity
import Foundation
import OSLog

private struct MacBlock: Codable {
    let session: FocusSession
    let apps: [MacAppRule]
}

// Exec authorization reads a snapshot. Storage, XPC, and process inspection
// run on a different queue and never hold this lock.
private final class LiveBlocks {
    private let lock = NSLock()
    private var blocks: [uid_t: MacBlock] = [:]

    func publish(_ value: [uid_t: MacBlock]) {
        lock.withLock { blocks = value }
    }

    func handle(client: OpaquePointer, message: UnsafePointer<es_message_t>) {
        let exec = message.pointee.event.exec
        let target = exec.target.pointee
        let uid = audit_token_to_ruid(target.audit_token)
        let block = lock.withLock { blocks[uid] }
        var deny = false
        if let block, block.session.endsAt > Date() {
            let path = Self.path(target.executable)
            let identifier = Self.string(target.signing_id)
            let signing = identifier.isEmpty ? nil : SigningIdentity(
                identifier: identifier, team: Self.string(target.team_id)
            )
            let script = message.pointee.version >= 2 ? exec.script.map { Self.path($0) } : nil
            deny = block.apps.contains { rule in
                rule.matches(path: path, signing: signing) || rule.executablePath == script
            }
        }

        // Decisions depend on the current session, so each exec is evaluated.
        es_respond_auth_result(client, message, deny ? ES_AUTH_RESULT_DENY : ES_AUTH_RESULT_ALLOW, false)
    }

    private static func path(_ file: UnsafePointer<es_file_t>) -> String {
        file.pointee.path_truncated ? "" : string(file.pointee.path)
    }

    private static func string(_ token: es_string_token_t) -> String {
        guard token.length > 0 else { return "" }
        return String(decoding: UnsafeRawBufferPointer(start: token.data, count: token.length), as: UTF8.self)
    }
}

final class MacEnforcer {
    private let queue = DispatchQueue(label: "FocusLock.MacEnforcer", qos: .userInitiated)
    private let live = LiveBlocks()
    private let logger = Logger(subsystem: "FocusLock", category: "EndpointSecurity")
    private let directory = URL(fileURLWithPath: "/var/db", isDirectory: true)
        .appendingPathComponent(MacLink.extensionID, isDirectory: true)

    private var client: OpaquePointer?
    private var blocks: [uid_t: MacBlock] = [:]
    private var protection: MacProtection = .starting
    private var startupError: String?
    private var retryTimer: DispatchSourceTimer?

    private var stateFile: URL { directory.appendingPathComponent("sessions.json") }

    func launch() {
        queue.async {
            do {
                try self.restore()
            } catch {
                self.logger.error("Could not load stored sessions: \(error.localizedDescription, privacy: .public)")
                self.protection = .unavailable
                self.startupError = "The extension couldn’t read its saved sessions."
                return
            }
            self.connectToEndpointSecurity()
            guard self.client == nil, self.protection != .needsEntitlement else { return }

            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + .seconds(3), repeating: .seconds(3))
            timer.setEventHandler { [weak self] in self?.connectToEndpointSecurity() }
            self.retryTimer = timer
            timer.resume()
        }
    }

    func status(for uid: uid_t, reply: @escaping (Data) -> Void) {
        queue.async { self.respond(to: uid, reply: reply) }
    }

    func start(for uid: uid_t, request: Data, reply: @escaping (Data) -> Void) {
        queue.async {
            do {
                try self.startSession(uid: uid, data: request)
                self.respond(to: uid, reply: reply)
            } catch {
                self.respond(to: uid, message: error.localizedDescription, reply: reply)
            }
        }
    }

    private func restore() throws {
        let files = FileManager.default
        do {
            try files.createDirectory(
                at: directory, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            // Validate an existing directory before using it as root.
        }
        let attributes = try files.attributesOfItem(atPath: directory.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == 0,
              (attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700 else {
            throw Issue.storage
        }

        do {
            let saved = try JSONDecoder().decode([uid_t: MacBlock].self, from: Data(contentsOf: stateFile))
            blocks = saved.filter { $0.value.session.endsAt > Date() }
            live.publish(blocks)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // A new installation has no session history.
        }
    }

    private func connectToEndpointSecurity() {
        guard client == nil, protection != .needsEntitlement else { return }
        var connection: OpaquePointer?
        let result = es_new_client(&connection) { [live] client, message in
            live.handle(client: client, message: message)
        }
        switch result {
        case ES_NEW_CLIENT_RESULT_ERR_NOT_PERMITTED:
            protection = .needsFullDiskAccess
        case ES_NEW_CLIENT_RESULT_ERR_NOT_ENTITLED:
            protection = .needsEntitlement
            retryTimer?.cancel()
            retryTimer = nil
        case ES_NEW_CLIENT_RESULT_SUCCESS:
            guard let connection else {
                protection = .unavailable
                return
            }
            var event = ES_EVENT_TYPE_AUTH_EXEC
            guard es_subscribe(connection, &event, 1) == ES_RETURN_SUCCESS else {
                es_delete_client(connection)
                protection = .unavailable
                return
            }
            client = connection
            protection = .ready
            retryTimer?.cancel()
            retryTimer = nil
        default:
            protection = .unavailable
            logger.error("Endpoint Security client error: \(result.rawValue)")
        }
    }

    private func startSession(uid: uid_t, data: Data) throws {
        guard protection == .ready else { throw Issue.unavailable }
        guard activeBlock(for: uid) == nil else { throw Issue.alreadyActive }
        guard data.count <= 256 * 1024,
              let request = try? JSONDecoder().decode(MacStartRequest.self, from: data),
              (FocusLength.minimum...FocusLength.maximum).contains(request.minutes),
              (1...50).contains(request.apps.count),
              Set(request.apps.map(\.executablePath)).count == request.apps.count,
              request.apps.allSatisfy({ $0.isValid && $0.signing?.identifier != MacLink.appID }) else {
            throw Issue.invalidSelection
        }

        let session = FocusSession(minutes: request.minutes, appCount: request.apps.count)
        var proposed = blocks.filter { $0.value.session.endsAt > session.startedAt }
        proposed[uid] = MacBlock(session: session, apps: request.apps)

        // Deny launches while checking that apps from before the session have quit.
        live.publish(proposed)
        do {
            if let app = try runningApp(user: uid, from: request.apps) {
                throw Issue.appRunning(app.name)
            }
            guard session.endsAt > Date() else { throw Issue.unavailable }
            try JSONEncoder().encode(proposed).write(to: stateFile, options: .atomic)
            blocks = proposed
        } catch {
            live.publish(blocks)
            throw error
        }
    }

    private func runningApp(user: uid_t, from apps: [MacAppRule]) throws -> MacAppRule? {
        let estimate = proc_listpids(UInt32(PROC_UID_ONLY), user, nil, 0)
        guard estimate > 0 else { throw Issue.processList }
        let capacity = Int(estimate) / MemoryLayout<pid_t>.stride + 256
        var pids = [pid_t](repeating: 0, count: capacity)
        let byteCount = pids.withUnsafeMutableBytes { buffer in
            proc_listpids(UInt32(PROC_UID_ONLY), user, buffer.baseAddress, Int32(buffer.count))
        }
        guard byteCount > 0, Int(byteCount) < capacity * MemoryLayout<pid_t>.stride else {
            throw Issue.processList
        }

        var path = [CChar](repeating: 0, count: 4 * Int(PATH_MAX))
        for pid in pids.prefix(Int(byteCount) / MemoryLayout<pid_t>.stride) where pid > 0 {
            let length = path.withUnsafeMutableBufferPointer {
                proc_pidpath(pid, $0.baseAddress, UInt32($0.count))
            }
            guard length > 0 else { continue }
            let executable = String(cString: path)
            if let app = apps.first(where: { $0.executablePath == executable }) {
                return app
            }
            if executable.range(of: ".app/Contents/MacOS/", options: .caseInsensitive) != nil,
               let signing = SigningIdentity.at(URL(fileURLWithPath: executable)),
               let app = apps.first(where: { $0.signing == signing }) {
                return app
            }
        }
        return nil
    }

    private func activeBlock(for uid: uid_t) -> MacBlock? {
        guard let block = blocks[uid], block.session.endsAt > Date() else { return nil }
        return block
    }

    private func respond(to uid: uid_t, message: String? = nil, reply: (Data) -> Void) {
        let response = MacBlockResponse(
            protection: protection,
            session: activeBlock(for: uid)?.session,
            message: message ?? startupError
        )
        reply((try? JSONEncoder().encode(response)) ?? Data())
    }

    private enum Issue: LocalizedError {
        case storage
        case unavailable
        case alreadyActive
        case invalidSelection
        case processList
        case appRunning(String)

        var errorDescription: String? {
            switch self {
            case .storage: return "The session directory is unavailable."
            case .unavailable: return "Launch blocking is unavailable. Check protection and try again."
            case .alreadyActive: return "A focus session is already running."
            case .invalidSelection: return "Choose installed apps and a valid session duration."
            case .processList: return "The extension couldn’t check for running apps. Try again."
            case .appRunning(let name): return "Quit \(name) and try again. Save any open work first."
            }
        }
    }
}
