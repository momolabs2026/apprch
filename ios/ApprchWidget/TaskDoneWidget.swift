import AppIntents
import SwiftUI
import WidgetKit

// MARK: Shared log queue (widget side)

/// The widget extension can't reach Firestore. A Done tap here is saved in the shared App Group
/// and the app sends it the next time it runs (it also runs the app's own copy of this intent
/// when the system hands the tap to the app). The widget shows it as done right away.
enum WidgetLogQueue {
    static let key = "widget.pendingLogs"

    struct Entry: Codable {
        var taskId: String
        var at: Date
    }

    static func enqueue(_ taskId: String) {
        var entries = load()
        entries.append(Entry(taskId: taskId, at: Date()))
        WidgetSharing.defaults.set(try? JSONEncoder().encode(entries), forKey: key)
    }

    static func isPendingToday(_ taskId: String) -> Bool {
        load().contains { $0.taskId == taskId && Calendar.current.isDateInToday($0.at) }
    }

    private static func load() -> [Entry] {
        guard let data = WidgetSharing.defaults.data(forKey: key),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return entries
    }
}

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
        WidgetLogQueue.enqueue(taskId)
        WidgetCenter.shared.reloadAllTimelines()
        ControlCenter.shared.reloadAllControls()
        return .result()
    }
}

extension WidgetTriggerSnapshot {
    var isDoneToday: Bool {
        let key = WidgetSharing.dayKeyFormatter.string(from: Date())
        return (countsByDay[key] ?? 0) > 0 || WidgetLogQueue.isPendingToday(id)
    }
}

// MARK: Home and Lock Screen widget

struct TaskDoneWidget: Widget {
    let kind = "ApprchTaskDoneWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectTriggerIntent.self, provider: HeatmapTimelineProvider()) { entry in
            TaskDoneWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color("WidgetBackground") }
        }
        .configurationDisplayName("Mark done")
        .description("Log a task with one tap, from your Home Screen or Lock Screen.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

struct TaskDoneWidgetView: View {
    let entry: HeatmapEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let snapshot = entry.snapshot {
            let done = snapshot.isDoneToday
            switch family {
            case .accessoryCircular:
                Button(intent: CompleteTaskIntent(taskId: snapshot.id)) {
                    ZStack {
                        AccessoryWidgetBackground()
                        Image(systemName: done ? "checkmark" : "circle")
                            .font(.system(size: 22, weight: .bold))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(done ? "\(snapshot.name), done today" : "Mark \(snapshot.name) done")
            case .accessoryRectangular:
                Button(intent: CompleteTaskIntent(taskId: snapshot.id)) {
                    HStack(spacing: 8) {
                        Image(systemName: done ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("\(snapshot.icon) \(snapshot.name)").font(.headline).lineLimit(1)
                            Text(done ? "Done today" : "Tap to mark done").font(.caption)
                        }
                    }
                }
                .buttonStyle(.plain)
            default:
                let accent = Color(hex: snapshot.accentColorHex)
                VStack(alignment: .leading, spacing: 8) {
                    Text(snapshot.icon).font(.title2)
                    Text(snapshot.name)
                        .font(.headline)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    Button(intent: CompleteTaskIntent(taskId: snapshot.id)) {
                        Label(done ? "Done" : "Mark done", systemImage: done ? "checkmark.circle.fill" : "circle")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .foregroundStyle(done ? accent : .white)
                            .background(done ? accent.opacity(0.15) : accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Text("Open Apprch to choose a task")
                .font(.caption)
                .multilineTextAlignment(.center)
        }
    }
}

// MARK: Control Center

struct SelectControlTaskIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Task"
    static let description = IntentDescription("Choose which task this control marks done.")

    @Parameter(title: "Task")
    var trigger: TriggerEntity?
}

struct TaskDoneControl: ControlWidget {
    static let kind = "ApprchTaskDoneControl"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: Self.kind, intent: SelectControlTaskIntent.self) { configuration in
            let snapshot = WidgetSnapshotStore.snapshot(for: configuration.trigger?.id)
            ControlWidgetButton(action: CompleteTaskIntent(taskId: snapshot?.id ?? "")) {
                Label(
                    snapshot.map { $0.isDoneToday ? "\($0.name) · Done" : $0.name } ?? "Apprch",
                    systemImage: (snapshot?.isDoneToday ?? false) ? "checkmark.circle.fill" : "checkmark.circle"
                )
            }
        }
        .displayName("Mark task done")
        .description("Logs one Apprch task.")
        .promptsForUserConfiguration()
    }
}
