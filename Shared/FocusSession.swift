import Foundation

struct FocusSession: Codable, Equatable, Identifiable {
    let id: UUID
    let startedAt: Date
    let endsAt: Date
    let appCount: Int
    let categoryCount: Int

    init(
        minutes: Int, appCount: Int, categoryCount: Int = 0,
        startingAt start: Date = .now
    ) {
        self.id = UUID()
        self.startedAt = start
        self.endsAt = start.addingTimeInterval(Double(minutes) * 60)
        self.appCount = appCount
        self.categoryCount = categoryCount
    }

    var selectionSummary: String {
        var labels: [String] = []
        if appCount > 0 {
            labels.append(appCount == 1 ? "1 app" : "\(appCount) apps")
        }
        if categoryCount > 0 {
            labels.append(categoryCount == 1 ? "1 app category" : "\(categoryCount) app categories")
        }
        return labels.joined(separator: " + ")
    }
}

enum FocusLength {
    #if os(iOS)
    static let minimum = 15
    #else
    static let minimum = 1
    #endif

    static let maximum = 24 * 60
    static let presets = [15, 30, 60, 120]

    static func label(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(
            .units(allowed: [.hours, .minutes], width: .abbreviated)
        )
    }

    static func clock(seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded(.up))
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
        }
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
