import DeviceActivity
import OSLog

final class FocusActivityMonitor: DeviceActivityMonitor {
    private let logger = Logger(subsystem: "FocusLock", category: "DeviceActivity")

    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        reconcile(activity, restore: true)
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        reconcile(activity, restore: false)
    }

    private func reconcile(_ activity: DeviceActivityName, restore: Bool) {
        guard activity.rawValue.hasPrefix(IOSBlock.activityPrefix) else { return }
        do {
            try IOSBlocking.reconcile(activity: activity, restore: restore)
        } catch {
            logger.error("Could not reconcile the focus session: \(error.localizedDescription, privacy: .public)")
        }
    }
}
