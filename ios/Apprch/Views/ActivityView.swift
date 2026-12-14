import SwiftUI
import FirebaseAuth
import FirebaseFirestore

/// Read-only feed of recent logs across Solo and every group, newest first.
struct ActivityView: View {
    let spaces: [Space]

    @State private var items: [ActivityItem] = []
    @State private var hasLoaded = false

    /// How many logs the feed shows at most.
    private static let feedLimit = 150

    var body: some View {
        Group {
            if !hasLoaded {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                emptyState
            } else {
                feed
            }
        }
        .task(id: spaces.map(\.id)) { await load() }
    }

    private var feed: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                ForEach(sections, id: \.title) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(section.title.uppercased())
                            .font(ApprchFont.footnote(.semibold))
                            .foregroundStyle(ApprchTheme.inkSecondary)
                            .padding(.horizontal, 12)

                        VStack(spacing: 0) {
                            ForEach(Array(section.items.enumerated()), id: \.element.id) { index, item in
                                if index > 0 {
                                    Divider().padding(.leading, 68)
                                }
                                row(item)
                            }
                        }
                        .background(ApprchTheme.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 24)
        }
        .refreshable { await load() }
    }

    private func row(_ item: ActivityItem) -> some View {
        HStack(spacing: 12) {
            Text(item.icon)
                .font(.system(size: 22))
                .frame(width: 40, height: 40)
                .background(ApprchTheme.track, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.taskName)
                    .font(ApprchFont.body(.semibold))
                    .foregroundStyle(ApprchTheme.ink)
                    .lineLimit(1)
                Text("\(item.who) · \(item.spaceName)")
                    .font(ApprchFont.footnote())
                    .foregroundStyle(ApprchTheme.inkSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text(Self.relative(item.date))
                .font(ApprchFont.caption())
                .foregroundStyle(ApprchTheme.inkSecondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 40, weight: .regular))
                .foregroundStyle(ApprchTheme.accent)
            Text("No activity yet")
                .font(ApprchFont.title2())
                .foregroundStyle(ApprchTheme.ink)
            Text("When you or your groups log a task, it shows up here.")
                .font(ApprchFont.subhead())
                .foregroundStyle(ApprchTheme.inkSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Grouping

    private struct FeedSection {
        let title: String
        let items: [ActivityItem]
    }

    private var sections: [FeedSection] {
        let calendar = Calendar.current
        var today: [ActivityItem] = []
        var yesterday: [ActivityItem] = []
        var earlier: [ActivityItem] = []
        for item in items {
            if calendar.isDateInToday(item.date) {
                today.append(item)
            } else if calendar.isDateInYesterday(item.date) {
                yesterday.append(item)
            } else {
                earlier.append(item)
            }
        }
        return [
            FeedSection(title: "Today", items: today),
            FeedSection(title: "Yesterday", items: yesterday),
            FeedSection(title: "Earlier", items: earlier),
        ].filter { !$0.items.isEmpty }
    }

    static func relative(_ date: Date) -> String {
        let seconds = max(0, Date().timeIntervalSince(date))
        if seconds < 60 { return "Just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    // MARK: Loading

    private func load() async {
        let myUid = Auth.auth().currentUser?.uid
        var collected: [ActivityItem] = []

        await withTaskGroup(of: [ActivityItem].self) { group in
            for space in spaces {
                group.addTask { await Self.items(in: space, myUid: myUid) }
            }
            for await batch in group {
                collected.append(contentsOf: batch)
            }
        }

        // Free shows the last 90 days; Plus keeps everything.
        if let cutoff = PlusRules.historyCutoff(userHasPlus: PlusStore.shared.isPlus) {
            collected.removeAll { $0.date < cutoff }
        }
        items = Array(collected.sorted { $0.date > $1.date }.prefix(Self.feedLimit))
        hasLoaded = true
    }

    private static func items(in space: Space, myUid: String?) async -> [ActivityItem] {
        let db = Firestore.firestore()
        async let taskDocs = try? db.collection("tasks")
            .whereField("groupId", isEqualTo: space.id)
            .getDocuments()
        async let eventDocs = try? db.collection("events")
            .whereField("groupId", isEqualTo: space.id)
            .limit(to: 3000)
            .getDocuments()
        let members: [SpaceMember] = space.solo ? [] : ((try? await GroupStore.members(in: space.id)) ?? [])

        let tasks = (await taskDocs)?.documents.compactMap { try? $0.data(as: Trigger.self) } ?? []
        let events = (await eventDocs)?.documents.compactMap { try? $0.data(as: TriggerEvent.self) } ?? []

        let recent = events.sorted { $0.date > $1.date }.prefix(feedLimit)
        return recent.map { event in
            let task = tasks.first(where: { $0.id == event.taskId })
            let who: String
            if event.loggedByUid == myUid {
                who = "You"
            } else {
                who = members.first(where: { $0.id == event.loggedByUid })?.firstName ?? "Someone"
            }
            return ActivityItem(
                id: event.id ?? "\(event.taskId)-\(event.date.timeIntervalSince1970)",
                icon: task?.icon ?? "•",
                taskName: task?.name ?? "A deleted task",
                who: who,
                spaceName: space.title,
                date: event.date
            )
        }
    }
}

private struct ActivityItem: Identifiable {
    let id: String
    let icon: String
    let taskName: String
    let who: String
    let spaceName: String
    let date: Date
}
