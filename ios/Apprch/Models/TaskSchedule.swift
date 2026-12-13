import Foundation

/// How often a task should happen, and how fresh it is. Foundation only, so it can be unit tested.
enum DueState: String, Equatable {
    case fresh
    case dueSoon
    case overdue

    var title: String {
        switch self {
        case .fresh: return "Fresh"
        case .dueSoon: return "Due soon"
        case .overdue: return "Overdue"
        }
    }
}

enum TaskSchedule {
    /// Tasks made before intervals existed are daily with no extra slack.
    static let defaultIntervalDays = 1
    static let defaultToleranceDays = 0

    /// Fresh until the interval is up, Due soon through the tolerance days, then Overdue.
    /// Counted in calendar days, so a daily task done yesterday is due today.
    /// Nil when it has never been done.
    static func dueState(
        lastDone: Date?,
        intervalDays: Int = defaultIntervalDays,
        toleranceDays: Int = defaultToleranceDays,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> DueState? {
        guard let lastDone else { return nil }
        let interval = max(1, intervalDays)
        let tolerance = max(0, toleranceDays)
        let elapsed = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: lastDone),
            to: calendar.startOfDay(for: now)
        ).day ?? 0
        if elapsed < interval { return .fresh }
        if elapsed <= interval + tolerance { return .dueSoon }
        return .overdue
    }
}

/// Starting points for a new task: an icon, how often, and how it's shown by default.
struct TaskTemplate: Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
    /// SF Symbol for the picker.
    let symbol: String
    /// Emoji used as the task's icon.
    let icon: String
    let accentHex: String
    let intervalDays: Int
    let toleranceDays: Int
    /// The view the task opens with (Phase 2 builds these out).
    let defaultView: String
    /// Counted goals: how many a day.
    var dailyTarget: Int? = nil
    let namePlaceholder: String

    static let all: [TaskTemplate] = [
        TaskTemplate(id: "petCare", title: "Pet care", detail: "Feeding, walks, litter",
                     symbol: "pawprint.fill", icon: "🐾", accentHex: "#E67E22",
                     intervalDays: 1, toleranceDays: 0, defaultView: "freshness", namePlaceholder: "e.g. Fed Momo"),
        TaskTemplate(id: "plants", title: "Plants & upkeep", detail: "Watering, filters, cleaning",
                     symbol: "leaf.fill", icon: "🌱", accentHex: "#2ECC71",
                     intervalDays: 7, toleranceDays: 2, defaultView: "countdown", namePlaceholder: "e.g. Watered the plants"),
        TaskTemplate(id: "sharedChore", title: "Shared chore", detail: "Trash, dishes, laundry",
                     symbol: "house.fill", icon: "🏠", accentHex: "#3498DB",
                     intervalDays: 7, toleranceDays: 1, defaultView: "whoDidIt", namePlaceholder: "e.g. Took out the trash"),
        TaskTemplate(id: "dailyHabit", title: "Daily habit", detail: "Something you do every day",
                     symbol: "sparkles", icon: "✨", accentHex: "#9B59B6",
                     intervalDays: 1, toleranceDays: 0, defaultView: "weekStrip", namePlaceholder: "e.g. Stretched"),
        TaskTemplate(id: "countedGoal", title: "Counted goal", detail: "A number to reach each day",
                     symbol: "drop.fill", icon: "💧", accentHex: "#1ABC9C",
                     intervalDays: 1, toleranceDays: 0, defaultView: "fillGoal", dailyTarget: 8, namePlaceholder: "e.g. Glasses of water"),
        TaskTemplate(id: "didIAlready", title: "“Did I already?”", detail: "Locked the door, turned off the stove",
                     symbol: "lock.fill", icon: "🔒", accentHex: "#34495E",
                     intervalDays: 1, toleranceDays: 0, defaultView: "statusCard", namePlaceholder: "e.g. Locked the front door"),
    ]

    static func named(_ id: String?) -> TaskTemplate? {
        all.first { $0.id == id }
    }
}
