import Darwin
import Foundation
import OSLog

private final class BlockingSessionService: NSObject, MacBlockingService {
    private let enforcer: MacEnforcer
    private let uid: uid_t

    init(enforcer: MacEnforcer, uid: uid_t) {
        self.enforcer = enforcer
        self.uid = uid
    }

    func status(reply: @escaping (Data) -> Void) {
        enforcer.status(for: uid, reply: reply)
    }

    func start(_ request: Data, reply: @escaping (Data) -> Void) {
        enforcer.start(for: uid, request: request, reply: reply)
    }
}

private final class BlockingListener: NSObject, NSXPCListenerDelegate {
    private let enforcer = MacEnforcer()
    private let listener: NSXPCListener

    init(service: String, hostRequirement: String) {
        listener = NSXPCListener(machServiceName: service)
        super.init()
        listener.setConnectionCodeSigningRequirement(hostRequirement)
        listener.delegate = self
    }

    func run() -> Never {
        listener.resume()
        enforcer.launch()
        dispatchMain()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let uid = connection.effectiveUserIdentifier
        guard uid != 0, uid != uid_t.max else { return false }
        connection.exportedInterface = NSXPCInterface(with: MacBlockingService.self)
        connection.exportedObject = BlockingSessionService(enforcer: enforcer, uid: uid)
        connection.resume()
        return true
    }
}

guard !MacLink.machService.isEmpty, let requirement = MacLink.requirement(for: MacLink.appID) else {
    Logger(subsystem: "FocusLock", category: "EndpointSecurity").error("Missing system extension signing configuration.")
    exit(EXIT_FAILURE)
}

private let blocker = BlockingListener(service: MacLink.machService, hostRequirement: requirement)
blocker.run()
