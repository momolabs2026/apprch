import SwiftUI
import FirebaseFirestore

/// Group home: the group card (members + recent activity), then the shared tasks.
struct GroupDashboard: View {
    let space: Space
    let triggers: [Trigger]
    let events: [TriggerEvent]
    let spaces: [Space]
    let togglingId: String?
    let onToggle: (Trigger) -> Void
    /// Opens the Create form. Shown as a Create task pill floating just above the bottom bar.
    var onCreate: (() -> Void)? = nil
    var onReadTag: (() -> Void)? = nil

    @State private var members: [SpaceMember] = []
    @State private var ownerUid: String?
    @State private var deleteRequest: ConfirmRequest?
    @State private var deleteError: String?

    var body: some View {
        let stats = TaskDays(events: events)
        let ordered = triggers.filter { !$0.isCompletedToday } + triggers.filter(\.isCompletedToday)

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupCard(groupId: space.id, members: $members, events: events, triggers: triggers)

                Text("Shared tasks")
                    .font(ApprchFont.footnote(.bold))
                    .foregroundStyle(ApprchTheme.inkSecondary)
                    .textCase(.uppercase)
                    .padding(.leading, 4)
                    .padding(.top, 4)
                    .accessibilityAddTraits(.isHeader)

                VStack(spacing: 0) {
                    ForEach(Array(ordered.enumerated()), id: \.element.id) { index, trigger in
                        if index > 0 {
                            Divider().padding(.leading, 72)
                        }
                        TaskRow(
                            trigger: trigger,
                            spaces: spaces,
                            subtitle: subtitle(for: trigger),
                            week: [],
                            streak: trigger.id.map { stats.streak(for: $0) } ?? 0,
                            isToggling: togglingId == trigger.id,
                            onToggle: { onToggle(trigger) }
                        )
                        .swipeToDelete(enabled: TaskDeletePermission.canDelete(trigger, solo: false, ownerUid: ownerUid)) {
                            deleteRequest = .deleteTask(trigger, spaces: spaces, error: $deleteError)
                        }
                    }
                }
                .background(ApprchTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                .clipShape(RoundedRectangle(cornerRadius: 16))

            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .confirmDialog($deleteRequest)
        .deleteErrorAlert($deleteError)
        .task(id: space.id) { ownerUid = await TaskDeletePermission.ownerUid(groupId: space.id) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Create task floats just above the bottom bar, so it's always in reach.
            if let onCreate {
                CreateTaskButton(onCreate: onCreate, onReadTag: onReadTag, sticky: true)
                    .padding(.horizontal, 40)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
            }
        }
    }

    private func subtitle(for trigger: Trigger) -> String {
        guard let last = trigger.lastLoggedAt?.dateValue() else { return "Not done yet" }
        let who = trigger.lastLoggedByUid.flatMap { uid in members.first(where: { $0.id == uid })?.firstName } ?? "Someone"
        if Calendar.current.isDateInToday(last) {
            return "\(who) · \(last.formatted(date: .omitted, time: .shortened))"
        }
        return "Not yet today · last \(who), \(last.formatted(.relative(presentation: .named)))"
    }
}

/// The card at the top of a group: who’s in it (tap to manage) and the latest logs.
struct GroupCard: View {
    let groupId: String
    @Binding var members: [SpaceMember]
    var events: [TriggerEvent] = []
    var triggers: [Trigger] = []
    var showsActivity = true

    @State private var listener: ListenerRegistration?
    @State private var showingMembers = false
    @State private var bursts = 0
    @State private var lastBurst = Date.distantPast
    @State private var lastDoneCount: Int?
    @EnvironmentObject private var authVM: AuthViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var doneToday: Int { triggers.filter(\.isCompletedToday).count }

    private var recent: [TriggerEvent] {
        Array(events.sorted { $0.date > $1.date }.prefix(3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                showingMembers = true
            } label: {
                HStack(spacing: 10) {
                    AvatarStack(members: members)
                    Text("Members")
                        .font(ApprchFont.subhead(.semibold))
                        .foregroundStyle(ApprchTheme.ink)
                    Spacer(minLength: 0)
                    Image(systemName: "person.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ApprchTheme.accent)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(ApprchTheme.inkSecondary)
                }
                .padding(16)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Members: \(members.map(\.name).joined(separator: ", ")). Add or remove people.")

            if showsActivity {
                Divider().padding(.horizontal, 16)

                VStack(alignment: .leading, spacing: 12) {
                    Text("Latest")
                        .font(ApprchFont.caption(.semibold))
                        .foregroundStyle(ApprchTheme.inkSecondary)
                    if recent.isEmpty {
                        Text("Nothing logged yet. Check off a task to get things going.")
                            .font(ApprchFont.footnote())
                            .foregroundStyle(ApprchTheme.inkSecondary)
                    } else {
                        ForEach(recent) { event in
                            activityRow(event)
                        }
                    }
                }
                .padding(16)
            }
        }
        .background(ApprchTheme.surface, in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            ConfettiBurst(trigger: bursts, palette: .onLight)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .sensoryFeedback(.success, trigger: bursts)
        .onChange(of: doneToday, initial: true) { _, new in
            defer { lastDoneCount = new }
            guard showsActivity, let lastDoneCount, new > lastDoneCount else { return }
            burst()
        }
        .onChange(of: authVM.logCelebration, initial: true) { _, celebration in
            guard showsActivity, let celebration, celebration.groupId == groupId else { return }
            authVM.logCelebration = nil
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                burst()
            }
        }
        .sheet(isPresented: $showingMembers) {
            GroupMembersView(groupId: groupId)
        }
        .task(id: groupId) {
            listener?.remove()
            listener = Firestore.firestore().collection("groups").document(groupId)
                .addSnapshotListener { _, _ in
                    Task {
                        if let loaded = try? await GroupStore.members(in: groupId) {
                            members = loaded
                        }
                    }
                }
        }
        .onDisappear {
            listener?.remove()
            listener = nil
        }
    }

    private func activityRow(_ event: TriggerEvent) -> some View {
        let member = members.first(where: { $0.id == event.loggedByUid })
        let task = triggers.first(where: { $0.id == event.taskId })
        return HStack(spacing: 10) {
            if let member {
                MemberAvatar(member: member, size: 28)
            } else {
                Circle().fill(ApprchTheme.track).frame(width: 28, height: 28)
            }
            Text("\(Text(member?.firstName ?? "Someone").font(ApprchFont.footnote(.semibold))) did \(task.map { "\($0.icon) \($0.name)" } ?? "a task")")
                .font(ApprchFont.footnote())
                .foregroundStyle(ApprchTheme.ink)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(Self.shortAgo(event.date))
                .font(ApprchFont.caption())
                .foregroundStyle(ApprchTheme.inkSecondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func burst() {
        guard !reduceMotion, Date().timeIntervalSince(lastBurst) > 1.5 else { return }
        lastBurst = Date()
        bursts += 1
    }

    static func shortAgo(_ date: Date) -> String {
        let seconds = max(0, Date().timeIntervalSince(date))
        switch seconds {
        case ..<60: return "Just now"
        case ..<3600: return "\(Int(seconds / 60))m"
        case ..<86_400: return "\(Int(seconds / 3600))h"
        default: return "\(Int(seconds / 86_400))d"
        }
    }
}

/// Overlapping member photos or initials, up to four, then “+N”.
private struct AvatarStack: View {
    let members: [SpaceMember]
    private let size: CGFloat = 30

    var body: some View {
        HStack(spacing: -10) {
            ForEach(members.prefix(4)) { member in
                MemberAvatar(member: member, size: size)
                    .background(Circle().fill(ApprchTheme.surface).padding(-2))
            }
            if members.count > 4 {
                Text("+\(members.count - 4)")
                    .font(ApprchFont.caption(.bold))
                    .foregroundStyle(ApprchTheme.ink)
                    .frame(width: size, height: size)
                    .background(Circle().fill(ApprchTheme.track))
                    .background(Circle().fill(ApprchTheme.surface).padding(-2))
            }
        }
        .accessibilityHidden(true)
    }
}

extension SpaceMember {
    var firstName: String {
        name.split(separator: " ").first.map(String.init) ?? name
    }
}
