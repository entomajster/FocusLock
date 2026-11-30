import Foundation

enum MacExtensionClient {
    static func status() async throws -> MacBlockResponse {
        try await call(request: nil)
    }

    static func start(_ request: MacStartRequest) async throws -> MacBlockResponse {
        try await call(request: JSONEncoder().encode(request))
    }

    private static func call(request: Data?) async throws -> MacBlockResponse {
        guard !MacLink.machService.isEmpty, let requirement = MacLink.requirement(for: MacLink.extensionID) else {
            throw Issue.signing
        }
        let connection = NSXPCConnection(machServiceName: MacLink.machService, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: MacBlockingService.self)
        connection.setCodeSigningRequirement(requirement)
        connection.resume()
        defer { connection.invalidate() }

        let bytes: Data = try await withCheckedThrowingContinuation { continuation in
            let reply = PendingReply(continuation: continuation)
            guard let service = connection.remoteObjectProxyWithErrorHandler({ error in
                reply.finish(.failure(error))
            }) as? MacBlockingService else {
                reply.finish(.failure(Issue.unavailable))
                return
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + (request == nil ? 3 : 15)) {
                reply.finish(.failure(Issue.timeout))
            }
            if let request {
                service.start(request) { reply.finish(.success($0)) }
            } else {
                service.status { reply.finish(.success($0)) }
            }
        }
        return try JSONDecoder().decode(MacBlockResponse.self, from: bytes)
    }

    private final class PendingReply: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Data, Error>?

        init(continuation: CheckedContinuation<Data, Error>) {
            self.continuation = continuation
        }

        func finish(_ result: Result<Data, Error>) {
            let pending = lock.withLock {
                let pending = continuation
                continuation = nil
                return pending
            }
            pending?.resume(with: result)
        }
    }

    enum Issue: LocalizedError {
        case signing
        case unavailable
        case timeout

        var errorDescription: String? {
            switch self {
            case .signing: return "Build the app and its system extension with the same Apple Developer team."
            case .unavailable: return "The Mac system extension is unavailable."
            case .timeout: return "The Mac system extension took too long to respond."
            }
        }
    }
}
