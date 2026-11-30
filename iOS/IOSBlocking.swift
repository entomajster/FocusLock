import Darwin
import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings

struct IOSBlock: Codable {
    static let activityPrefix = "focus-lock.session."
    let session: FocusSession
    let selection: FamilyActivitySelection

    var activity: DeviceActivityName {
        DeviceActivityName(Self.activityPrefix + session.id.uuidString)
    }
}

enum IOSBlocking {
    private static let store = ManagedSettingsStore(named: .init("focus-lock"))
    // The host serializes schedule registration and uses a file lock for shared state.
    private static let schedulingLock = NSLock()

    static func selectionIssue(_ selection: FamilyActivitySelection) -> String? {
        if !selection.webDomainTokens.isEmpty {
            return "Remove websites from the selection to continue."
        }
        if selection.applicationTokens.count > 50 || selection.categoryTokens.count > 50 {
            return "Choose up to 50 apps and 50 app categories."
        }
        return nil
    }

    static func start(minutes: Int, selection: FamilyActivitySelection) throws -> IOSBlock {
        schedulingLock.lock()
        defer { schedulingLock.unlock() }

        guard (FocusLength.minimum...FocusLength.maximum).contains(minutes),
              selectionIssue(selection) == nil,
              !selection.applicationTokens.isEmpty || !selection.categoryTokens.isEmpty else {
            throw Issue.invalidSelection
        }
        guard try reconcile() == nil else { throw Issue.alreadyActive }

        // Include the complete date so one-time sessions can span midnight.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let start = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.up))
        let session = FocusSession(
            minutes: minutes,
            appCount: selection.applicationTokens.count,
            categoryCount: selection.categoryTokens.count,
            startingAt: start
        )
        let block = IOSBlock(session: session, selection: selection)
        let fields: Set<Calendar.Component> = [.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second]
        let schedule = DeviceActivitySchedule(
            intervalStart: calendar.dateComponents(fields, from: start),
            intervalEnd: calendar.dateComponents(fields, from: session.endsAt),
            repeats: false
        )
        let center = DeviceActivityCenter()
        let oldActivities = center.activities.filter { $0.rawValue.hasPrefix(IOSBlock.activityPrefix) }
        if !oldActivities.isEmpty {
            center.stopMonitoring(oldActivities)
        }
        try center.startMonitoring(block.activity, during: schedule)

        do {
            try withStateFile { file in
                guard Date() < session.endsAt else { throw Issue.scheduleElapsed }
                try JSONEncoder().encode(block).write(
                    to: file,
                    options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
                )
                applyShields(selection)
            }
        } catch {
            center.stopMonitoring([block.activity])
            throw error
        }
        return block
    }

    @discardableResult
    static func reconcile(activity: DeviceActivityName? = nil, restore: Bool = false) throws -> IOSBlock? {
        try withStateFile { file in
            guard let block = try read(from: file),
                  activity == nil || activity == block.activity else {
                return nil
            }
            if block.session.endsAt <= Date() {
                store.clearAllSettings()
                try FileManager.default.removeItem(at: file)
                return nil
            }
            if restore {
                applyShields(block.selection)
            }
            return block
        }
    }

    static func clearAfterRevocation() throws {
        let activity = try withStateFile { file -> DeviceActivityName? in
            store.clearAllSettings()
            guard let block = try read(from: file) else { return nil }
            try FileManager.default.removeItem(at: file)
            return block.activity
        }
        if let activity {
            DeviceActivityCenter().stopMonitoring([activity])
        }
    }

    private static func applyShields(_ selection: FamilyActivitySelection) {
        store.shield.applications = selection.applicationTokens.isEmpty ? nil : selection.applicationTokens
        store.shield.applicationCategories = selection.categoryTokens.isEmpty
            ? nil
            : .specific(selection.categoryTokens, except: [])
    }

    private static func withStateFile<T>(_ body: (URL) throws -> T) throws -> T {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "FocusLockAppGroup") as? String,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            throw Issue.groupUnavailable
        }

        let lockFile = container.appendingPathComponent("focus-session.lock")
        let descriptor = open(lockFile.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw Issue.storageUnavailable }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX) == 0 else { throw Issue.storageUnavailable }

        // Closing the descriptor releases the lock, including on an error.
        return try body(container.appendingPathComponent("focus-session.json"))
    }

    private static func read(from file: URL) throws -> IOSBlock? {
        do {
            return try JSONDecoder().decode(IOSBlock.self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    enum Issue: LocalizedError {
        case groupUnavailable
        case storageUnavailable
        case invalidSelection
        case alreadyActive
        case scheduleElapsed

        var errorDescription: String? {
            switch self {
            case .groupUnavailable: return "Configure the shared App Group for the app and its Screen Time extension."
            case .storageUnavailable: return "The shared session file is unavailable. Try again after unlocking the device."
            case .invalidSelection: return "Choose apps and a valid session duration."
            case .alreadyActive: return "A focus session is already running."
            case .scheduleElapsed: return "Screen Time took too long to start the session. Try again."
            }
        }
    }
}
