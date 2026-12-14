import Foundation
import SwiftUI
import FirebaseFirestore

enum VisualizationType: String, Codable, CaseIterable, Identifiable {
    case log
    case counter

    var id: String { rawValue }

    var title: String {
        switch self {
        case .log: return "Log"
        case .counter: return "Counter"
        }
    }

    var subtitle: String {
        switch self {
        case .log: return "A running history of each tap"
        case .counter: return "A history plus a running total"
        }
    }
}

struct Trigger: Identifiable, Codable {
    @DocumentID var id: String?
    var groupId: String
    var name: String
    var icon: String
    var notificationMessage: String
    var visualizationType: String
    var createdByUid: String
    var createdAt: Timestamp?
    var lastLoggedAt: Timestamp?
    var lastLoggedByUid: String?
    var eventCount: Int?
    var accentColorHex: String?
    /// Stickers carrying this task, keyed by the sticker's hardware ID.
    var tags: [String: LinkedTag]?
    /// Template it started from (TaskTemplate.id), if any.
    var template: String?
    /// How often it should happen, in days. Missing on older tasks, which are daily.
    var intervalDays: Int?
    /// Extra days after the interval before it counts as overdue.
    var toleranceDays: Int?
    /// The view it opens with. Phase 2 builds these out.
    var defaultView: String?
    /// Counted goals: how many a day.
    var dailyTarget: Int?
    /// Counted goals: the day `countToday` belongs to ("yyyy-MM-dd", local time).
    var countDay: String?
    /// Counted goals: logs so far on `countDay`.
    var countToday: Int?

    var isCounted: Bool { dailyTarget != nil }

    /// The view this task shows by default: its own choice, else its template's, else the heatmap.
    var viewKind: TaskViewKind { TaskViewKind.resolve(defaultView) }

    /// The view this task's template starts with; it stays free (with the heatmap).
    var templateViewKind: TaskViewKind {
        TaskViewKind.resolve(TaskTemplate.named(template)?.defaultView)
    }

    /// Logs today for a counted goal (0 once the day rolls over).
    var todayCount: Int {
        countDay == Trigger.dayKey() ? (countToday ?? 0) : 0
    }

    static func dayKey(_ date: Date = Date()) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Fresh / Due soon / Overdue, from the last log and the interval. Nil if never done.
    var dueState: DueState? {
        TaskSchedule.dueState(
            lastDone: lastLoggedAt?.dateValue(),
            intervalDays: intervalDays ?? TaskSchedule.defaultIntervalDays,
            toleranceDays: toleranceDays ?? TaskSchedule.defaultToleranceDays
        )
    }

    /// Stickers in the order they were linked.
    var linkedTags: [(id: String, tag: LinkedTag)] {
        (tags ?? [:])
            .map { (id: $0.key, tag: $0.value) }
            .sorted {
                ($0.tag.linkedAt?.dateValue() ?? .distantPast) < ($1.tag.linkedAt?.dateValue() ?? .distantPast)
            }
    }

    var visualization: VisualizationType {
        VisualizationType(rawValue: visualizationType) ?? .log
    }

    var tagURLString: String {
        AppLinks.tagURL(triggerId: id ?? "")
    }

    var isCompletedToday: Bool {
        if let dailyTarget { return todayCount >= max(1, dailyTarget) }
        guard let last = lastLoggedAt?.dateValue() else { return false }
        return Calendar.current.isDateInToday(last)
    }

    var accent: Color {
        Color(hex: accentColorHex ?? TriggerAccent.fallbackHex)
    }
}

/// One physical sticker linked to a task. `name` starts as “Tag 1”, “Tag 2”… and can be renamed.
struct LinkedTag: Codable, Equatable {
    var name: String
    var linkedAt: Timestamp?
}
