import AppIntents
import Foundation
import FirebaseFirestore
import WidgetKit

/// Logs tapped on a widget or Control Center control.
/// If the system runs the button in the widget extension, the extension can't reach Firestore,
/// so it leaves the log here in the shared App Group and the app sends it the next time it runs.
enum WidgetLogQueue {
    static let key = "widget.pendingLogs"

    struct Entry: Codable {
        var taskId: String
        var at: Date
    }

    static func flush() async {
        let defaults = WidgetSharing.defaults
        guard let data = defaults.data(forKey: key),
              let entries = try? JSONDecoder().decode([Entry].self, from: data),
              !entries.isEmpty else { return }
        defaults.removeObject(forKey: key)
        for entry in entries where Calendar.current.isDateInToday(entry.at) {
            try? await CompleteTaskIntent.log(taskId: entry.taskId)
        }
    }
}

/// The Done button on the task widget and the Control Center control.
/// The widget extension has its own copy that queues the log; this one, in the app, logs it.
struct CompleteTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark task done"
    static let description = IntentDescription("Logs an Apprch task from a widget or control.")
    static let openAppWhenRun = false
    static let isDiscoverable = false

    @Parameter(title: "Task ID")
    var taskId: String

    init() {}
    init(taskId: String) { self.taskId = taskId }

    func perform() async throws -> some IntentResult {
        try await TaskIntentSupport.ready()
        try await Self.log(taskId: taskId)
        return .result()
    }

    @discardableResult
    static func log(taskId: String) async throws -> LogResult {
        try await TaskIntentSupport.ready()
        let snapshot = try await Firestore.firestore().collection("tasks").document(taskId).getDocument()
        guard let data = snapshot.data(), let groupId = data["groupId"] as? String else {
            throw TaskIntentError.message("This task isn’t available.")
        }
        let title = "\(data["icon"] as? String ?? "") \(data["name"] as? String ?? "Task")".trimmingCharacters(in: .whitespaces)
        let result = try await EventStore.log(triggerId: taskId, groupId: groupId)
        if result == .logged {
            PendingCelebration.add(taskId: taskId, groupId: groupId, title: title)
        }
        WidgetCenter.shared.reloadAllTimelines()
        return result
    }
}
