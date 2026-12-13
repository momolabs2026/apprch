import Foundation

/// The ways a task can be shown. Each template picks a default; people can switch per task.
enum TaskViewKind: String, CaseIterable, Identifiable, Codable {
    case freshness
    case weekStrip
    case fillGoal
    case whoDidIt
    case statusCard
    case heatmap

    var id: String { rawValue }

    var title: String {
        switch self {
        case .freshness: return "Freshness"
        case .weekStrip: return "Week strip"
        case .fillGoal: return "Fill goal"
        case .whoDidIt: return "Who did it"
        case .statusCard: return "Status"
        case .heatmap: return "Heatmap"
        }
    }

    var subtitle: String {
        switch self {
        case .freshness: return "How long since it was done, emptying until it’s due"
        case .weekStrip: return "How many of the last 7 days"
        case .fillGoal: return "Counting up to a daily goal"
        case .whoDidIt: return "Who did it last, and who does it most"
        case .statusCard: return "Done or not today, and at what time"
        case .heatmap: return "Every day it was done, over recent months"
        }
    }

    var systemImage: String {
        switch self {
        case .freshness: return "hourglass"
        case .weekStrip: return "calendar.day.timeline.left"
        case .fillGoal: return "drop.fill"
        case .whoDidIt: return "person.2.fill"
        case .statusCard: return "checkmark.seal.fill"
        case .heatmap: return "square.grid.3x3.fill"
        }
    }

    /// Reads a task's stored `defaultView`. The plants template says "countdown", which is the freshness meter.
    /// Tasks from before templates keep the heatmap they always had.
    static func resolve(_ raw: String?) -> TaskViewKind {
        guard let raw else { return .heatmap }
        if raw == "countdown" { return .freshness }
        return TaskViewKind(rawValue: raw) ?? .heatmap
    }
}

enum Freshness {
    /// 1 right after it's done, draining to 0 when it's due. Nil if never done.
    static func remaining(lastDone: Date?, intervalDays: Int, now: Date = Date()) -> Double? {
        guard let lastDone else { return nil }
        let interval = Double(max(1, intervalDays)) * 86_400
        let elapsed = max(0, now.timeIntervalSince(lastDone))
        return max(0, min(1, 1 - elapsed / interval))
    }

    /// "Due in 3 days", "Due today", "1 day overdue". Calendar days, matching DueState.
    static func dueText(
        lastDone: Date?,
        intervalDays: Int,
        toleranceDays: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        guard let lastDone else { return "Not done yet" }
        let elapsed = calendar.dateComponents([.day], from: calendar.startOfDay(for: lastDone), to: calendar.startOfDay(for: now)).day ?? 0
        let left = max(1, intervalDays) - elapsed
        if left > 1 { return "Due in \(left) days" }
        if left == 1 { return "Due tomorrow" }
        if left == 0 { return "Due today" }
        let late = -left
        if late <= max(0, toleranceDays) { return late == 1 ? "1 day past due" : "\(late) days past due" }
        return late == 1 ? "1 day overdue" : "\(late) days overdue"
    }
}

enum WeekStrip {
    /// The last 7 days, oldest first, ending today. It rolls, so it never drops to zero on a Monday.
    static func days(doneDays: Set<Date>, now: Date = Date(), calendar: Calendar = .current) -> [Bool] {
        let done = Set(doneDays.map { calendar.startOfDay(for: $0) })
        let today = calendar.startOfDay(for: now)
        return (0..<7).reversed().map { offset in
            done.contains(calendar.date(byAdding: .day, value: -offset, to: today) ?? today)
        }
    }

    static func count(doneDays: Set<Date>, now: Date = Date(), calendar: Calendar = .current) -> Int {
        days(doneDays: doneDays, now: now, calendar: calendar).filter { $0 }.count
    }

    static func summary(count: Int) -> String {
        "\(count) of 7 this week"
    }
}

enum FillGoal {
    /// Encouraging copy: what you've done in the first half, what's left after it.
    static func copy(done: Int, target: Int) -> String {
        let target = max(1, target)
        if done <= 0 { return "0 of \(target) today" }
        if done >= target { return done > target ? "Goal reached · \(done) today" : "Goal reached!" }
        if done * 2 < target { return "You’ve done \(done)" }
        let left = target - done
        return "\(left) to go"
    }

    static func fraction(done: Int, target: Int) -> Double {
        min(1, Double(max(0, done)) / Double(max(1, target)))
    }
}

enum WhoDidIt {
    /// Logs per person over the last `days` days, most first.
    static func split(
        loggers: [(uid: String, date: Date)],
        days: Int = 30,
        now: Date = Date()
    ) -> [(uid: String, count: Int)] {
        let since = now.addingTimeInterval(-Double(days) * 86_400)
        var counts: [String: Int] = [:]
        for entry in loggers where entry.date >= since {
            counts[entry.uid, default: 0] += 1
        }
        return counts.map { (uid: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.uid < $1.uid }
    }
}
