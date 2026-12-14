import SwiftUI
import Lottie

/// Days each task was done, worked out from the space's events.
struct TaskDays {
    private let daysByTask: [String: Set<Date>]
    private let allDays: Set<Date>
    let eventsByTask: [String: [TriggerEvent]]

    init(events: [TriggerEvent], calendar: Calendar = .current) {
        var byTask: [String: Set<Date>] = [:]
        var grouped: [String: [TriggerEvent]] = [:]
        for event in events {
            byTask[event.taskId, default: []].insert(calendar.startOfDay(for: event.date))
            grouped[event.taskId, default: []].append(event)
        }
        daysByTask = byTask
        allDays = byTask.values.reduce(into: Set<Date>()) { $0.formUnion($1) }
        eventsByTask = grouped
    }

    /// Days in a row ending today (or yesterday if today isn't done yet), forgiving one missed day a week.
    /// 0 when streaks are switched off in Profile.
    func streak(for taskId: String? = nil, calendar: Calendar = .current) -> Int {
        guard Streaks.isShown else { return 0 }
        let days = taskId.map { daysByTask[$0] ?? [] } ?? allDays
        return Streaks.count(doneDays: days, calendar: calendar)
    }

    /// The last seven days, oldest first, and whether the task was done on each.
    func week(for taskId: String, calendar: Calendar = .current) -> [Bool] {
        let days = daysByTask[taskId] ?? []
        let today = calendar.startOfDay(for: Date())
        return (0..<7).reversed().map { offset in
            let day = calendar.date(byAdding: .day, value: -offset, to: today) ?? today
            return days.contains(day)
        }
    }
}

/// Solo home: today's progress, a heatmap, then the task list split into To do and Done today.
struct SoloDashboard: View {
    let spaceId: String
    let triggers: [Trigger]
    let events: [TriggerEvent]
    let spaces: [Space]
    let togglingId: String?
    let onToggle: (Trigger) -> Void
    var onReadTag: (() -> Void)?
    /// Opens the Create form. Shown as a Create task pill floating just above the bottom bar.
    var onCreate: (() -> Void)? = nil

    @State private var deleteRequest: ConfirmRequest?
    @State private var deleteError: String?

    var body: some View {
        let stats = TaskDays(events: events)
        let todo = triggers.filter { !$0.isCompletedToday }
        let done = triggers.filter(\.isCompletedToday)

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Just the tasks: to-do first, done-today after, in one card.
                if !triggers.isEmpty {
                    rows(todo + done, stats: stats)
                }

                if let onReadTag, NFCTagController.isAvailable {
                    TapTagCard(action: onReadTag)
                }

            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .confirmDialog($deleteRequest)
        .deleteErrorAlert($deleteError)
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

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(ApprchFont.footnote(.bold))
            .foregroundStyle(ApprchTheme.inkSecondary)
            .textCase(.uppercase)
            .padding(.leading, 4)
            .padding(.top, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func rows(_ items: [Trigger], stats: TaskDays) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, trigger in
                if index > 0 {
                    Divider().padding(.leading, 72)
                }
                TaskRow(
                    trigger: trigger,
                    spaces: spaces,
                    week: trigger.id.map { stats.week(for: $0) } ?? [],
                    streak: trigger.id.map { stats.streak(for: $0) } ?? 0,
                    isToggling: togglingId == trigger.id,
                    onToggle: { onToggle(trigger) }
                )
                .swipeToDelete {
                    deleteRequest = .deleteTask(trigger, spaces: spaces, error: $deleteError)
                }
            }
        }
        .background(ApprchTheme.surface, in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

struct TodayCard: View {
    /// A space's ID, or `TodayCard.allSpaces` for every task across Solo and groups.
    let spaceId: String
    let done: Int
    let total: Int
    let streak: Int
    /// "Today", or "Today · The Momo Family" for one space's card on Home.
    var title: String = "Today"

    static let allSpaces = "all"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lastDone: Int?
    @State private var bursts = 0
    @State private var lastBurst = Date.distantPast
    @EnvironmentObject private var authVM: AuthViewModel

    private var progress: Double { total == 0 ? 0 : Double(done) / Double(total) }
    @AppStorage(Streaks.showKey) private var showStreaks = true

    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.22), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(ApprchColor.Tertiary.c300, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.smooth(duration: 0.5), value: progress)
                Text("\(done)/\(total)")
                    .font(ApprchFont.subhead(.bold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
            }
            .frame(width: 68, height: 68)
            .padding(.bottom, 16)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(ApprchFont.footnote(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
                Text(headline)
                    .font(ApprchFont.headline(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if showStreaks {
                    HStack(spacing: 4) {
                        if streak > 0 {
                            StreakFlame(size: 14, outer: ApprchColor.Tertiary.c300)
                        }
                        Text(streakText)
                            .font(ApprchFont.footnote(.semibold))
                            .foregroundStyle(.white.opacity(streak > 0 ? 1 : 0.8))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
            }
            .padding(.bottom, 16)

            Spacer(minLength: 0)

            AppiPeek(mood: done == total && total > 0 ? .cheer : .idle, trigger: done, height: 66)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ApprchColor.Primary.c500, in: RoundedRectangle(cornerRadius: 20))
        .overlay(alignment: .leading) {
            // Bursts out of the ring each time a task is checked off, while the ring fills.
            ConfettiBurst(trigger: bursts)
                .frame(width: 100, height: 100)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .combine)
        .sensoryFeedback(.success, trigger: bursts)
        .onChange(of: done, initial: true) { _, new in
            defer { lastDone = new }
            guard let lastDone, new > lastDone else { return }
            burst()
        }
        // A tag log (in or out of the app) for this space.
        .onChange(of: authVM.logCelebration, initial: true) { _, celebration in
            guard let celebration, spaceId == Self.allSpaces || celebration.groupId == spaceId else { return }
            authVM.logCelebration = nil
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                burst()
            }
        }
    }

    /// One pop per log, even when the tag ping and the ring update both arrive.
    private func burst() {
        guard !reduceMotion, Date().timeIntervalSince(lastBurst) > 1.5 else { return }
        lastBurst = Date()
        bursts += 1
    }

    private var headline: String {
        if total == 0 { return "No tasks yet" }
        if done == total { return "All done!" }
        return "\(done) of \(total) done"
    }

    private var streakText: String {
        switch streak {
        case 0: return "Start a streak today"
        case 1: return "1-day streak"
        default: return "\(streak)-day streak"
        }
    }
}

/// A two-tone flame: a bright outer flame with a red core.
struct StreakFlame: View {
    var size: CGFloat = 14
    /// Yellow on the blue card; a deeper orange on white so it still stands out.
    var outer: Color = Color(hex: 0xF59E0B)
    var inner: Color = Color(hex: 0xE5372B)

    var body: some View {
        Image(systemName: "flame.fill")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(outer)
            .overlay(alignment: .bottom) {
                Image(systemName: "flame.fill")
                    .font(.system(size: size * 0.52, weight: .semibold))
                    .foregroundStyle(inner)
                    .offset(y: -size * 0.04)
            }
            .accessibilityHidden(true)
    }
}

/// A small Appi peeking up from the bottom edge of a card.
/// He cheers each time another task gets done, then settles back to idle.
struct AppiPeek: View {
    enum Mood { case idle, cheer }
    let mood: Mood
    /// Changes when something worth a cheer happens.
    let trigger: Int
    var height: CGFloat = 84

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var clip: Clip = .idle
    @State private var lastTrigger: Int?
    @State private var pokes = 0
    @State private var wiggles = 0
    @GestureState private var isPressed = false

    private static let animation = LottieAnimation.named("appi")

    private enum Clip: String { case idle, cheer, poke }

    var body: some View {
        let scale = height / WelcomeLayout.appiHeight
        LottieView(animation: Self.animation)
            .resizable()
            .playbackMode(playback)
            .animationDidFinish { completed in
                if completed, clip != .idle { clip = .idle }
            }
            .frame(width: WelcomeLayout.canvas.width * scale, height: WelcomeLayout.canvas.height * scale)
            // His dome is 319 wide in the 393-wide canvas; leave a little room on each side.
            .frame(width: 330 * scale, height: height, alignment: .bottom)
            .clipped()
            .contentShape(.rect)
            // Same feel as the welcome screens: squish while pressed, wiggle on release.
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isPressed) { _, pressed, _ in pressed = true }
            )
            .scaleEffect(
                x: isPressed && !reduceMotion ? 1.05 : 1,
                y: isPressed && !reduceMotion ? 0.9 : 1,
                anchor: .bottom
            )
            .animation(.spring(duration: 0.3, bounce: 0.55), value: isPressed)
            .keyframeAnimator(initialValue: CGFloat(0), trigger: reduceMotion ? 0 : wiggles) { content, x in
                content.offset(x: x)
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(5, duration: 0.045)
                    CubicKeyframe(-5, duration: 0.06)
                    CubicKeyframe(3, duration: 0.06)
                    CubicKeyframe(-2, duration: 0.06)
                    CubicKeyframe(0, duration: 0.05)
                }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: pokes)
            .onChange(of: isPressed) { _, pressed in
                if pressed {
                    pokes += 1
                    if !reduceMotion { clip = .poke }
                } else {
                    wiggles += 1
                }
            }
            .onChange(of: trigger, initial: true) { _, new in
                defer { lastTrigger = new }
                guard let lastTrigger, new > lastTrigger, !reduceMotion else { return }
                clip = .cheer
            }
            .onChange(of: mood) { _, mood in
                if mood == .cheer, !reduceMotion { clip = .cheer }
            }
    }

    private var playback: LottiePlaybackMode {
        if reduceMotion { return .paused(at: .marker("idle")) }
        return .playing(.marker(clip.rawValue, loopMode: clip == .idle ? .loop : .playOnce))
    }
}

extension AppiPeek.Mood: Equatable {}

/// One task's year at a glance, with a picker to choose which task.
private struct HeatmapCard: View {
    let triggers: [Trigger]
    let spaces: [Space]
    let stats: TaskDays
    @AppStorage("soloHeatmapTaskId") private var chosenId = ""

    private var chosen: Trigger? {
        triggers.first(where: { $0.id == chosenId }) ?? triggers.first
    }

    var body: some View {
        if let chosen, let taskId = chosen.id {
            VStack(alignment: .leading, spacing: 12) {
                Menu {
                    ForEach(triggers) { trigger in
                        Button {
                            chosenId = trigger.id ?? ""
                        } label: {
                            if trigger.id == taskId {
                                Label("\(trigger.icon) \(trigger.name)", systemImage: "checkmark")
                            } else {
                                Text("\(trigger.icon) \(trigger.name)")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(chosen.icon)
                        Text(chosen.name)
                            .font(ApprchFont.subhead(.semibold))
                            .foregroundStyle(ApprchTheme.ink)
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(ApprchTheme.inkSecondary)
                    }
                }
                .accessibilityLabel("Heatmap for \(chosen.name). Choose a task.")

                // Tapping the heatmap opens that task.
                NavigationLink {
                    TriggerDetailView(trigger: chosen, spaces: spaces)
                } label: {
                    ContributionGraphView(events: stats.eventsByTask[taskId] ?? [], accent: chosen.accent,
                                          weeks: PlusRules.historyWeeks(userHasPlus: PlusStore.shared.isPlus))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens \(chosen.name)")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ApprchTheme.surface, in: RoundedRectangle(cornerRadius: 20))
        }
    }
}

struct TaskRow: View {
    let trigger: Trigger
    let spaces: [Space]
    /// Groups show who logged it last instead of the week dots.
    var subtitle: String? = nil
    let week: [Bool]
    let streak: Int
    let isToggling: Bool
    let onToggle: () -> Void

    @AppStorage(Streaks.showKey) private var showStreaks = true

    var body: some View {
        HStack(spacing: 12) {
            NavigationLink {
                TriggerDetailView(trigger: trigger, spaces: spaces)
            } label: {
                HStack(spacing: 12) {
                    Text(trigger.icon)
                        .font(.title2)
                        .frame(width: 44, height: 44)
                        .background(trigger.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))

                    VStack(alignment: .leading, spacing: 6) {
                        Text(trigger.name)
                            .font(ApprchFont.subhead(.semibold))
                            .foregroundStyle(ApprchTheme.ink)
                            .lineLimit(2)
                        if let subtitle {
                            Text(subtitle)
                                .font(ApprchFont.caption())
                                .foregroundStyle(ApprchTheme.inkSecondary)
                                .lineLimit(1)
                        }
                        HStack(spacing: 8) {
                            if let due = trigger.dueState {
                                DuePill(state: due)
                            }
                            // A small version of the task's main view (week dots, freshness bar, 3/8…).
                            TaskVisualCompact(kind: trigger.viewKind, trigger: trigger, week: week)
                            if showStreaks && streak >= 2 {
                                HStack(spacing: 2) {
                                    StreakFlame(size: 12)
                                    Text("\(streak)")
                                        .font(ApprchFont.caption(.bold))
                                        .foregroundStyle(ApprchTheme.ink)
                                        .monospacedDigit()
                                }
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(showStreaks && streak >= 2 ? "\(streak)-day streak" : "")

            Button(action: onToggle) {
                ZStack {
                    Circle()
                        .strokeBorder(trigger.isCompletedToday ? trigger.accent : ApprchTheme.hairline, lineWidth: 2)
                    if trigger.isCompletedToday {
                        Circle().fill(trigger.accent)
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                    } else if trigger.isCounted {
                        // Counted goals count up one per tap.
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(trigger.accent)
                    }
                }
                .frame(width: 30, height: 30)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(isToggling)
            .accessibilityLabel(
                trigger.isCounted
                    ? "Add one to \(trigger.name), \(trigger.todayCount) of \(trigger.dailyTarget ?? 0) today"
                    : trigger.isCompletedToday ? "Mark \(trigger.name) not done today" : "Mark \(trigger.name) done today"
            )
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
    }
}

struct WeekDots: View {
    let days: [Bool]
    let accent: Color

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, done in
                Circle()
                    .fill(done ? accent : ApprchTheme.track)
                    .overlay {
                        if index == days.count - 1 && !done {
                            Circle().strokeBorder(accent.opacity(0.6), lineWidth: 1)
                        }
                    }
                    .frame(width: 8, height: 8)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(days.filter { $0 }.count) of the last 7 days")
    }
}

private struct TapTagCard: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "wave.3.right")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(ApprchTheme.accent)
                    .frame(width: 44, height: 44)
                    .background(ApprchTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tap a tag")
                        .font(ApprchFont.subhead(.semibold))
                        .foregroundStyle(ApprchTheme.ink)
                    Text("Hold your iPhone near a sticker to log its task.")
                        .font(ApprchFont.caption())
                        .foregroundStyle(ApprchTheme.inkSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(ApprchTheme.inkSecondary)
            }
            .padding(12)
            .background(ApprchTheme.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(ApprchTheme.accent.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            )
        }
        .buttonStyle(.plain)
    }
}

/// A small confetti pop in brand colors, kept inside whatever it overlays.
struct ConfettiBurst: View {
    enum Palette { case onBlue, onLight }
    let trigger: Int
    var palette: Palette = .onBlue

    @State private var pieces: [Piece] = []

    private struct Piece: Identifiable {
        let id = UUID()
        let color: Color
        let size: CGSize
        let target: CGSize
        let spin: Double
        let delay: Double
        var fired = false
    }

    private var colors: [Color] {
        switch palette {
        case .onBlue:
            return [ApprchColor.Tertiary.c300, .white, ApprchColor.Primary.c200, Color(hex: 0xFF8FB1), Color(hex: 0xF59E0B)]
        case .onLight:
            return [ApprchColor.Primary.c500, ApprchColor.Tertiary.c400, Color(hex: 0xFF5C8A), Color(hex: 0xF59E0B), Color(hex: 0x22C55E)]
        }
    }

    var body: some View {
        ZStack {
            ForEach(pieces) { piece in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(piece.color)
                    .frame(width: piece.size.width, height: piece.size.height)
                    .rotationEffect(.degrees(piece.fired ? piece.spin : 0))
                    .offset(piece.fired ? piece.target : .zero)
                    .opacity(piece.fired ? 0 : 1)
                    .scaleEffect(piece.fired ? 0.6 : 1)
                    .animation(.easeOut(duration: 1.1).delay(piece.delay), value: piece.fired)
            }
        }
        .onChange(of: trigger) { _, _ in fire() }
        .accessibilityHidden(true)
    }

    private func fire() {
        pieces = (0..<26).map { _ in
            let angle = Double.random(in: 0..<(2 * .pi))
            let distance = CGFloat.random(in: 60...150)
            return Piece(
                color: colors.randomElement() ?? .white,
                size: CGSize(width: .random(in: 4...7), height: .random(in: 6...11)),
                // A little extra drop so it falls like paper.
                target: CGSize(width: cos(angle) * distance * 1.6, height: sin(angle) * distance + 40),
                spin: .random(in: -360...360),
                delay: .random(in: 0...0.08)
            )
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(20))
            for index in pieces.indices { pieces[index].fired = true }
            try? await Task.sleep(for: .milliseconds(1400))
            pieces.removeAll { $0.fired }
        }
    }
}

/// Fresh / Due soon / Overdue in soft, calm colors. Never alarm red.
struct DuePill: View {
    let state: DueState

    private var colors: (fill: Color, text: Color) {
        switch state {
        case .fresh: return (Color(hex: "#DFF3E4"), Color(hex: "#2E7D4F"))
        case .dueSoon: return (Color(hex: "#FBEFD5"), Color(hex: "#8A6116"))
        case .overdue: return (Color(hex: "#E6E3F5"), Color(hex: "#5A4E8C"))
        }
    }

    var body: some View {
        Text(state.title)
            .font(ApprchFont.caption(.semibold))
            .foregroundStyle(colors.text)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(colors.fill, in: Capsule())
            .accessibilityLabel(state.title)
    }
}
