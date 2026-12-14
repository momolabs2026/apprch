import AppIntents
import Lottie
import SwiftUI
import UIKit
import FirebaseFirestore
import UserNotifications

private enum HomeSection: Hashable {
    case home
    case solo
    case groups
    case activity
}

struct HomeView: View {
    let active: Space
    let spaces: [Space]

    @EnvironmentObject var authVM: AuthViewModel
    @StateObject private var nfc = NFCTagController()
    @State private var section: HomeSection
    @State private var showingAddGroup = false
    @State private var showingJoin = false
    @State private var showingNotifExplainer = false
    @State private var showingProfile = false
    @State private var showingInvite = false
    @State private var showingRename = false
    @State private var didAskNotifications = false
    @State private var nfcSuccess: NFCSuccess?
    @State private var createFromTag: TagDraft?
    @State private var openTaskId: String?
    @State private var clearedTag: ClearedTagPrompt?
    @State private var clearError: String?
    /// Bumped by the bottom bar's + so the space on screen opens its Create form.
    @State private var createRequest = 0
    /// + on Activity makes a Solo task, since there's no list on screen to add it to.
    @State private var showingCreateSolo = false
    @State private var editingHome = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var homeHasWidgets = false
    init(active: Space, spaces: [Space]) {
        self.active = active
        self.spaces = spaces
        // The app opens on Home, the dashboard you build yourself.
        _section = State(initialValue: .home)
    }

    private var personal: Space? { spaces.first(where: \.solo) }
    private var groups: [Space] { spaces.filter { !$0.solo } }

    /// The group shown inline on Home; with several groups each one is pushed instead.
    private var inlineGroup: Space? {
        section == .groups && groups.count == 1 ? groups[0] : nil
    }

    private var navigationTitle: String {
        switch section {
        case .home:
            let first = authVM.profileName.split(separator: " ").first.map(String.init) ?? ""
            return first.isEmpty ? "Hi there" : "Hi, \(first)"
        case .solo:
            return "Solo"
        case .groups:
            return "Groups"
        case .activity:
            return "Activity"
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch section {
                case .home:
                    HomeDashboardView(spaces: spaces, isEditing: $editingHome, hasWidgets: $homeHasWidgets)
                case .solo:
                    if let personal {
                        TriggerListView(space: personal, spaces: spaces, onReadTag: listenForTag, createRequest: createRequest)
                    } else {
                        ContentUnavailableView(
                            "No Solo space yet",
                            systemImage: "person",
                            description: Text("Pull to refresh, or sign out and back in.")
                        )
                    }
                case .groups:
                    groupsContent
                case .activity:
                    ActivityView(spaces: spaces)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // The header floats over the content, so scrolled cards fade softly under it
            // instead of being cut off at a hard line.
            .safeAreaBar(edge: .top, alignment: .leading, spacing: 0) {
                header
                    .padding(.bottom, 14)
                    // On Home the header floats straight on the dot page, no band.
                    .background { headerLayer }
            }
            // One floating bar at the bottom: you, Solo/Groups, and +. Content scrolls under it.
            .safeAreaBar(edge: .bottom, spacing: 0) {
                bottomBar
            }
            .background { pageBackground }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingAddGroup) {
                AddGroupSheet()
            }
            .sheet(isPresented: $showingJoin) {
                JoinGroupSheet()
            }
            .sheet(isPresented: $showingProfile) {
                ProfileView()
            }
            .sheet(isPresented: $showingCreateSolo) {
                if let personal {
                    CreateTriggerView(
                        groupId: personal.id,
                        solo: true,
                        onOpenTask: { openTask($0, binding: $openTaskId) }
                    )
                }
            }
            .sheet(isPresented: $showingInvite) {
                if let inlineGroup {
                    InviteGroupView(groupId: inlineGroup.id)
                }
            }
            .sheet(isPresented: $showingRename) {
                if let inlineGroup {
                    RenameGroupSheet(groupId: inlineGroup.id, currentName: inlineGroup.title)
                }
            }
            .alert("Notifications", isPresented: $showingNotifExplainer) {
                Button("Continue") { requestNotificationPermission() }
            } message: {
                Text("Apprch needs permission to notify your group.")
            }
            .onAppear {
                syncActiveSpace()
                if section == .groups, !groups.isEmpty {
                    askForNotificationsIfNeeded()
                }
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
            .sheet(item: $createFromTag) { draft in
                CreateTriggerView(
                    groupId: draft.space.id,
                    solo: draft.space.solo,
                    linkedTaskId: draft.taskId,
                    onOpenTask: { openTask($0, binding: $openTaskId) }
                )
            }
            .navigationDestination(item: $openTaskId) { taskId in
                TaskScreen(taskId: taskId, spaces: spaces)
            }
            .onChange(of: authVM.orphanTagTaskId, initial: true) { _, taskId in
                // Its task was deleted on purpose, so the sticker is simply free again: go straight
                // to a new task. The sticker already carries this ID, so the new task takes it.
                guard let taskId else { return }
                authVM.orphanTagTaskId = nil
                TagDrafts.remember(taskId, tagId: nil)
                openDraftAfterScan(taskId)
            }
            .onChange(of: authVM.tagDraftId, initial: true) { _, taskId in
                guard let taskId else { return }
                authVM.tagDraftId = nil
                reopenDraft(taskId)
            }
            .onChange(of: section) { _, _ in
                syncActiveSpace()
            }
            .onChange(of: active.id) { _, _ in
                // Home stays put; a logged tag still shows its space's celebration once you go there.
                guard section != .home && section != .activity else { return }
                section = active.solo ? .solo : .groups
            }
            .onChange(of: section) { _, new in
                if new != .home { editingHome = false }
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active { celebrateLogsMadeOutside() }
            }
        }
        .tint(ApprchTheme.accent)
        .environment(\.celebrateNFC, celebrate)
        .environment(\.nfcSuccess, nfcSuccess)
        .overlay(alignment: .top) {
            // Drops in from the top, where you hold the phone to a tag, clear of Create task and the tab bar.
            LogUndoToast()
                .padding(.top, 4)
        }
        .alert(
            "Couldn’t undo",
            isPresented: Binding(
                get: { LogUndoCenter.shared.errorMessage != nil },
                set: { if !$0 { LogUndoCenter.shared.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(LogUndoCenter.shared.errorMessage ?? "")
        }
        .overlay {
            if let nfcSuccess {
                NFCSuccessView(success: nfcSuccess) {
                    self.nfcSuccess = nil
                    nfcSuccess.then()
                }
                .id(nfcSuccess.id)
            }
        }
    }

    /// Instant mode, widget and Siri logs only got a quiet banner; celebrate them properly now.
    private func celebrateLogsMadeOutside() {
        Task { await WidgetLogQueue.flush() }
        let pending = PendingCelebration.takeAll()
        guard let latest = pending.last else { return }
        let message = pending.count == 1
            ? "\(latest.title) logged"
            : "\(pending.count) tasks logged while you were away"
        // Instant mode only gave a quiet banner, so this is where the chime and haptic land.
        CelebrationChime.shared.play()
        celebrate(NFCSuccess(title: "Nice!", message: message) {})
        authVM.celebrateLog(groupId: latest.groupId)
    }

    private func celebrate(_ success: NFCSuccess) {
        withAnimation(.smooth(duration: 0.35)) { nfcSuccess = success }
    }

    /// Opens Apple’s scan card only when asked. It stays closed on Home otherwise.
    private func listenForTag() {
        guard NFCTagController.isAvailable else { return }
        guard nfcSuccess == nil, createFromTag == nil, clearedTag == nil else { return }
        let newTaskId = TagDraft.newTaskId()
        nfc.read(
            alert: "Hold your iPhone near the tag to log it.",
            onURL: { url in Task { await logApproachedTag(url) } },
            linkEmptyTo: URL(string: AppLinks.tagURL(triggerId: newTaskId)),
            onEmpty: {
                TagDrafts.remember(newTaskId, tagId: nfc.lastTagId)
                // Nothing to celebrate yet: straight to “What are you tracking?”.
                openDraftAfterScan(newTaskId)
            }
        )
    }

    private func openDraft(_ taskId: String) {
        guard let space = spaceForScan ?? personal else { return }
        createFromTag = TagDraft(space: space, taskId: taskId)
    }

    private func reopenDraft(_ taskId: String) {
        openDraftAfterScan(taskId)
    }

    /// Waits for Apple's scan card to slide away, or the form's sheet can't open over it.
    private func openDraftAfterScan(_ taskId: String) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            openDraft(taskId)
        }
    }

    private var spaceForScan: Space? {
        switch section {
        case .home, .solo, .activity:
            return personal
        case .groups:
            return inlineGroup ?? groups.first
        }
    }

    private func logApproachedTag(_ url: URL) async {
        guard let triggerId = AppLinks.triggerId(from: url) else {
            celebrate(NFCSuccess(message: "This tag isn’t an Apprch task.") {})
            return
        }
        if TagDrafts.contains(triggerId) {
            reopenDraft(triggerId)
            return
        }
        do {
            let snapshot = try await Firestore.firestore().collection("tasks").document(triggerId).getDocument()
            guard snapshot.exists, let trigger = try? snapshot.data(as: Trigger.self) else {
                authVM.orphanTagTaskId = triggerId
                return
            }
            let result = try await EventStore.log(triggerId: triggerId, groupId: trigger.groupId)
            if result == .logged { CelebrationChime.shared.play() }
            LogUndoCenter.shared.show(taskName: trigger.name, triggerId: triggerId, groupId: trigger.groupId, result: result, counted: trigger.isCounted)
            // The space's card shows it (confetti, ring filling). No full-screen overlay.
            await authVM.selectSpace(trigger.groupId)
            authVM.celebrateLog(groupId: trigger.groupId)
        } catch where AuthViewModel.isTaskGone(error) {
            authVM.orphanTagTaskId = triggerId
        } catch {
            celebrate(NFCSuccess(message: EventStore.userFacingMessage(for: error)) {})
        }
    }

    private func deleteClearedTask(_ taskId: String) async {
        do {
            try await TaskStore.delete(taskId: taskId)
            clearedTag = nil
        } catch {
            clearedTag = nil
            clearError = EventStore.userFacingMessage(for: error)
        }
    }

    /// Frosted, tinted backdrop: strong at the top so the title keeps its contrast over blue
    /// cards, fading out at the bottom so there is no hard edge.
    /// Home is one dot-grid page; the other tabs keep the paper with a soft blue wash.
    @ViewBuilder private var pageBackground: some View {
        if section == .home {
            GeometryReader { geo in
                let metrics = PlaygroundMetrics(containerWidth: geo.size.width)
                DotGridBackground(step: metrics.step, originX: metrics.inset)
            }
            .ignoresSafeArea()
        } else {
            ZStack(alignment: .top) {
                ApprchTheme.paper
                LinearGradient(
                    colors: [ApprchTheme.accent.opacity(0.14), ApprchTheme.accent.opacity(0)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 320)
            }
            .ignoresSafeArea()
        }
    }

    /// On Home the header floats straight on the dot page, with no band behind it.
    @ViewBuilder private var headerLayer: some View {
        if section != .home { headerBackdrop }
    }

    private var headerBackdrop: some View {
        let tint = Color(light: 0xE6EDF7, dark: 0x131924)
        return ZStack {
            Rectangle().fill(.ultraThinMaterial)
            LinearGradient(
                colors: [tint.opacity(0.96), tint.opacity(0.82), tint.opacity(0.55)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: 0.82),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .ignoresSafeArea(edges: .top)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text(navigationTitle)
                    .font(ApprchFont.largeTitle())
                    .foregroundStyle(ApprchTheme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: 0)

                if section == .home && homeHasWidgets {
                    Button(editingHome ? "Done" : "Edit") {
                        withAnimation { editingHome.toggle() }
                    }
                    .font(ApprchFont.body(.semibold))
                    .foregroundStyle(ApprchTheme.accent)
                    .frame(minWidth: 44, minHeight: 44)
                }

                profileMenu
            }
            .padding(.top, 12)
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
    }

    /// Home / Solo / Groups / Activity as icons, centered on its own at the bottom.
    private var bottomBar: some View {
        ApprchSegmentedSwitcher(
            options: [
                ("Home", HomeSection.home),
                ("Solo", HomeSection.solo),
                ("Groups", HomeSection.groups),
                ("Activity", HomeSection.activity),
            ],
            selection: $section,
            height: 48,
            systemImage: { section in
                switch section {
                case .home: return "house.fill"
                case .solo: return "person.fill"
                case .groups: return "person.3.fill"
                case .activity: return "bell.fill"
                }
            },
            segmentWidth: 76
        )
        .frame(height: 56)
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    /// ••• next to the group's name: the group's own settings.
    private var groupMenu: some View {
        Menu {
            Button("Invite people", systemImage: "person.badge.plus") { showingInvite = true }
            Button("Rename group", systemImage: "pencil") { showingRename = true }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(ApprchTheme.ink)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Group settings")
    }

    /// Taps straight to the profile. On iPhones that read tags it also offers Remove a tag.
    @ViewBuilder private var profileMenu: some View {
        let badge = ProfileBadge(name: authVM.profileName, photoBase64: authVM.profilePhotoBase64)
        if NFCTagController.isAvailable {
            Menu {
                Button("Profile", systemImage: "person.crop.circle") { showingProfile = true }
                Button("Remove a tag", systemImage: "tag.slash") {
                    nfc.clear { url in
                        Task { clearedTag = await ClearedTagPrompt.make(from: url) }
                    }
                }
            } label: {
                badge
            }
            .accessibilityLabel("You")
        } else {
            Button {
                showingProfile = true
            } label: {
                badge
            }
            .buttonStyle(.plain)
            .accessibilityLabel("You")
        }
    }

    @ViewBuilder private var groupsContent: some View {
        switch groups.count {
        case 0:
            NoGroupsView(
                onCreate: { showingAddGroup = true },
                onJoin: { showingJoin = true }
            )
        default:
            // Every group you're in, stacked: name, member chips, tasks, Create task.
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    ForEach(groups) { group in
                        GroupSection(space: group, spaces: spaces, onReadTag: listenForTag)
                    }
                    HStack(spacing: 12) {
                        Button("Create a group") { showingAddGroup = true }
                        Button("Join with code") { showingJoin = true }
                    }
                    .font(ApprchFont.subhead(.semibold))
                    .foregroundStyle(ApprchTheme.accent)
                    .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 24)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
        }
    }

    private func syncActiveSpace() {
        let target: Space?
        switch section {
        case .solo:
            target = personal
        case .groups:
            target = groups.count == 1 ? groups.first : (active.solo ? groups.first : active)
        case .home, .activity:
            target = nil
        }
        guard let target, target.id != active.id else { return }
        Task { await authVM.selectSpace(target.id) }
    }

    private func askForNotificationsIfNeeded() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async {
                if settings.authorizationStatus == .notDetermined {
                    showingNotifExplainer = true
                }
            }
        }
    }

    private func requestNotificationPermission() {
        guard !didAskNotifications else { return }
        didAskNotifications = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            if granted {
                DispatchQueue.main.async {
                    UIApplication.shared.registerForRemoteNotifications()
                }
            }
        }
    }
}

private struct NoGroupsView: View {
    let onCreate: () -> Void
    let onJoin: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 16) {
                    Text("No groups yet")
                        .font(ApprchFont.title2())
                        .foregroundStyle(ApprchTheme.ink)
                    Text("Solo stays yours. A group is a separate space you can move Tasks into.")
                        .font(ApprchFont.subhead())
                        .foregroundStyle(ApprchTheme.inkSecondary)

                    Button(action: onCreate) {
                        Text("Create a group").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.apprchPrimary)

                    Button(action: onJoin) {
                        Text("Join a group").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.apprchSecondary)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 297)

                LottieView(animation: LottieAnimation.named("apprch-setup-group"))
                    .resizable()
                    .playbackMode(reduceMotion
                        ? .paused(at: .progress(0))
                        : .playing(.fromProgress(0, toProgress: 1, loopMode: .loop)))
                    .frame(width: 320, height: 320)
                    .padding(.top, -45)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 110)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct TriggerListView: View {
    let space: Space
    let spaces: [Space]
    var isPushed = false
    /// Opens the scan card to log a task from its sticker.
    var onReadTag: (() -> Void)? = nil
    /// Home's bottom-bar + bumps this to open the Create form. Pushed group screens keep their own +.
    var createRequest: Int = 0

    @EnvironmentObject var authVM: AuthViewModel
    @State private var triggers: [Trigger] = []
    @State private var events: [TriggerEvent] = []
    @State private var groupMembers: [SpaceMember] = []
    @State private var starter: StarterTask?
    @State private var eventsListener: ListenerRegistration?
    @State private var hasLoaded = false
    @State private var listener: ListenerRegistration?
    @State private var showingCreate = false
    @State private var linkedDraft: TagDraft?
    @State private var openTaskId: String?
    @State private var showingInvite = false
    @State private var togglingId: String?
    @State private var toggleError: String?
    @State private var showingRename = false

    var body: some View {
        VStack(spacing: 0) {
            if !space.solo && triggers.isEmpty && hasLoaded {
                // No tasks yet: still show who's in the group so people can be invited.
                GroupCard(groupId: space.id, members: $groupMembers, showsActivity: false)
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
            }

            if triggers.isEmpty {
                if hasLoaded {
                    EmptyTasksView(
                        solo: space.solo,
                        onCreate: { showingCreate = true },
                        onCreateLinked: { taskId in linkedDraft = TagDraft(space: space, taskId: taskId) },
                        onStarter: space.solo ? { starter = $0 } : nil
                    )
                } else {
                    Spacer()
                }
            } else if space.solo {
                SoloDashboard(
                    spaceId: space.id,
                    triggers: triggers,
                    events: events,
                    spaces: spaces,
                    togglingId: togglingId,
                    onToggle: { trigger in Task { await toggleToday(trigger) } },
                    onReadTag: onReadTag,
                    onCreate: { showingCreate = true }
                )
            } else {
                GroupDashboard(
                    space: space,
                    triggers: triggers,
                    events: events,
                    spaces: spaces,
                    togglingId: togglingId,
                    onToggle: { trigger in Task { await toggleToday(trigger) } },
                    onCreate: { showingCreate = true },
                    onReadTag: onReadTag
                )
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: createRequest) { _, _ in showingCreate = true }
        .background {
            // Inline on Home, the header's blue wash shows through.
            if isPushed { ApprchTheme.paper.ignoresSafeArea() }
        }
        .toolbar {
            if isPushed && !space.solo {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingRename = true
                    } label: {
                        Label("Rename Group", systemImage: "pencil")
                    }
                }
            }
        }
        .sheet(isPresented: $showingCreate) {
            CreateTriggerView(
                groupId: space.id,
                solo: space.solo,
                onOpenTask: { openTask($0, binding: $openTaskId) }
            )
        }
        .sheet(item: $starter) { starter in
            CreateTriggerView(
                groupId: space.id,
                solo: space.solo,
                onOpenTask: { openTask($0, binding: $openTaskId) },
                starter: starter
            )
        }
        .sheet(item: $linkedDraft) { draft in
            CreateTriggerView(
                groupId: draft.space.id,
                solo: draft.space.solo,
                linkedTaskId: draft.taskId,
                onOpenTask: { openTask($0, binding: $openTaskId) }
            )
        }
        .navigationDestination(item: $openTaskId) { taskId in
            TaskScreen(taskId: taskId, spaces: spaces)
        }
        .sheet(isPresented: $showingRename) {
            RenameGroupSheet(groupId: space.id, currentName: space.title)
        }
        .sheet(isPresented: $showingInvite) {
            InviteGroupView(groupId: space.id)
        }
        .alert("Couldn’t update", isPresented: Binding(
            get: { toggleError != nil },
            set: { if !$0 { toggleError = nil } }
        )) {
            Button("OK", role: .cancel) { toggleError = nil }
        } message: {
            Text(toggleError ?? "")
        }
        .onAppear {
            startListening()
            if !space.solo {
                Task { await authVM.selectSpace(space.id) }
            }
        }
        .onDisappear {
            listener?.remove()
            eventsListener?.remove()
        }
    }

    private func toggleToday(_ trigger: Trigger) async {
        guard let id = trigger.id else { return }
        togglingId = id
        do {
            let result = try await EventStore.toggleToday(
                triggerId: id,
                groupId: trigger.groupId,
                currentlyComplete: trigger.isCompletedToday,
                counted: trigger.isCounted
            )
            if let result {
                if result == .logged { CelebrationChime.shared.play() }
                LogUndoCenter.shared.show(taskName: trigger.name, triggerId: id, groupId: trigger.groupId, result: result, counted: trigger.isCounted)
            }
            if result == nil { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        } catch {
            toggleError = EventStore.userFacingMessage(for: error)
        }
        togglingId = nil
    }

    private func startListening() {
        listener?.remove()
        listener = Firestore.firestore()
            .collection("tasks")
            .whereField("groupId", isEqualTo: space.id)
            .addSnapshotListener { snapshot, _ in
                let docs = snapshot?.documents.compactMap { doc -> Trigger? in
                    try? doc.data(as: Trigger.self)
                } ?? []
                triggers = docs.sorted { lhs, rhs in
                    let l = lhs.lastLoggedAt?.dateValue() ?? lhs.createdAt?.dateValue() ?? .distantPast
                    let r = rhs.lastLoggedAt?.dateValue() ?? rhs.createdAt?.dateValue() ?? .distantPast
                    return l > r
                }
                hasLoaded = true
                // Each “Log …” shortcut is one current task. Dropped tasks leave the list.
                TaskShortcutCatalog.replace(groupId: space.id, spaceName: space.title, tasks: triggers)
                ApprchShortcuts.updateAppShortcutParameters()
            }

        // Streaks, week dots, the heatmap and the group's Latest feed all come from the logs.
        eventsListener?.remove()
        eventsListener = Firestore.firestore()
            .collection("events")
            .whereField("groupId", isEqualTo: space.id)
            .limit(to: 3000)
            .addSnapshotListener { snapshot, _ in
                guard let snapshot else { return }
                events = snapshot.documents.compactMap { try? $0.data(as: TriggerEvent.self) }
            }
    }

}

/// “No tasks yet”, centered in the space under the header, with the empty-tag shortcut below.
private struct EmptyTasksView: View {
    let solo: Bool
    let onCreate: () -> Void
    /// The empty sticker was linked during the scan; open the form for that task ID.
    let onCreateLinked: (String) -> Void
    /// Solo only: opens the Create form filled in from a quick-start suggestion.
    var onStarter: ((StarterTask) -> Void)? = nil

    @EnvironmentObject var authVM: AuthViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.celebrateNFC) private var celebrateNFC
    @Environment(\.nfcSuccess) private var nfcSuccess
    @StateObject private var nfc = NFCTagController()

    var body: some View {
        if solo, let onStarter {
            soloWelcome(onStarter: onStarter)
        } else {
            groupEmpty
        }
    }

    /// First open of Solo: Appi asks what to keep up with, with one-tap starters and the tag option.
    private func soloWelcome(onStarter: @escaping (StarterTask) -> Void) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(spacing: 6) {
                    Text("Start your first task")
                        .font(ApprchFont.title2())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(NFCTagController.isAvailable
                         ? "Pick one below, or scan a sticker to make your own."
                         : "Pick one below, or make your own.")
                        .font(ApprchFont.subhead())
                        .foregroundStyle(.white.opacity(0.92))
                        .fixedSize(horizontal: false, vertical: true)
                    if NFCTagController.isAvailable {
                        Button(action: scanToCreate) {
                            Label("Scan a sticker", systemImage: "wave.3.right")
                                .font(ApprchFont.footnote(.semibold))
                                .foregroundStyle(ApprchColor.Primary.c600)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(.white, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 6)
                        .accessibilityHint("Hold your iPhone near an empty sticker to make a task from it")
                    }
                    AppiPeek(mood: .idle, trigger: 0, height: 92)
                        .padding(.top, 10)
                        .accessibilityHidden(true)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, 22)
                .background(ApprchColor.Primary.c500, in: RoundedRectangle(cornerRadius: 20))
                .clipShape(RoundedRectangle(cornerRadius: 20))

                Text("Quick start")
                    .font(ApprchFont.footnote(.bold))
                    .foregroundStyle(ApprchTheme.inkSecondary)
                    .textCase(.uppercase)
                    .padding(.leading, 4)
                    .accessibilityAddTraits(.isHeader)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(StarterTask.quickStart) { starter in
                        Button {
                            onStarter(starter)
                        } label: {
                            VStack(spacing: 8) {
                                Text(starter.icon)
                                    .font(.title2)
                                    .frame(width: 48, height: 48)
                                    .background(Color(hex: starter.accentHex).opacity(0.16), in: RoundedRectangle(cornerRadius: 14))
                                Text(starter.name)
                                    .font(ApprchFont.subhead(.semibold))
                                    .foregroundStyle(ApprchTheme.ink)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(ApprchTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens a new task filled in with this")
                    }
                }

                Button("Create your own task", action: onCreate)
                    .buttonStyle(.apprchPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 40)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var groupEmpty: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 8) {
                        Text("No tasks yet")
                            .font(ApprchFont.title2())
                            .foregroundStyle(ApprchTheme.ink)
                        Text(solo
                            ? "Tasks in Solo are only for you. Open one later to move it into a group."
                            : "Tasks here are shared with this group. Create a task to share!")
                            .font(ApprchFont.subhead())
                            .foregroundStyle(ApprchTheme.inkSecondary)
                            .lineSpacing(1)
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 297)

                    Button("Create a Task", action: onCreate)
                        .buttonStyle(.apprchPrimary)
                        .frame(minWidth: 180)

                    nfcOption
                        .padding(.top, 20)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.bottom, 40)
                .frame(minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var inlineSuccess: NFCSuccess? {
        nfcSuccess?.inline == true ? nfcSuccess : nil
    }

    private var nfcOption: some View {
        Button(action: scanToCreate) {
            nfcOptionLabel
        }
        .buttonStyle(.plain)
        .accessibilityHint("Starts scanning for an NFC tag")
    }

    /// One scan: an empty sticker is linked and the form opens; a linked one opens its task.
    private func scanToCreate() {
            let newTaskId = TagDraft.newTaskId()
            nfc.read(
                alert: "Hold the top of your iPhone near an empty Apprch tag.",
                onURL: { url in
                    celebrateNFC(NFCSuccess(message: "Opening your task…", inline: true) {
                        authVM.handleIncomingURL(url)
                    })
                },
                linkEmptyTo: URL(string: AppLinks.tagURL(triggerId: newTaskId)),
                onEmpty: {
                    TagDrafts.remember(newTaskId, tagId: nfc.lastTagId)
                    // Nothing to celebrate yet: straight to “What are you tracking?”.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(700))
                        onCreateLinked(newTaskId)
                    }
                }
            )
    }

    private var nfcOptionLabel: some View {
            VStack(spacing: 4) {
                Text("or")
                    .font(ApprchFont.footnote())
                    .foregroundStyle(ApprchTheme.inkSecondary)

                ZStack {
                    if inlineSuccess != nil {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 76, weight: .semibold))
                            .foregroundStyle(.white, Color(hex: 0x22C55E))
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                    } else {
                        LottieView(animation: LottieAnimation.named("apprch-step2-tap-to-complete"))
                            .resizable()
                            .playbackMode(reduceMotion
                                ? .paused(at: .progress(0.5))
                                : .playing(.fromProgress(0, toProgress: 1, loopMode: .loop)))
                            .transition(.opacity)
                    }
                }
                .frame(width: 140, height: 140)
                .animation(.spring(duration: 0.45, bounce: 0.45), value: inlineSuccess?.id)
                .accessibilityHidden(true)

                Text(inlineSuccess?.title ?? "Approach a tag to create a task")
                    .font(ApprchFont.subhead(.semibold))
                    .foregroundStyle(ApprchTheme.ink)
                    .contentTransition(.opacity)
                Text(inlineSuccess?.message ?? "Tap here, then hold your phone near the tag")
                    .font(ApprchFont.footnote())
                    .foregroundStyle(ApprchTheme.inkSecondary)
                    .contentTransition(.opacity)
            }
            .multilineTextAlignment(.center)
            .contentShape(.rect)
    }
}

private struct RenameGroupSheet: View {
    let groupId: String
    let currentName: String

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var authVM: AuthViewModel
    @State private var name: String
    @State private var validationMessage: String?
    @State private var saveError: String?

    init(groupId: String, currentName: String) {
        self.groupId = groupId
        self.currentName = currentName
        _name = State(initialValue: currentName)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Group name", text: $name)
                    .onChange(of: name) { _, newValue in
                        if newValue.count > GroupStore.maxNameLength {
                            name = GroupStore.limitName(newValue)
                            validationMessage = "Group name is too long!"
                        }
                    }
                if let validationMessage {
                    Text(validationMessage)
                        .foregroundStyle(.red)
                        .font(.caption)
                }
            }
            .navigationTitle("Rename Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task { await save() }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .alert("Couldn’t update", isPresented: Binding(
                get: { saveError != nil },
                set: { if !$0 { saveError = nil } }
            )) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: {
                Text(saveError ?? "")
            }
        }
    }

    private func save() async {
        validationMessage = nil
        do {
            try await GroupStore.renameGroup(groupId: groupId, to: name)
            await authVM.refreshSpaces()
            dismiss()
        } catch let error as GroupStoreError {
            switch error {
            case .nameTooLong, .needsName:
                validationMessage = error.localizedDescription
            default:
                saveError = error.localizedDescription
            }
        } catch {
            saveError = GroupStore.userFacingMessage(for: error)
        }
    }
}

private struct AddGroupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var paywallReason: PlusFeature?

    var body: some View {
        NavigationStack {
            Form {
                Section("This stays next to your Solo space") {
                    TextField("Group name (e.g. The Delfinos)", text: $name)
                        .onChange(of: name) { _, newValue in
                            if newValue.count > GroupStore.maxNameLength {
                                name = GroupStore.limitName(newValue)
                                errorMessage = "Group name is too long!"
                            }
                        }
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red).font(.caption) }
                }
            }
            .navigationTitle("Create a group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        Task { await create() }
                    }
                    .disabled(isSaving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .sheet(item: $paywallReason) { reason in
            PaywallView(reason: reason)
        }
    }

    private func create() async {
        isSaving = true
        errorMessage = nil
        do {
            try await GroupStore.create(name: name.trimmingCharacters(in: .whitespacesAndNewlines), solo: false)
            dismiss()
        } catch {
            errorMessage = GroupStore.userFacingMessage(for: error)
            paywallReason = GroupStore.plusFeature(for: error)
        }
        isSaving = false
    }
}

private struct JoinGroupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var paywallReason: PlusFeature?

    var body: some View {
        NavigationStack {
            Form {
                Section("Your Solo space stays yours") {
                    TextField("Invite code", text: $code)
                        .textCase(.uppercase)
                        .textInputAutocapitalization(.characters)
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red).font(.caption) }
                }
            }
            .navigationTitle("Join a group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Join") {
                        Task { await join() }
                    }
                    .disabled(isSaving || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .sheet(item: $paywallReason) { reason in
            PaywallView(reason: reason)
        }
    }

    private func join() async {
        isSaving = true
        errorMessage = nil
        do {
            try await GroupStore.join(inviteCode: code)
            dismiss()
        } catch {
            errorMessage = GroupStore.userFacingMessage(for: error)
            paywallReason = GroupStore.plusFeature(for: error)
        }
        isSaving = false
    }
}

/// Pushes a task screen just after the create sheet has slid away.
@MainActor
private func openTask(_ taskId: String, binding: Binding<String?>) {
    Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(350))
        binding.wrappedValue = taskId
    }
}

/// Loads a task by ID, then shows its screen. Used right after a new task is linked.
private struct TaskScreen: View {
    let taskId: String
    let spaces: [Space]
    @State private var trigger: Trigger?
    @State private var failed = false

    var body: some View {
        Group {
            if let trigger {
                TriggerDetailView(trigger: trigger, spaces: spaces)
            } else if failed {
                ContentUnavailableView("This task isn’t available", systemImage: "exclamationmark.triangle")
            } else {
                ProgressView()
            }
        }
        .task {
            do {
                let snapshot = try await Firestore.firestore().collection("tasks").document(taskId).getDocument()
                trigger = try snapshot.data(as: Trigger.self)
            } catch {
                failed = true
            }
        }
    }
}

/// One group on the Groups tab: its name and settings, member chips, tasks with group streaks,
/// and a Create task button that makes the task in this group.
private struct GroupSection: View {
    let space: Space
    let spaces: [Space]
    var onReadTag: (() -> Void)? = nil

    @State private var triggers: [Trigger] = []
    @State private var events: [TriggerEvent] = []
    @State private var members: [SpaceMember] = []
    @State private var hasLoaded = false
    @State private var tasksListener: ListenerRegistration?
    @State private var eventsListener: ListenerRegistration?
    @State private var groupListener: ListenerRegistration?
    @State private var togglingId: String?
    @State private var toggleError: String?
    @State private var showingCreate = false
    @State private var showingInvite = false
    @State private var showingRename = false
    @State private var openTaskId: String?
    @State private var ownerUid: String?
    @State private var deleteRequest: ConfirmRequest?
    @State private var deleteError: String?

    var body: some View {
        // A day counts toward a task's streak if anyone in the group logged it.
        let stats = TaskDays(events: events)
        let ordered = triggers.filter { !$0.isCompletedToday } + triggers.filter(\.isCompletedToday)

        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 4) {
                Text(space.title)
                    .font(ApprchFont.title2())
                    .foregroundStyle(ApprchTheme.ink)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Menu {
                    Button("Invite people", systemImage: "person.badge.plus") { showingInvite = true }
                    Button("Rename group", systemImage: "pencil") { showingRename = true }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(ApprchTheme.ink)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("\(space.title) settings")
                Spacer(minLength: 0)
            }
            .padding(.leading, 4)

            memberChips

            if !ordered.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(ordered.enumerated()), id: \.element.id) { index, trigger in
                        if index > 0 {
                            Divider().padding(.leading, 72)
                        }
                        TaskRow(
                            trigger: trigger,
                            spaces: spaces,
                            subtitle: subtitle(for: trigger),
                            week: trigger.id.map { stats.week(for: $0) } ?? [],
                            streak: trigger.id.map { stats.streak(for: $0) } ?? 0,
                            isToggling: togglingId == trigger.id,
                            onToggle: { Task { await toggleToday(trigger) } }
                        )
                        .swipeToDelete(enabled: TaskDeletePermission.canDelete(trigger, solo: false, ownerUid: ownerUid)) {
                            deleteRequest = .deleteTask(trigger, spaces: spaces, error: $deleteError)
                        }
                    }
                }
                .background(ApprchTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                .clipShape(RoundedRectangle(cornerRadius: 16))
            } else if hasLoaded {
                Text("No shared tasks yet.")
                    .font(ApprchFont.subhead())
                    .foregroundStyle(ApprchTheme.inkSecondary)
                    .padding(.leading, 4)
            }

            CreateTaskButton(onCreate: { showingCreate = true }, onReadTag: onReadTag)
                .padding(.top, 8)
        }
        .onAppear(perform: startListening)
        .onDisappear(perform: stopListening)
        .confirmDialog($deleteRequest)
        .deleteErrorAlert($deleteError)
        .task(id: space.id) { ownerUid = await TaskDeletePermission.ownerUid(groupId: space.id) }
        .sheet(isPresented: $showingCreate) {
            CreateTriggerView(
                groupId: space.id,
                solo: false,
                onOpenTask: { openTask($0, binding: $openTaskId) }
            )
        }
        .sheet(isPresented: $showingInvite) {
            InviteGroupView(groupId: space.id)
        }
        .sheet(isPresented: $showingRename) {
            RenameGroupSheet(groupId: space.id, currentName: space.title)
        }
        .navigationDestination(item: $openTaskId) { taskId in
            TaskScreen(taskId: taskId, spaces: spaces)
        }
        .alert("Couldn’t update", isPresented: Binding(
            get: { toggleError != nil },
            set: { if !$0 { toggleError = nil } }
        )) {
            Button("OK", role: .cancel) { toggleError = nil }
        } message: {
            Text(toggleError ?? "")
        }
    }

    /// Pill chips: colored circle (or photo) and first name, then + to invite.
    private var memberChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(members.enumerated()), id: \.element.id) { index, member in
                    HStack(spacing: 8) {
                        MemberAvatar(member: member, size: 24, tint: MemberAvatar.tint(at: index))
                        Text(member.firstName)
                            .font(ApprchFont.footnote(.semibold))
                            .foregroundStyle(ApprchTheme.ink)
                    }
                    .padding(.leading, 6)
                    .padding(.trailing, 12)
                    .padding(.vertical, 4)
                    .background(ApprchTheme.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(ApprchTheme.hairline))
                    .accessibilityElement(children: .combine)
                }
                Button {
                    showingInvite = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(ApprchTheme.accent)
                        .frame(width: 32, height: 32)
                        .background(ApprchTheme.surface, in: Circle())
                        .overlay(Circle().strokeBorder(ApprchTheme.hairline))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Invite people to \(space.title)")
            }
            .padding(.horizontal, 4)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private func subtitle(for trigger: Trigger) -> String {
        guard let last = trigger.lastLoggedAt?.dateValue() else { return "Not done yet" }
        let who = trigger.lastLoggedByUid.flatMap { uid in members.first(where: { $0.id == uid })?.firstName } ?? "Someone"
        if Calendar.current.isDateInToday(last) {
            return "Done today by \(who)"
        }
        return "Not yet today · last \(who), \(last.formatted(.relative(presentation: .named)))"
    }

    private func toggleToday(_ trigger: Trigger) async {
        guard let id = trigger.id else { return }
        togglingId = id
        do {
            let result = try await EventStore.toggleToday(
                triggerId: id,
                groupId: trigger.groupId,
                currentlyComplete: trigger.isCompletedToday,
                counted: trigger.isCounted
            )
            if let result {
                if result == .logged { CelebrationChime.shared.play() }
                LogUndoCenter.shared.show(taskName: trigger.name, triggerId: id, groupId: trigger.groupId, result: result, counted: trigger.isCounted)
            }
            if result == nil { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        } catch {
            toggleError = EventStore.userFacingMessage(for: error)
        }
        togglingId = nil
    }

    private func startListening() {
        let db = Firestore.firestore()
        tasksListener?.remove()
        tasksListener = db.collection("tasks")
            .whereField("groupId", isEqualTo: space.id)
            .addSnapshotListener { snapshot, _ in
                let docs = snapshot?.documents.compactMap { try? $0.data(as: Trigger.self) } ?? []
                triggers = docs.sorted { lhs, rhs in
                    let l = lhs.lastLoggedAt?.dateValue() ?? lhs.createdAt?.dateValue() ?? .distantPast
                    let r = rhs.lastLoggedAt?.dateValue() ?? rhs.createdAt?.dateValue() ?? .distantPast
                    return l > r
                }
                hasLoaded = true
                TaskShortcutCatalog.replace(groupId: space.id, spaceName: space.title, tasks: triggers)
                ApprchShortcuts.updateAppShortcutParameters()
            }
        eventsListener?.remove()
        eventsListener = db.collection("events")
            .whereField("groupId", isEqualTo: space.id)
            .limit(to: 3000)
            .addSnapshotListener { snapshot, _ in
                guard let snapshot else { return }
                events = snapshot.documents.compactMap { try? $0.data(as: TriggerEvent.self) }
            }
        groupListener?.remove()
        groupListener = db.collection("groups").document(space.id)
            .addSnapshotListener { _, _ in
                Task { members = (try? await GroupStore.members(in: space.id)) ?? members }
            }
    }

    private func stopListening() {
        tasksListener?.remove(); tasksListener = nil
        eventsListener?.remove(); eventsListener = nil
        groupListener?.remove(); groupListener = nil
    }
}
