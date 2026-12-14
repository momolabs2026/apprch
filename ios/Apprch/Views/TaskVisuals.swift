import SwiftUI
import FirebaseFirestore

// The Phase 2 visualization library. Each view works full size (task detail, Home cards)
// and compact (a task row), reads well with VoiceOver, and skips motion with Reduce Motion on.

/// Shows a task in the chosen view.
struct TaskVisualView: View {
    let kind: TaskViewKind
    let trigger: Trigger
    let events: [TriggerEvent]
    /// Display names by uid, for Who did it and Status.
    var names: [String: String] = [:]
    var myUid: String? = nil

    var body: some View {
        switch kind {
        case .freshness:
            FreshnessMeter(trigger: trigger)
        case .weekStrip:
            WeekStripView(doneDays: Set(events.map(\.date)), accent: trigger.accent)
        case .fillGoal:
            FillGoalView(done: trigger.todayCount, target: trigger.dailyTarget ?? 8, accent: trigger.accent)
        case .whoDidIt:
            if PlusRules.isAvailable(.personSplit, userHasPlus: PlusStore.shared.isPlus) || trigger.templateViewKind == .whoDidIt {
                WhoDidItView(events: events, names: names, myUid: myUid, accent: trigger.accent)
            } else {
                Label("Who-does-what stats are part of Apprch Plus", systemImage: "lock.fill")
                    .font(ApprchFont.footnote())
                    .foregroundStyle(ApprchTheme.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .statusCard:
            StatusCardView(trigger: trigger, events: events, names: names, myUid: myUid)
        case .heatmap:
            ContributionGraphView(events: events, accent: trigger.accent, weeks: 16)
        }
    }
}

/// A short version for task rows. Nil-safe: shows nothing where the full view says it better.
struct TaskVisualCompact: View {
    let kind: TaskViewKind
    let trigger: Trigger
    let week: [Bool]

    var body: some View {
        switch kind {
        case .freshness:
            FreshnessMeter(trigger: trigger, compact: true)
        case .fillGoal:
            FillGoalView(done: trigger.todayCount, target: trigger.dailyTarget ?? 8, accent: trigger.accent, compact: true)
        case .weekStrip:
            HStack(spacing: 6) {
                WeekDots(days: week, accent: trigger.accent)
                Text("\(week.filter { $0 }.count)/7")
                    .font(ApprchFont.caption(.semibold))
                    .foregroundStyle(ApprchTheme.inkSecondary)
                    .monospacedDigit()
            }
        case .statusCard:
            if let last = trigger.lastLoggedAt?.dateValue(), Calendar.current.isDateInToday(last) {
                Text("at \(last.formatted(date: .omitted, time: .shortened))")
                    .font(ApprchFont.caption(.semibold))
                    .foregroundStyle(ApprchTheme.inkSecondary)
            }
        case .whoDidIt, .heatmap:
            if !week.isEmpty {
                WeekDots(days: week, accent: trigger.accent)
            }
        }
    }
}

// MARK: Freshness

struct FreshnessMeter: View {
    let trigger: Trigger
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var interval: Int { trigger.intervalDays ?? TaskSchedule.defaultIntervalDays }
    private var last: Date? { trigger.lastLoggedAt?.dateValue() }
    private var remaining: Double { Freshness.remaining(lastDone: last, intervalDays: interval) ?? 0 }
    private var dueText: String {
        Freshness.dueText(lastDone: last, intervalDays: interval, toleranceDays: trigger.toleranceDays ?? 0)
    }
    private var fill: Color {
        switch trigger.dueState {
        case .fresh: return trigger.accent
        case .dueSoon: return Color(hex: "#E5B556")
        case .overdue, .none: return Color(hex: "#9C93C9")
        }
    }

    var body: some View {
        Group {
            if compact {
                bar(height: 6).frame(width: 56)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(last.map { "Done \(ActivityView.relative($0).lowercased())" } ?? "Not done yet")
                            .font(ApprchFont.headline())
                            .foregroundStyle(ApprchTheme.ink)
                        Spacer()
                        if let due = trigger.dueState { DuePill(state: due) }
                    }
                    bar(height: 12)
                    Text(dueText)
                        .font(ApprchFont.footnote())
                        .foregroundStyle(ApprchTheme.inkSecondary)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Freshness")
        .accessibilityValue("\(Int((remaining * 100).rounded())) percent left. \(dueText)")
    }

    private func bar(height: CGFloat) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(ApprchTheme.track)
                Capsule()
                    .fill(fill)
                    .frame(width: max(remaining > 0 ? height : 0, geo.size.width * remaining))
                    .animation(reduceMotion ? nil : .smooth(duration: 0.5), value: remaining)
            }
        }
        .frame(height: height)
    }
}

// MARK: Week strip

struct WeekStripView: View {
    let doneDays: Set<Date>
    let accent: Color

    var body: some View {
        let days = WeekStrip.days(doneDays: doneDays)
        let count = days.filter { $0 }.count
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        VStack(alignment: .leading, spacing: 10) {
            Text(WeekStrip.summary(count: count))
                .font(ApprchFont.headline())
                .foregroundStyle(ApprchTheme.ink)
            HStack(spacing: 6) {
                ForEach(Array(days.enumerated()), id: \.offset) { index, done in
                    let day = calendar.date(byAdding: .day, value: index - 6, to: today) ?? today
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(done ? accent : ApprchTheme.track)
                            .overlay {
                                if index == 6 && !done {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(accent.opacity(0.6), lineWidth: 1.5)
                                }
                                if done {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .frame(height: 32)
                        Text(day.formatted(.dateTime.weekday(.narrow)))
                            .font(ApprchFont.caption(index == 6 ? .bold : .regular))
                            .foregroundStyle(index == 6 ? ApprchTheme.ink : ApprchTheme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(WeekStrip.summary(count: count))
    }
}

// MARK: Fill goal

struct FillGoalView: View {
    let done: Int
    let target: Int
    let accent: Color
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fraction: Double { FillGoal.fraction(done: done, target: target) }

    var body: some View {
        Group {
            if compact {
                HStack(spacing: 6) {
                    ring(lineWidth: 3).frame(width: 18, height: 18)
                    Text("\(done)/\(target)")
                        .font(ApprchFont.caption(.semibold))
                        .foregroundStyle(ApprchTheme.inkSecondary)
                        .monospacedDigit()
                }
            } else {
                HStack(spacing: 16) {
                    ZStack {
                        ring(lineWidth: 10)
                        Text("\(done)")
                            .font(ApprchFont.title2())
                            .foregroundStyle(ApprchTheme.ink)
                            .monospacedDigit()
                            .contentTransition(reduceMotion ? .identity : .numericText())
                    }
                    .frame(width: 76, height: 76)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(FillGoal.copy(done: done, target: target))
                            .font(ApprchFont.headline())
                            .foregroundStyle(ApprchTheme.ink)
                        Text("Goal: \(target) a day")
                            .font(ApprchFont.footnote())
                            .foregroundStyle(ApprchTheme.inkSecondary)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(done) of \(target) today")
        .accessibilityValue(FillGoal.copy(done: done, target: target))
    }

    private func ring(lineWidth: CGFloat) -> some View {
        ZStack {
            Circle().stroke(ApprchTheme.track, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: fraction)
        }
    }
}

// MARK: Who did it

struct WhoDidItView: View {
    let events: [TriggerEvent]
    let names: [String: String]
    let myUid: String?
    let accent: Color

    private func name(_ uid: String) -> String {
        if uid == myUid { return "You" }
        return names[uid].map { $0.split(separator: " ").first.map(String.init) ?? $0 } ?? "Someone"
    }

    var body: some View {
        let recent = events.sorted { $0.date > $1.date }
        let split = WhoDidIt.split(loggers: events.map { (uid: $0.loggedByUid, date: $0.date) })
        let total = max(1, split.reduce(0) { $0 + $1.count })
        VStack(alignment: .leading, spacing: 14) {
            if let last = recent.first {
                Text("\(name(last.loggedByUid)) · \(ActivityView.relative(last.date))")
                    .font(ApprchFont.headline())
                    .foregroundStyle(ApprchTheme.ink)
            } else {
                Text("Not done yet")
                    .font(ApprchFont.headline())
                    .foregroundStyle(ApprchTheme.ink)
            }

            if !split.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Last 30 days")
                        .font(ApprchFont.caption(.semibold))
                        .foregroundStyle(ApprchTheme.inkSecondary)
                    ForEach(split, id: \.uid) { entry in
                        HStack(spacing: 8) {
                            Text(name(entry.uid))
                                .font(ApprchFont.footnote(.semibold))
                                .foregroundStyle(ApprchTheme.ink)
                                .frame(width: 70, alignment: .leading)
                                .lineLimit(1)
                            GeometryReader { geo in
                                Capsule().fill(ApprchTheme.track)
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(accent)
                                            .frame(width: geo.size.width * Double(entry.count) / Double(total))
                                    }
                            }
                            .frame(height: 8)
                            Text("\(entry.count)")
                                .font(ApprchFont.caption(.semibold))
                                .foregroundStyle(ApprchTheme.inkSecondary)
                                .monospacedDigit()
                                .frame(width: 24, alignment: .trailing)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(name(entry.uid)): \(entry.count) times in the last 30 days")
                    }
                }
            }

            if recent.count > 1 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Recent")
                        .font(ApprchFont.caption(.semibold))
                        .foregroundStyle(ApprchTheme.inkSecondary)
                    ForEach(recent.prefix(4), id: \.date) { event in
                        HStack {
                            Circle().fill(accent).frame(width: 6, height: 6)
                            Text(name(event.loggedByUid))
                                .font(ApprchFont.footnote())
                                .foregroundStyle(ApprchTheme.ink)
                            Spacer()
                            Text(ActivityView.relative(event.date))
                                .font(ApprchFont.caption())
                                .foregroundStyle(ApprchTheme.inkSecondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

// MARK: Status card

struct StatusCardView: View {
    let trigger: Trigger
    let events: [TriggerEvent]
    let names: [String: String]
    let myUid: String?

    var body: some View {
        let last = trigger.lastLoggedAt?.dateValue()
        let doneToday = last.map { Calendar.current.isDateInToday($0) } ?? false
        let who = trigger.lastLoggedByUid.map { $0 == myUid ? "you" : (names[$0]?.split(separator: " ").first.map(String.init) ?? "someone") }
        HStack(spacing: 14) {
            Image(systemName: doneToday ? "checkmark.seal.fill" : "seal")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(doneToday ? trigger.accent : ApprchTheme.inkSecondary.opacity(0.5))
            VStack(alignment: .leading, spacing: 4) {
                if let last, doneToday {
                    Text("Done at \(last.formatted(date: .omitted, time: .shortened)) today")
                        .font(ApprchFont.title2())
                        .foregroundStyle(ApprchTheme.ink)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                    if let who {
                        Text("By \(who)")
                            .font(ApprchFont.footnote())
                            .foregroundStyle(ApprchTheme.inkSecondary)
                    }
                } else {
                    Text("Not yet today")
                        .font(ApprchFont.title2())
                        .foregroundStyle(ApprchTheme.ink)
                    Text(last.map { "Last time: \($0.formatted(.relative(presentation: .named)))" } ?? "Never done")
                        .font(ApprchFont.footnote())
                        .foregroundStyle(ApprchTheme.inkSecondary)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}
