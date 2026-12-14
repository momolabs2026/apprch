import SwiftUI
import UIKit
import FirebaseAuth
import FirebaseFirestore

struct CreateTriggerView: View {
    let groupId: String
    let solo: Bool
    var editing: Trigger? = nil
    /// Set when a sticker was already linked to this ID during the scan, so there is no Tag link step.
    var linkedTaskId: String? = nil
    /// Opens the task screen once a new task is on a sticker.
    var onOpenTask: ((String) -> Void)? = nil
    /// A quick-start suggestion that fills in the name, icon and color.
    var starter: StarterTask? = nil

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var icon: String
    @State private var notificationMessage: String
    @State private var messageEdited: Bool
    @State private var visualization: VisualizationType
    /// How the task shows (the Phase 2 views). Saved as defaultView.
    @State private var viewKind: TaskViewKind
    @State private var accentHex: String
    /// Step 1 of Create: pick a template (or Custom). Skipped when editing or starting from a suggestion.
    @State private var choosingTemplate: Bool
    @State private var template: TaskTemplate?
    @State private var intervalDays: Int
    @State private var toleranceDays: Int
    @State private var dailyTarget: Int

    init(
        groupId: String,
        solo: Bool,
        editing: Trigger? = nil,
        linkedTaskId: String? = nil,
        onOpenTask: ((String) -> Void)? = nil,
        starter: StarterTask? = nil
    ) {
        self.groupId = groupId
        self.solo = solo
        self.editing = editing
        self.linkedTaskId = linkedTaskId
        self.onOpenTask = onOpenTask
        self.starter = starter
        _name = State(initialValue: editing?.name ?? starter?.name ?? "")
        _icon = State(initialValue: editing?.icon ?? starter?.icon ?? "📌")
        _notificationMessage = State(initialValue: editing?.notificationMessage ?? starter.map { "\($0.icon) \($0.name)" } ?? "")
        _messageEdited = State(initialValue: editing != nil)
        _visualization = State(initialValue: editing?.visualization ?? .log)
        _viewKind = State(initialValue: editing?.viewKind ?? .heatmap)
        _accentHex = State(initialValue: editing?.accentColorHex ?? starter?.accentHex ?? TriggerAccent.fallbackHex)
        _choosingTemplate = State(initialValue: editing == nil && starter == nil)
        _template = State(initialValue: TaskTemplate.named(editing?.template))
        _intervalDays = State(initialValue: editing?.intervalDays ?? TaskSchedule.defaultIntervalDays)
        _toleranceDays = State(initialValue: editing?.toleranceDays ?? TaskSchedule.defaultToleranceDays)
        _dailyTarget = State(initialValue: editing?.dailyTarget ?? 8)
    }
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var createdTriggerId: String?
    @State private var copied = false

    private let icons = ["📌", "✅", "🏠", "🧹", "💊", "📦", "⭐", "💧", "🍽️", "🔑", "📬", "🗑️", "🚗", "🔔", "🌱", "🧺"]

    var body: some View {
        NavigationStack {
            if let createdTriggerId, editing == nil {
                createdState(triggerId: createdTriggerId)
            } else if choosingTemplate {
                templatePicker
            } else {
                form
            }
        }
    }

    private var form: some View {
        Form {
            if linkedTaskId != nil, editing == nil {
                Section {
                    Label("Tag linked", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("Save to finish. If you cancel, scan the same tag again to pick up where you left off.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Name") {
                TextField(template?.namePlaceholder ?? "e.g. Took out the trash", text: $name)
                    .onChange(of: name) { _, newValue in
                        if !messageEdited {
                            notificationMessage = suggestedMessage(for: newValue)
                        }
                    }
            }

            Section("Icon") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 12) {
                    ForEach(icons, id: \.self) { candidate in
                        Button {
                            icon = candidate
                            if !messageEdited {
                                notificationMessage = suggestedMessage(for: name)
                            }
                        } label: {
                            Text(candidate)
                                .font(.title2)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(icon == candidate ? Color.accentColor.opacity(0.15) : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }

            Section(solo ? "Reminder note" : "Notification message") {
                TextField(solo ? "What should you see on this log?" : "What should the group see?", text: $notificationMessage, axis: .vertical)
                    .lineLimit(2...4)
                    .onChange(of: notificationMessage) { _, newValue in
                        // Only typing counts; the note filled in from the name keeps following it.
                        if newValue != suggestedMessage(for: name) { messageEdited = true }
                    }
            }

            Section {
                Stepper(value: $intervalDays, in: 1...90) {
                    Text(intervalDays == 1 ? "Every day" : "Every \(intervalDays) days")
                }
                Stepper(value: $toleranceDays, in: 0...14) {
                    Text(toleranceDays == 0 ? "No extra days" : toleranceDays == 1 ? "1 extra day" : "\(toleranceDays) extra days")
                }
                if template?.dailyTarget != nil || viewKind == .fillGoal {
                    Stepper(value: $dailyTarget, in: 1...50) {
                        Text("Goal: \(dailyTarget) a day")
                    }
                }
            } header: {
                Text("How often")
            } footer: {
                Text("It shows Fresh until it’s due, Due soon during the extra days, then Overdue.")
            }

            Section("Show as") {
                ViewPreviewPicker(
                    kind: $viewKind,
                    templateDefault: TaskViewKind.resolve(template?.defaultView),
                    name: name,
                    icon: icon,
                    accentHex: accentHex,
                    intervalDays: intervalDays,
                    toleranceDays: toleranceDays,
                    dailyTarget: dailyTarget,
                    alreadyChosen: editing?.viewKind
                )
                .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 16, trailing: 16))
            }

            if let editing {
                Section("NFC tag") {
                    Text(editing.tagURLString)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                    Text("Link this onto a tag. The same task can live on more than one tag, and clearing a tag does not delete the task.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    NFCWriteButton(urlString: editing.tagURLString, taskName: editing.name)
                    Button {
                        UIPasteboard.general.string = editing.tagURLString
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : "Copy link", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                }
            }

            Section("Accent color") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 10) {
                    ForEach(TriggerAccent.presets, id: \.self) { hex in
                        Button {
                            accentHex = hex
                        } label: {
                            Circle()
                                .fill(Color(hex: hex))
                                .overlay {
                                    if accentHex.uppercased() == hex.uppercased() {
                                        Image(systemName: "checkmark")
                                            .font(.caption.bold())
                                            .foregroundStyle(.white)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Accent \(hex)")
                    }
                }
                ColorPicker("Custom color", selection: accentBinding, supportsOpacity: false)
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                        .font(.caption)
                }
            }
        }
        .navigationTitle(editing == nil ? "Create a Task" : "Edit Task")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if editing == nil && starter == nil {
                    Button("Back") { withAnimation { choosingTemplate = true } }
                } else {
                    Button("Cancel") { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }
                    .disabled(!canSave || isSaving)
            }
        }
    }

    private var templatePicker: some View {
        List {
            Section {
                ForEach(TaskTemplate.all) { option in
                    Button { apply(option) } label: {
                        templateRow(symbol: option.symbol, accentHex: option.accentHex, title: option.title, detail: option.detail)
                    }
                }
            } footer: {
                Text("You can change everything on the next step.")
            }
            Section {
                Button { apply(nil) } label: {
                    templateRow(symbol: "slider.horizontal.3", accentHex: TriggerAccent.fallbackHex, title: "Custom", detail: "Start from scratch")
                }
            }
        }
        .navigationTitle("What are you tracking?")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
    }

    private func templateRow(symbol: String, accentHex: String, title: String, detail: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color(hex: accentHex))
                .frame(width: 40, height: 40)
                .background(Color(hex: accentHex).opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(ApprchFont.body(.semibold)).foregroundStyle(ApprchTheme.ink)
                Text(detail).font(ApprchFont.footnote()).foregroundStyle(ApprchTheme.inkSecondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func apply(_ option: TaskTemplate?) {
        template = option
        if let option {
            icon = option.icon
            accentHex = option.accentHex
            intervalDays = option.intervalDays
            toleranceDays = option.toleranceDays
            dailyTarget = option.dailyTarget ?? dailyTarget
            visualization = option.dailyTarget != nil ? .counter : .log
            viewKind = TaskViewKind.resolve(option.defaultView)
        } else {
            viewKind = .heatmap
            intervalDays = TaskSchedule.defaultIntervalDays
            toleranceDays = TaskSchedule.defaultToleranceDays
        }
        if !messageEdited { notificationMessage = suggestedMessage(for: name) }
        withAnimation { choosingTemplate = false }
    }

    private func createdState(triggerId: String) -> some View {
        let url = AppLinks.tagURL(triggerId: triggerId)
        return VStack(spacing: 20) {
            Spacer()
            Text(icon)
                .font(.system(size: 64))
            Text(name.isEmpty ? "Task created" : name)
                .font(.title2.bold())
            Text("Hold your iPhone on a tag to link this task. You can link the same task onto another tag later.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)

            Text(url)
                .font(.footnote.monospaced())
                .textSelection(.enabled)
                .padding()
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal)

            VStack(spacing: 12) {
                NFCWriteButton(urlString: url, onLinked: {
                    dismiss()
                    onOpenTask?(triggerId)
                }, taskName: name)
                Button {
                    UIPasteboard.general.string = url
                } label: {
                    Label("Copy link", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal)

            Spacer()
        }
        .navigationTitle("Tag link")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !notificationMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func suggestedMessage(for name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return "\(icon) \(trimmed)"
    }

    private func save() async {
        guard let uid = Auth.auth().currentUser?.uid else { return }
        isSaving = true
        errorMessage = nil
        do {
            var payload: [String: Any] = [
                "name": name.trimmingCharacters(in: .whitespacesAndNewlines),
                "icon": icon,
                "notificationMessage": notificationMessage.trimmingCharacters(in: .whitespacesAndNewlines),
                // Older app versions still read Log/Counter.
                "visualizationType": (viewKind == .fillGoal || template?.dailyTarget != nil)
                    ? VisualizationType.counter.rawValue : visualization.rawValue,
                "defaultView": viewKind.rawValue,
                "accentColorHex": accentHex,
                "intervalDays": intervalDays,
                "toleranceDays": toleranceDays
            ]
            if let template {
                payload["template"] = template.id
            }
            if template?.dailyTarget != nil || viewKind == .fillGoal || editing?.dailyTarget != nil {
                payload["dailyTarget"] = dailyTarget
            }
            if let editing, let id = editing.id {
                try await Firestore.firestore().collection("tasks").document(id).updateData(payload)
                dismiss()
            } else {
                var data = payload
                data["groupId"] = groupId
                data["createdByUid"] = uid
                data["createdAt"] = FieldValue.serverTimestamp()
                data["eventCount"] = 0
                let tasks = Firestore.firestore().collection("tasks")
                if let linkedTaskId {
                    data["tags"] = TaskTags.initial(tagId: TagDrafts.tagId(for: linkedTaskId) ?? TaskTags.fallbackId())
                    try await tasks.document(linkedTaskId).setData(data)
                    TagDrafts.forget(linkedTaskId)
                    dismiss()
                    onOpenTask?(linkedTaskId)
                } else {
                    let ref = tasks.document()
                    try await ref.setData(data)
                    createdTriggerId = ref.documentID
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isSaving = false
    }

    private var accentBinding: Binding<Color> {
        Binding(
            get: { Color(hex: accentHex) },
            set: { accentHex = $0.hexString() }
        )
    }
}

/// A ready-made task people can start from. Later these can come from what people use most.
struct StarterTask: Identifiable, Hashable {
    let name: String
    let icon: String
    let accentHex: String
    var id: String { name }

    static let quickStart: [StarterTask] = [
        StarterTask(name: "Take vitamins", icon: "💊", accentHex: "#E91E63"),
        StarterTask(name: "Drink water", icon: "💧", accentHex: "#3498DB"),
        StarterTask(name: "Water plants", icon: "🌱", accentHex: "#2ECC71"),
        StarterTask(name: "Tidy up", icon: "🧹", accentHex: "#E67E22"),
    ]
}
