import SwiftUI
import UIKit
import FirebaseFirestore
import FirebaseAuth

struct TriggerDetailView: View {
    let spaces: [Space]
    @State private var trigger: Trigger
    @State private var events: [TriggerEvent] = []
    @State private var userNames: [String: String] = [:]
    @State private var eventsListener: ListenerRegistration?
    @State private var triggerListener: ListenerRegistration?
    @State private var showingMove = false
    @State private var showingEdit = false
    @State private var showingAddWidget = false
    @State private var historyError: String?
    @State private var clearedTag: ClearedTagPrompt?
    @State private var clearError: String?
    @State private var confirmingDelete = false
    @State private var renamingTag: String?
    @State private var renameText = ""
    @State private var renameError: String?
    @State private var deleting = false
    @State private var instantTarget: InstantLogTarget?
    @State private var instantTags: Set<String> = []
    @State private var viewError: String?
    @State private var paywallReason: PlusFeature?
    @ObservedObject private var plus = PlusStore.shared
    @State private var counting = false
    @StateObject private var nfc = NFCTagController()
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var authVM: AuthViewModel

    init(trigger: Trigger, spaces: [Space]) {
        self.spaces = spaces
        _trigger = State(initialValue: trigger)
    }

    /// Every log from today, newest first.
    private var todayEvents: [TriggerEvent] {
        events.filter { Calendar.current.isDateInToday($0.date) }
    }

    var body: some View {
        List {
            Section {
                TaskVisualView(
                    kind: trigger.viewKind,
                    trigger: trigger,
                    events: events,
                    names: userNames,
                    myUid: Auth.auth().currentUser?.uid
                )
                .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))

                if trigger.isCounted {
                    HStack(spacing: 12) {
                        Button {
                            Task { await count(up: false) }
                        } label: {
                            Label("Remove one", systemImage: "minus")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .disabled(counting || trigger.todayCount == 0)
                        Button {
                            Task { await count(up: true) }
                        } label: {
                            Label("Add one", systemImage: "plus")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(counting)
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 12, trailing: 16))
                }

                Picker(selection: viewBinding) {
                    ForEach(TaskViewKind.allCases) { kind in
                        let locked = !plus.isPlus && !PlusRules.isViewFree(kind, templateDefault: trigger.templateViewKind)
                        Label(locked ? "\(kind.title) · Plus" : kind.title,
                              systemImage: locked ? "lock.fill" : kind.systemImage).tag(kind)
                    }
                } label: {
                    Text("Show as")
                }
                .pickerStyle(.menu)
                if let viewError {
                    Text(viewError).font(.caption).foregroundStyle(.red)
                }
            }

            Section {
                if let historyError {
                    Text(historyError)
                        .foregroundStyle(.red)
                } else {
                    ContributionGraphView(events: events, accent: trigger.accent,
                                          weeks: PlusRules.historyWeeks(userHasPlus: plus.isPlus))
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                    HStack {
                        if !PlusRules.isAvailable(.fullHistory, userHasPlus: plus.isPlus) {
                            Button("Full history") { paywallReason = .fullHistory }
                                .font(.footnote)
                        }
                        Spacer()
                        if PlusRules.isAvailable(.csvExport, userHasPlus: plus.isPlus) {
                            ShareLink(item: HistoryExport.csv(task: trigger, events: events, names: userNames),
                                      preview: SharePreview("\(trigger.name) history.csv")) {
                                Label("Export CSV", systemImage: "square.and.arrow.up")
                            }
                            .font(.footnote)
                        } else {
                            Button { paywallReason = .csvExport } label: {
                                Label("Export CSV", systemImage: "lock.fill")
                            }
                            .font(.footnote)
                        }
                    }
                    .buttonStyle(.borderless)
                    if trigger.visualization == .counter {
                        HStack {
                            Text("Total")
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(trigger.eventCount ?? events.count)")
                                .fontWeight(.semibold)
                        }
                        .font(.subheadline)
                    }
                    if events.isEmpty {
                        Text("No activity yet. Check the circle on a day you do this.")
                            .foregroundStyle(.secondary)
                    } else if todayEvents.isEmpty {
                        Text("Nothing logged today yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Today")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(todayEvents) { event in
                            HStack {
                                Text(userNames[event.loggedByUid] ?? "Someone")
                                Spacer()
                                Text(event.date.formatted(date: .omitted, time: .shortened))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            } header: {
                Text("History")
            }

            if !ApprchPlatform.isIOSAppOnMac {
                Section {
                    Button {
                        WidgetSnapshotStore.markPendingPin(triggerId: trigger.id ?? "")
                        showingAddWidget = true
                    } label: {
                        Label("Add Home Screen widget", systemImage: "square.grid.2x2")
                    }
                } footer: {
                    Text("Keeps this heatmap on your Home Screen. Choose this Task when you add the widget.")
                }
            }

            if NFCTagController.isAvailable, let taskId = trigger.id {
                Section {
                    if trigger.linkedTags.isEmpty {
                        Text("No tags listed yet. Link a tag, or scan one that already has this task.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(trigger.linkedTags, id: \.id) { item in
                        HStack {
                            Button {
                                renameText = item.tag.name
                                renamingTag = item.id
                            } label: {
                                Label(item.tag.name, systemImage: "tag")
                                    .foregroundStyle(.primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityHint("Rename this tag")

                            if instantTags.contains(item.id) {
                                Button {
                                    instantTarget = InstantLogTarget(trigger: trigger, tagId: item.id, tagName: item.tag.name)
                                } label: {
                                    Label("Instant", systemImage: "bolt.fill")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(ApprchTheme.accent)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityHint("Logs through a Shortcuts automation")
                            }
                        }
                        .swipeActions {
                            Button("Unlink", role: .destructive) {
                                // Wipes the sticker itself, so it stops opening this task.
                                nfc.clear(onlyTag: (id: item.id, name: item.tag.name)) { _ in
                                    InstantLogStore.setInstant(item.id, false)
                                    Task { await TaskTags.remove(taskId: taskId, tagId: item.id) }
                                }
                            }
                        }
                    }
                } header: {
                    Text("Tags")
                } footer: {
                    if !trigger.linkedTags.isEmpty {
                        Text("Tap a tag to rename it. Swipe left to unlink it; you’ll hold your iPhone on that sticker to erase it.")
                    }
                }

                Section {
                    Button {
                        guard let url = URL(string: AppLinks.tagURL(triggerId: taskId)) else { return }
                        nfc.write(url: url)
                    } label: {
                        Label("Link another tag", systemImage: "wave.3.right")
                    }
                    Button {
                        nfc.clear { url in
                            Task { clearedTag = await ClearedTagPrompt.make(from: url) }
                        }
                    } label: {
                        Label("Remove a tag", systemImage: "tag.slash")
                    }
                } footer: {
                    Text("A task can live on more than one tag. Removing a tag leaves the task unless you delete it too.")
                }

                Section {
                    Button {
                        instantTarget = InstantLogTarget(trigger: trigger)
                    } label: {
                        Label("Log without opening Apprch", systemImage: "bolt")
                    }
                } footer: {
                    Text("For stickers you tap a lot. A Shortcuts automation logs the tap by itself, with no notification to open.")
                }
            }

            if trigger.id != nil {
                Section {
                    Button(role: .destructive) {
                        confirmingDelete = true
                    } label: {
                        Label("Delete task", systemImage: "trash")
                    }
                    .disabled(deleting)
                    // Attached to the button so the popover points at it, not the top of the screen.
                    .confirmationDialog(
                        "Delete “\(trigger.name)”?",
                        isPresented: $confirmingDelete,
                        titleVisibility: .visible
                    ) {
                        Button("Delete task", role: .destructive) {
                            guard let taskId = trigger.id else { return }
                            deleting = true
                            Task {
                                await deleteClearedTask(taskId)
                                deleting = false
                            }
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("This removes the task and its history for everyone in the group. Stickers linked to it keep the link until you remove the tag.")
                    }
                }
            }
        }
        .tagLinkConflictAlert(nfc, taskName: trigger.name)
        .alert("Rename tag", isPresented: Binding(
            get: { renamingTag != nil },
            set: { if !$0 { renamingTag = nil } }
        )) {
            TextField("e.g. Kitchen door", text: $renameText)
            Button("Save") {
                guard let tagId = renamingTag, let taskId = trigger.id else { return }
                let name = renameText
                renamingTag = nil
                Task {
                    do {
                        try await TaskTags.rename(taskId: taskId, tagId: tagId, to: name)
                    } catch {
                        renameError = EventStore.userFacingMessage(for: error)
                    }
                }
            }
            Button("Cancel", role: .cancel) { renamingTag = nil }
        } message: {
            Text("Give this sticker a name so you can tell your tags apart.")
        }
        .alert("Couldn’t rename the tag", isPresented: Binding(
            get: { renameError != nil },
            set: { if !$0 { renameError = nil } }
        )) {
            Button("OK", role: .cancel) { renameError = nil }
        } message: {
            Text(renameError ?? "")
        }
        .navigationTitle("")
        .sheet(item: $paywallReason) { reason in
            PaywallView(reason: reason)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 6) {
                    Text(trigger.icon)
                    Text(trigger.name)
                        .font(.headline)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingMove = true
                } label: {
                    Label("Move", systemImage: "square.and.arrow.up")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingEdit = true
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
            }
        }
        .sheet(isPresented: $showingMove) {
            MoveTriggerView(trigger: trigger, spaces: spaces)
        }
        .sheet(isPresented: $showingEdit) {
            CreateTriggerView(
                groupId: trigger.groupId,
                solo: spaces.first(where: { $0.id == trigger.groupId })?.solo ?? false,
                editing: trigger
            )
        }
        .sheet(isPresented: $showingAddWidget) {
            AddHeatmapWidgetSheet(trigger: trigger)
        }
        .tagClearAlert(prompt: $clearedTag) { taskId in
            Task { await deleteClearedTask(taskId) }
        }
        .alert("Couldn’t delete the task", isPresented: Binding(
            get: { clearError != nil },
            set: { if !$0 { clearError = nil } }
        )) {
            Button("OK", role: .cancel) { clearError = nil }
        } message: {
            Text(clearError ?? "")
        }
        .sheet(item: $instantTarget, onDismiss: refreshInstantTags) { target in
            InstantLogSetupView(target: target, onChange: refreshInstantTags)
        }
        .onChange(of: trigger.linkedTags.map(\.id), initial: true) { _, _ in
            refreshInstantTags()
        }
        .onAppear { startListening() }
        .onChange(of: trigger.groupId) { _, _ in
            startListening()
        }
        .onDisappear {
            eventsListener?.remove()
            triggerListener?.remove()
        }
    }

    private func refreshInstantTags() {
        instantTags = Set(trigger.linkedTags.map(\.id).filter(InstantLogStore.isInstant))
    }

    private func deleteClearedTask(_ taskId: String) async {
        do {
            try await TaskStore.delete(taskId: taskId)
            clearedTag = nil
            if taskId == trigger.id { dismiss() }
        } catch {
            clearedTag = nil
            clearError = EventStore.userFacingMessage(for: error)
        }
    }

    /// Saves which view this task shows, for everyone in the space.
    private var viewBinding: Binding<TaskViewKind> {
        Binding(
            get: { trigger.viewKind },
            set: { kind in
                guard let id = trigger.id else { return }
                if !plus.isPlus && !PlusRules.isViewFree(kind, templateDefault: trigger.templateViewKind) {
                    paywallReason = kind == .whoDidIt ? .personSplit : .moreViews
                    return
                }
                trigger.defaultView = kind.rawValue
                Task {
                    do {
                        try await Firestore.firestore().collection("tasks").document(id)
                            .updateData(["defaultView": kind.rawValue])
                        viewError = nil
                    } catch {
                        viewError = "Couldn’t save the view. Try again."
                    }
                }
            }
        )
    }

    private func count(up: Bool) async {
        guard let id = trigger.id else { return }
        counting = true
        do {
            if up {
                let result = try await EventStore.log(triggerId: id, groupId: trigger.groupId, countUp: true)
                if result == .logged { CelebrationChime.shared.play() }
                LogUndoCenter.shared.show(taskName: trigger.name, triggerId: id, groupId: trigger.groupId, result: result, counted: true)
            } else {
                try await EventStore.undoOne(triggerId: id, groupId: trigger.groupId)
            }
        } catch {
            viewError = EventStore.userFacingMessage(for: error)
        }
        counting = false
    }

    private func startListening() {
        guard let triggerId = trigger.id else { return }

        triggerListener?.remove()
        triggerListener = Firestore.firestore()
            .collection("tasks").document(triggerId)
            .addSnapshotListener { snapshot, _ in
                if let updated = try? snapshot?.data(as: Trigger.self) {
                    trigger = updated
                }
            }

        eventsListener?.remove()
        eventsListener = Firestore.firestore()
            .collection("events")
            .whereField("groupId", isEqualTo: trigger.groupId)
            .whereField("taskId", isEqualTo: triggerId)
            .limit(to: 400)
            .addSnapshotListener { snapshot, error in
                if let error {
                    historyError = error.localizedDescription
                    return
                }
                historyError = nil
                let newEvents = (snapshot?.documents.compactMap { try? $0.data(as: TriggerEvent.self) } ?? [])
                    .sorted { $0.date > $1.date }
                events = newEvents
                loadMissingNames(from: newEvents)
                if let triggerId = trigger.id {
                    WidgetSnapshotStore.upsert(
                        WidgetTriggerSnapshot.make(
                            id: triggerId,
                            name: trigger.name,
                            icon: trigger.icon,
                            accentColorHex: trigger.accentColorHex ?? TriggerAccent.fallbackHex,
                            dates: newEvents.map(\.date)
                        )
                    )
                }
            }
    }

    private func loadMissingNames(from events: [TriggerEvent]) {
        let missing = Set(events.map(\.loggedByUid)).subtracting(userNames.keys)
        guard !missing.isEmpty else { return }
        Task {
            for uid in missing {
                if let doc = try? await Firestore.firestore().collection("users").document(uid).getDocument(),
                   let name = doc.data()?["displayName"] as? String {
                    await MainActor.run { userNames[uid] = name }
                }
            }
        }
    }
}

private struct AddHeatmapWidgetSheet: View {
    let trigger: Trigger
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 10) {
                    Text(trigger.icon)
                        .font(.largeTitle)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(trigger.name)
                            .font(.title3.weight(.semibold))
                        Text("Heatmap widget")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    Label("Touch and hold the Home Screen, then tap Edit and Add Widget.", systemImage: "1.circle.fill")
                    Label("Choose Apprch, pick Task heatmap, and add it.", systemImage: "2.circle.fill")
                    Label("Select \(trigger.icon) \(trigger.name) in the widget.", systemImage: "3.circle.fill")
                }
                .font(.body)
                .foregroundStyle(.primary)

                Text("You can add more than one widget if you want several Tasks in view.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Spacer()
            }
            .padding()
            .navigationTitle("Add to Home Screen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
