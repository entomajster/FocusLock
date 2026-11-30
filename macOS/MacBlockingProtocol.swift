import Foundation
import Security

struct MacAppRule: Codable, Equatable, Identifiable {
    let name: String
    let bundlePath: String
    let executablePath: String
    let signing: SigningIdentity?

    var id: String { bundlePath }

    var isValid: Bool {
        guard !name.isEmpty, name.utf8.count <= 512,
              bundlePath.hasPrefix("/"), bundlePath.lowercased().hasSuffix(".app"),
              executablePath.hasPrefix(bundlePath + "/Contents/MacOS/"),
              executablePath.utf8.count < 4096,
              !executablePath.contains("\0") else { return false }
        let components = executablePath.split(separator: "/")
        return !components.contains(".") && !components.contains("..")
    }

    func matches(path: String, signing identity: SigningIdentity?) -> Bool {
        path == executablePath || (signing != nil && signing == identity)
    }
}

struct SigningIdentity: Codable, Equatable {
    let identifier: String
    let team: String

    static func at(_ url: URL) -> SigningIdentity? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
              let code else { return nil }

        var information: CFDictionary?
        let flags = SecCSFlags(rawValue: UInt32(kSecCSSigningInformation))
        guard SecCodeCopySigningInformation(code, flags, &information) == errSecSuccess,
              let values = information as? [String: Any],
              let identifier = values[kSecCodeInfoIdentifier as String] as? String,
              !identifier.isEmpty else { return nil }

        return SigningIdentity(
            identifier: identifier,
            team: (values[kSecCodeInfoTeamIdentifier as String] as? String) ?? ""
        )
    }
}

struct MacStartRequest: Codable {
    let minutes: Int
    let apps: [MacAppRule]
}

enum MacProtection: String, Codable {
    case starting
    case ready
    case needsFullDiskAccess
    case needsEntitlement
    case unavailable
}

struct MacBlockResponse: Codable {
    let protection: MacProtection
    let session: FocusSession?
    let message: String?
}

@objc protocol MacBlockingService {
    func status(reply: @escaping (Data) -> Void)
    func start(_ request: Data, reply: @escaping (Data) -> Void)
}

enum MacLink {
    static func value(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
    }

    static var machService: String { value("FocusLockMachService") }
    static var appID: String { value("FocusLockHostIdentifier") }
    static var extensionID: String { value("FocusLockExtensionIdentifier") }

    static func requirement(for identifier: String) -> String? {
        let team = value("FocusLockTeamIdentifier")
        guard team.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil,
              identifier.range(of: "^[A-Za-z0-9.-]+$", options: .regularExpression) != nil else {
            return nil
        }
        // Both peers verify which signed binary is on the other end.
        return "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\" and identifier \"\(identifier)\""
    }
}
