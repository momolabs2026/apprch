import SwiftUI
import FirebaseFirestore

// Home as a playground: a dot-grid page with widgets in three sizes, like iOS widgets.
// Each view is designed for each size (not just scaled), and everything fits its card.

// MARK: Grid metrics

/// The dot grid and the widget grid share one spacing, so cards line up on the dots.
struct PlaygroundMetrics {
    /// Distance between dots, and the gap between cards.
    let step: CGFloat
    /// Left and right margin.
    let inset: CGFloat
    /// One column (and a Small widget's side).
    let column: CGFloat
    /// Full width inside the margins.
    let width: CGFloat

    init(containerWidth: CGFloat, targetStep: CGFloat = 22, inset: CGFloat = 16) {
        let usable = max(100, containerWidth - inset * 2)
        // An odd number of steps across, so two columns and the gap all land on dots.
        var count = Int((usable / targetStep).rounded())
        if count % 2 == 0 { count += 1 }
        count = max(5, count)
        step = usable / CGFloat(count)
        self.inset = inset
        width = usable
        column = step * CGFloat(count - 1) / 2
    }

    func size(for size: WidgetSize) -> CGSize {
        switch size {
        case .small: return CGSize(width: column, height: column)
        case .medium: return CGSize(width: width, height: column)
        case .large: return CGSize(width: width, height: column * 2 + step)
        }
    }
}

/// A notebook page: soft dots on a paper tone. Drawn once with Canvas.
struct DotGridBackground: View {
    let step: CGFloat
    var originX: CGFloat = 0
    var originY: CGFloat = 0
    @Environment(\.colorScheme) private var scheme

    static func paper(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.09, green: 0.09, blue: 0.10) : Color(red: 0.975, green: 0.968, blue: 0.952)
    }

    var body: some View {
        Canvas { context, size in
            let dot = Color.primary.opacity(scheme == .dark ? 0.16 : 0.18)
            let radius: CGFloat = 0.75
            var y = originY
            while y <= size.height {
                var x = originX
                while x <= size.width {
                    context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)), with: .color(dot))
                    x += step
                }
                y += step
            }
        }
        .background(Self.paper(scheme))
        .accessibilityHidden(true)
    }
}

// MARK: Packing

/// Rows of the 2-column grid. Smalls sit side by side; Medium and Large take a whole row.
enum PlaygroundRow: Identifiable {
    case pair(HomeWidget, HomeWidget?)
    case full(HomeWidget)

    var id: String {
        switch self {
        case .pair(let a, let b): return a.id.uuidString + (b?.id.uuidString ?? "")
        case .full(let w): return w.id.uuidString
        }
    }

    static func pack(_ widgets: [HomeWidget]) -> [PlaygroundRow] {
        PlaygroundPacking.rows(widgets, isSmall: { $0.resolvedSize == .small }).map { row in
            switch row {
            case .pair(let first, let second): return .pair(first, second)
            case .full(let widget): return .full(widget)
            }
        }
    }
}

// MARK: Card chrome

/// A widget card at its exact grid size: header plus a body designed for that size.
struct PlaygroundCard<Content: View>: View {
    let size: WidgetSize
    let frame: CGSize
    let icon: String
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: size == .small ? 6 : 10) {
            HStack(spacing: 6) {
                Text(icon)
                    .font(.system(size: size == .small ? 15 : 18))
                Text(title)
                    .font(size == .small ? ApprchFont.caption(.semibold) : ApprchFont.subhead(.semibold))
                    .foregroundStyle(ApprchTheme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if let subtitle, size != .small {
                    Text(subtitle)
                        .font(ApprchFont.caption(.semibold))
                        .foregroundStyle(ApprchTheme.inkSecondary)
                        .lineLimit(1)
                }
            }
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(size == .small ? 12 : 14)
        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        .background(ApprchTheme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.05), radius: 6, y: 2)
    }
}

// MARK: Sized views

/// One task drawn for one widget size.
struct SizedTaskVisual: View {
    let kind: TaskViewKind
    let size: WidgetSize
    let trigger: Trigger
    let events: [TriggerEvent]
    var names: [String: String] = [:]
    var myUid: String? = nil
    /// Counted goals on Home: the Small ring's + button.
    var onAdd: (() -> Void)? = nil

    private var accent: Color { trigger.accent }
    private var sorted: [TriggerEvent] { events.sorted { $0.date > $1.date } }
    private var lastDate: Date? { trigger.lastLoggedAt?.dateValue() ?? sorted.first?.date }

    var body: some View {
        switch kind {
        case .freshness: freshness
        case .weekStrip: weekStrip
        case .fillGoal: fillGoal
        case .whoDidIt: whoDidIt
        case .statusCard: status
        case .heatmap: heatmap
        }
    }

    private func who(_ uid: String?) -> String {
        guard let uid else { return "Someone" }
        if uid == myUid { return "You" }
        return names[uid]?.split(separator: " ").first.map(String.init) ?? "Someone"
    }

    private func short(_ date: Date) -> String { ActivityView.relative(date) }

    // Freshness: S ring + "6h ago"; M meter + due text; L meter + last 5.
    @ViewBuilder private var freshness: some View {
        let interval = trigger.intervalDays ?? TaskSchedule.defaultIntervalDays
        let remaining = Freshness.remaining(lastDone: lastDate, intervalDays: interval) ?? 0
        switch size {
        case .small:
            VStack(spacing: 6) {
                Ring(fraction: remaining, accent: accent, lineWidth: 9) {
                    Image(systemName: "hourglass")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Text(lastDate.map(short) ?? "Not yet")
                    .font(ApprchFont.caption(.semibold))
                    .foregroundStyle(ApprchTheme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        case .medium:
            FreshnessMeter(trigger: trigger)
        case .large:
            VStack(alignment: .leading, spacing: 14) {
                FreshnessMeter(trigger: trigger)
                SectionLabel("Last 5 times")
                RecentList(items: Array(sorted.prefix(5)).map { ($0.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()), who($0.loggedByUid)) }, accent: accent)
            }
        }
    }

    // Week strip: S "5/7" + dots; M full strip; L strip + 4 weeks.
    @ViewBuilder private var weekStrip: some View {
        let doneDays = Set(events.map(\.date))
        let days = WeekStrip.days(doneDays: doneDays)
        switch size {
        case .small:
            VStack(alignment: .leading, spacing: 8) {
                Spacer(minLength: 0)
                Text("\(days.filter { $0 }.count)/7")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(ApprchTheme.ink)
                    .monospacedDigit()
                Text("this week")
                    .font(ApprchFont.caption())
                    .foregroundStyle(ApprchTheme.inkSecondary)
                WeekDots(days: days, accent: accent)
            }
        case .medium:
            WeekStripView(doneDays: doneDays, accent: accent)
        case .large:
            VStack(alignment: .leading, spacing: 14) {
                WeekStripView(doneDays: doneDays, accent: accent)
                SectionLabel("Past 4 weeks")
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(1...4, id: \.self) { weeksBack in
                        let past = Calendar.current.date(byAdding: .day, value: -7 * weeksBack, to: Date()) ?? Date()
                        let row = WeekStrip.days(doneDays: doneDays, now: past)
                        HStack(spacing: 10) {
                            Text(weeksBack == 1 ? "1 week ago" : "\(weeksBack) weeks ago")
                                .font(ApprchFont.caption())
                                .foregroundStyle(ApprchTheme.inkSecondary)
                                .frame(width: 84, alignment: .leading)
                            WeekDots(days: row, accent: accent)
                            Spacer(minLength: 0)
                            Text("\(row.filter { $0 }.count)/7")
                                .font(ApprchFont.caption(.semibold))
                                .foregroundStyle(ApprchTheme.inkSecondary)
                                .monospacedDigit()
                        }
                    }
                }
            }
        }
    }

    // Fill goal: S ring "3/8" + "+"; M ring + copy; L + 14-day totals.
    @ViewBuilder private var fillGoal: some View {
        let target = max(1, trigger.dailyTarget ?? 8)
        let done = trigger.todayCount
        switch size {
        case .small:
            ZStack(alignment: .bottomTrailing) {
                Ring(fraction: FillGoal.fraction(done: done, target: target), accent: accent, lineWidth: 10) {
                    Text("\(done)/\(target)")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(ApprchTheme.ink)
                        .monospacedDigit()
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let onAdd {
                    Button(action: onAdd) {
                        Image(systemName: "plus")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(accent, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add one to \(trigger.name)")
                }
            }
        case .medium:
            FillGoalView(done: done, target: target, accent: accent)
        case .large:
            VStack(alignment: .leading, spacing: 14) {
                FillGoalView(done: done, target: target, accent: accent)
                SectionLabel("Last 14 days")
                DailyBars(totals: dailyTotals(days: 14, today: done), target: target, accent: accent)
            }
        }
    }

    /// Logs per day, oldest first, ending today. Today uses the live count for counted goals.
    private func dailyTotals(days: Int, today: Int) -> [Int] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date())
        var totals = Array(repeating: 0, count: days)
        for event in events {
            let diff = calendar.dateComponents([.day], from: calendar.startOfDay(for: event.date), to: start).day ?? 99
            if diff >= 0 && diff < days { totals[days - 1 - diff] += 1 }
        }
        totals[days - 1] = max(totals[days - 1], today)
        return totals
    }

    // Who did it: S avatar + "2h ago"; M last + recent; L recent + split.
    @ViewBuilder private var whoDidIt: some View {
        let lastUid = trigger.lastLoggedByUid ?? sorted.first?.loggedByUid
        switch size {
        case .small:
            VStack(spacing: 6) {
                Spacer(minLength: 0)
                Text(String(who(lastUid).prefix(1)))
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(accent, in: Circle())
                Text(lastDate == nil ? "Not yet" : who(lastUid))
                    .font(ApprchFont.caption(.semibold))
                    .foregroundStyle(ApprchTheme.ink)
                    .lineLimit(1)
                Text(lastDate.map(short) ?? "")
                    .font(ApprchFont.caption())
                    .foregroundStyle(ApprchTheme.inkSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        case .medium:
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text(String(who(lastUid).prefix(1)))
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(accent, in: Circle())
                    VStack(alignment: .leading, spacing: 0) {
                        Text(lastDate == nil ? "Not done yet" : who(lastUid))
                            .font(ApprchFont.headline())
                            .foregroundStyle(ApprchTheme.ink)
                            .lineLimit(1)
                        Text(lastDate.map { "Last time · \(short($0))" } ?? "")
                            .font(ApprchFont.caption())
                            .foregroundStyle(ApprchTheme.inkSecondary)
                            .lineLimit(1)
                    }
                }
                if sorted.count > 1 {
                    RecentList(items: Array(sorted.dropFirst().prefix(2)).map { (short($0.date), who($0.loggedByUid)) }, accent: accent)
                } else if lastDate != nil {
                    Text("Only one log so far")
                        .font(ApprchFont.caption())
                        .foregroundStyle(ApprchTheme.inkSecondary)
                }
            }
        case .large:
            WhoDidItView(events: events, names: names, myUid: myUid, accent: accent)
        }
    }

    // Status: S big check + time; M "Done at 8:42 AM"; L + last 7 days checklist.
    @ViewBuilder private var status: some View {
        let doneToday = lastDate.map { Calendar.current.isDateInToday($0) } ?? false
        switch size {
        case .small:
            VStack(spacing: 6) {
                Spacer(minLength: 0)
                Image(systemName: doneToday ? "checkmark.seal.fill" : "seal")
                    .font(.system(size: 46, weight: .semibold))
                    .foregroundStyle(doneToday ? accent : ApprchTheme.inkSecondary.opacity(0.45))
                Text(doneToday ? (lastDate?.formatted(date: .omitted, time: .shortened) ?? "") : "Not yet")
                    .font(ApprchFont.caption(.semibold))
                    .foregroundStyle(ApprchTheme.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        case .medium:
            StatusCardView(trigger: trigger, events: events, names: names, myUid: myUid)
        case .large:
            VStack(alignment: .leading, spacing: 14) {
                StatusCardView(trigger: trigger, events: events, names: names, myUid: myUid)
                SectionLabel("This week")
                WeekChecklist(events: events, accent: accent)
            }
        }
    }

    // Heatmap: S 5 weeks; M ~16; L ~26 + legend.
    @ViewBuilder private var heatmap: some View {
        switch size {
        case .small: MiniHeatmap(events: events, accent: accent, weeks: 5)
        case .medium: MiniHeatmap(events: events, accent: accent, weeks: 16, caption: true)
        case .large:
            GeometryReader { geo in
                // The grid's natural height at this width, so the stats sit right under it.
                let cell = (geo.size.width - 3 * 25) / 26
                VStack(alignment: .leading, spacing: 14) {
                    MiniHeatmap(events: events, accent: accent, weeks: 26, caption: true, legend: true)
                        .frame(height: 22 + 20 + cell * 7 + 18)
                    HeatmapStats(events: events, accent: accent)
                    SectionLabel("Recent")
                    RecentList(items: Array(sorted.prefix(2)).map { ($0.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()), who($0.loggedByUid)) }, accent: accent)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func eventsIn(weeks: Int) -> Int {
        let since = Date().addingTimeInterval(-Double(weeks * 7) * 86_400)
        return events.filter { $0.date >= since }.count
    }
}

// MARK: Today summary

/// The Today card in three sizes: a ring, the familiar card, or the card plus the task list.
struct SizedTodaySummary: View {
    let size: WidgetSize
    let frame: CGSize
    let title: String
    let spaceId: String
    let tasks: [Trigger]
    let streak: Int

    private var done: Int { tasks.filter(\.isCompletedToday).count }

    var body: some View {
        switch size {
        case .small:
            VStack(spacing: 8) {
                Ring(fraction: tasks.isEmpty ? 0 : Double(done) / Double(tasks.count),
                     accent: ApprchColor.Tertiary.c300, track: .white.opacity(0.22), lineWidth: 10) {
                    Text("\(done)/\(tasks.count)")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                }
                Text(title)
                    .font(ApprchFont.caption(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
            }
            .padding(14)
            .frame(width: frame.width, height: frame.height)
            .background(ApprchColor.Primary.c500, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        case .medium:
            // The card keeps Appi at the bottom; the date sits in the blue above it.
            VStack(alignment: .leading, spacing: 0) {
                Text(Date().formatted(.dateTime.weekday(.wide).month(.wide).day()))
                    .font(ApprchFont.subhead(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                // Each task as a little chip, filled in once it's done today.
                HStack(spacing: 6) {
                    ForEach(Array(tasks.sorted { $0.name < $1.name }.prefix(8)), id: \.name) { task in
                        Text(task.icon)
                            .font(.system(size: 14))
                            .frame(width: 28, height: 28)
                            .background(.white.opacity(task.isCompletedToday ? 0.95 : 0.18), in: Circle())
                            .overlay(alignment: .bottomTrailing) {
                                if task.isCompletedToday {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(ApprchColor.Tertiary.c300, ApprchColor.Primary.c500)
                                        .offset(x: 2, y: 2)
                                }
                            }
                            .accessibilityLabel("\(task.name), \(task.isCompletedToday ? "done" : "not done")")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                Spacer(minLength: 0)
                TodayCard(spaceId: spaceId, done: done, total: tasks.count, streak: streak, title: title)
                    // On Home, holding the card (Appi included) edits Home; Appi’s press would swallow it.
                    .allowsHitTesting(false)
            }
            .frame(width: frame.width, height: frame.height, alignment: .bottom)
                .background(ApprchColor.Primary.c500, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        case .large:
            VStack(spacing: 0) {
                TodayCard(spaceId: spaceId, done: done, total: tasks.count, streak: streak, title: title)
                    // On Home, holding the card (Appi included) edits Home; Appi’s press would swallow it.
                    .allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(tasks.sorted { $0.name < $1.name }.prefix(5)), id: \.name) { task in
                        HStack(spacing: 10) {
                            Text(task.icon).font(.system(size: 18))
                            Text(task.name)
                                .font(ApprchFont.subhead())
                                .foregroundStyle(ApprchTheme.ink)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Image(systemName: task.isCompletedToday ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(task.isCompletedToday ? task.accent : ApprchTheme.inkSecondary.opacity(0.5))
                        }
                    }
                    if tasks.count > 5 {
                        Text("and \(tasks.count - 5) more")
                            .font(ApprchFont.caption())
                            .foregroundStyle(ApprchTheme.inkSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(width: frame.width, height: frame.height, alignment: .top)
            .background(ApprchTheme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.05), radius: 6, y: 2)
        }
    }
}

// MARK: Small building blocks

struct Ring<Label: View>: View {
    let fraction: Double
    let accent: Color
    var track: Color = ApprchTheme.track
    var lineWidth: CGFloat = 8
    @ViewBuilder var label: () -> Label

    var body: some View {
        ZStack {
            Circle().stroke(track, lineWidth: lineWidth)
            if fraction > 0 {
                Circle()
                    .trim(from: 0, to: min(1, fraction))
                    .stroke(accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            label()
        }
        .padding(lineWidth / 2)
        .aspectRatio(1, contentMode: .fit)
    }
}

private struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(ApprchFont.footnote(.semibold))
            .foregroundStyle(ApprchTheme.inkSecondary)
    }
}

private struct RecentList: View {
    let items: [(String, String)]
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 8) {
                    Circle().fill(accent).frame(width: 6, height: 6)
                    Text(item.1)
                        .font(ApprchFont.subhead())
                        .foregroundStyle(ApprchTheme.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(item.0)
                        .font(ApprchFont.caption())
                        .foregroundStyle(ApprchTheme.inkSecondary)
                        .lineLimit(1)
                }
            }
            if items.isEmpty {
                Text("Nothing yet")
                    .font(ApprchFont.caption())
                    .foregroundStyle(ApprchTheme.inkSecondary)
            }
        }
    }
}

/// Bars for daily totals, with a dashed line at the goal.
private struct DailyBars: View {
    let totals: [Int]
    let target: Int
    let accent: Color

    var body: some View {
        GeometryReader { geo in
            let top = CGFloat(max(target, totals.max() ?? 0, 1))
            let gap: CGFloat = 4
            let barWidth = max(2, (geo.size.width - gap * CGFloat(totals.count - 1)) / CGFloat(totals.count))
            ZStack(alignment: .bottomLeading) {
                HStack(alignment: .bottom, spacing: gap) {
                    ForEach(Array(totals.enumerated()), id: \.offset) { index, total in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(total >= target ? accent : accent.opacity(0.35))
                            .frame(width: barWidth, height: max(3, geo.size.height * CGFloat(total) / top))
                            .opacity(index == totals.count - 1 ? 1 : 0.9)
                    }
                }
                Path { path in
                    let y = geo.size.height * (1 - CGFloat(target) / top)
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: geo.size.width, y: y))
                }
                .stroke(ApprchTheme.inkSecondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        .frame(minHeight: 60, maxHeight: 90)
        .accessibilityElement()
        .accessibilityLabel("Daily totals for the last \(totals.count) days. Goal \(target) a day.")
    }
}

/// The last 7 days, one line each, with the time it was done.
private struct WeekChecklist: View {
    let events: [TriggerEvent]
    let accent: Color

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        VStack(alignment: .leading, spacing: 6) {
            ForEach(0..<5, id: \.self) { back in
                let day = calendar.date(byAdding: .day, value: -back, to: today) ?? today
                let first = events.filter { calendar.isDate($0.date, inSameDayAs: day) }.min { $0.date < $1.date }
                HStack(spacing: 10) {
                    Image(systemName: first == nil ? "circle" : "checkmark.circle.fill")
                        .foregroundStyle(first == nil ? ApprchTheme.inkSecondary.opacity(0.45) : accent)
                    Text(back == 0 ? "Today" : back == 1 ? "Yesterday" : day.formatted(.dateTime.weekday(.wide)))
                        .font(ApprchFont.subhead())
                        .foregroundStyle(ApprchTheme.ink)
                    Spacer(minLength: 4)
                    Text(first.map { $0.date.formatted(date: .omitted, time: .shortened) } ?? "—")
                        .font(ApprchFont.caption())
                        .foregroundStyle(ApprchTheme.inkSecondary)
                }
            }
        }
    }
}

/// A heatmap that always fits its space. It shows at least `weeks` weeks; when the card is wider
/// than that needs, it adds older weeks to fill the width rather than leaving a gap.
struct MiniHeatmap: View {
    let events: [TriggerEvent]
    let accent: Color
    let weeks: Int
    /// "12 times in 16 weeks" above the grid, counting the weeks actually drawn.
    var caption = false
    var legend = false

    private static let gap: CGFloat = 3

    var body: some View {
        GeometryReader { geo in
            let captionHeight: CGFloat = caption ? 22 : 0
            let legendHeight: CGFloat = legend ? 20 : 0
            let gridHeight = max(20, geo.size.height - captionHeight - legendHeight)
            let gap = Self.gap
            let byHeight = (gridHeight - gap * 6) / 7
            let byWidth = (geo.size.width - gap * CGFloat(weeks - 1)) / CGFloat(weeks)
            let cell = max(2, min(byHeight, byWidth))
            let columns = max(weeks, Int((geo.size.width + gap) / (cell + gap)))
            VStack(alignment: .leading, spacing: 0) {
                if !caption && !legend { Spacer(minLength: 0) }
                if caption {
                    Text(count(weeks: columns) == 1 ? "Once in \(columns) weeks" : "\(count(weeks: columns)) times in \(columns) weeks")
                        .font(ApprchFont.caption(.semibold))
                        .foregroundStyle(ApprchTheme.inkSecondary)
                        .lineLimit(1)
                        .frame(height: captionHeight, alignment: .topLeading)
                }
                grid(columns: columns, cell: cell)
                    .frame(width: CGFloat(columns) * (cell + gap) - gap, height: cell * 7 + gap * 6)
                    .frame(maxWidth: .infinity)
                if legend {
                    HStack(spacing: 4) {
                        Spacer()
                        Text("Less").font(ApprchFont.caption()).foregroundStyle(ApprchTheme.inkSecondary)
                        ForEach(0..<5, id: \.self) { level in
                            RoundedRectangle(cornerRadius: 2.5).fill(accent.heatmapFill(level: level)).frame(width: 10, height: 10)
                        }
                        Text("More").font(ApprchFont.caption()).foregroundStyle(ApprchTheme.inkSecondary)
                    }
                    .frame(height: legendHeight, alignment: .bottom)
                }
                if !caption && !legend { Spacer(minLength: 0) }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .accessibilityElement()
        .accessibilityLabel("Heatmap of recent weeks")
    }

    private func count(weeks: Int) -> Int {
        let since = Date().addingTimeInterval(-Double(weeks * 7) * 86_400)
        return events.filter { $0.date >= since }.count
    }

    private func grid(columns weeks: Int, cell: CGFloat) -> some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var counts: [Date: Int] = [:]
        for event in events { counts[calendar.startOfDay(for: event.date), default: 0] += 1 }
        let weekday = calendar.component(.weekday, from: today)
        let fromWeekStart = (weekday - calendar.firstWeekday + 7) % 7
        let empty = accent.heatmapFill(level: 0)
        let fills = (1...4).map { accent.heatmapFill(level: $0) }
        let gap = Self.gap
        return Canvas { context, _ in
            for column in 0..<weeks {
                for row in 0..<7 {
                    // Newest week on the right, matching the widget.
                    let offset = (weeks - 1 - column) * 7 + (fromWeekStart - row)
                    let rect = CGRect(x: CGFloat(column) * (cell + gap), y: CGFloat(row) * (cell + gap), width: cell, height: cell)
                    let radius = max(1.5, cell * 0.22)
                    let path = Path(roundedRect: rect, cornerRadius: radius)
                    // Later this week: a faint placeholder, so every column is a whole week.
                    guard offset >= 0, let day = calendar.date(byAdding: .day, value: -offset, to: today) else {
                        context.fill(path, with: .color(empty.opacity(0.35)))
                        continue
                    }
                    let count = counts[day] ?? 0
                    context.fill(path, with: .color(count == 0 ? empty : fills[min(3, count - 1)]))
                    if day == today {
                        // Inside the cell's edge, so it never pokes out of the grid.
                        let inset = Path(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), cornerRadius: max(1, radius - 0.75))
                        context.stroke(inset, with: .color(.primary.opacity(0.55)), lineWidth: 1.5)
                    }
                }
            }
        }
    }
}

/// Three numbers under the Large heatmap: this month, the longest run, and the usual day.
private struct HeatmapStats: View {
    let events: [TriggerEvent]
    let accent: Color

    var body: some View {
        let calendar = Calendar.current
        let days = Set(events.map { calendar.startOfDay(for: $0.date) })
        let monthStart = calendar.dateInterval(of: .month, for: Date())?.start ?? Date()
        let thisMonth = events.filter { $0.date >= monthStart }.count
        let sortedDays = days.sorted()
        var best = 0, run = 0
        var previous: Date?
        for day in sortedDays {
            if let previous, calendar.dateComponents([.day], from: previous, to: day).day == 1 { run += 1 } else { run = 1 }
            best = max(best, run)
            previous = day
        }
        var byWeekday: [Int: Int] = [:]
        for event in events { byWeekday[calendar.component(.weekday, from: event.date), default: 0] += 1 }
        let usual = byWeekday.max { $0.value < $1.value }.map { calendar.weekdaySymbols[$0.key - 1] } ?? "—"
        return HStack(spacing: 10) {
            tile("\(thisMonth)", "this month")
            tile(best == 1 ? "1 day" : "\(best) days", "longest run")
            tile(usual, "usual day")
        }
    }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(ApprchFont.headline())
                .foregroundStyle(ApprchTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(ApprchFont.caption())
                .foregroundStyle(ApprchTheme.inkSecondary)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: Size gallery

/// Every view at Small, Medium and Large with sample data, to judge them side by side.
struct WidgetSizeGallery: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let metrics = PlaygroundMetrics(containerWidth: geo.size.width)
                ScrollView {
                    VStack(alignment: .leading, spacing: metrics.step) {
                        Text("Sample data, so you can compare every size. Nothing here is saved.")
                            .font(ApprchFont.footnote())
                            .foregroundStyle(ApprchTheme.inkSecondary)
                        section("Today summary", metrics: metrics) { size in
                            SizedTodaySummary(size: size, frame: metrics.size(for: size), title: "Today",
                                              spaceId: TodayCard.allSpaces, tasks: Self.sampleTasks, streak: 4)
                        }
                        ForEach(TaskViewKind.allCases) { kind in
                            let sample = Self.sample(kind)
                            section(kind.title, metrics: metrics) { size in
                                PlaygroundCard(size: size, frame: metrics.size(for: size),
                                               icon: sample.trigger.icon, title: sample.trigger.name, subtitle: "Sample") {
                                    SizedTaskVisual(kind: kind, size: size, trigger: sample.trigger,
                                                    events: sample.events, names: sample.names,
                                                    myUid: PreviewSample.me, onAdd: kind == .fillGoal ? {} : nil)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, metrics.inset)
                    .padding(.vertical, metrics.step)
                }
                .background(DotGridBackground(step: metrics.step, originX: metrics.inset, originY: 0).ignoresSafeArea())
            }
            .navigationTitle("All sizes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func section<Card: View>(_ title: String, metrics: PlaygroundMetrics,
                                     @ViewBuilder card: @escaping (WidgetSize) -> Card) -> some View {
        VStack(alignment: .leading, spacing: metrics.step / 2) {
            Text(title)
                .font(ApprchFont.headline())
                .foregroundStyle(ApprchTheme.ink)
            HStack(alignment: .top, spacing: metrics.step) {
                card(.small)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Small · Medium · Large")
                        .font(ApprchFont.caption(.semibold))
                        .foregroundStyle(ApprchTheme.inkSecondary)
                    Text(TaskViewKind.allCases.first { $0.title == title }?.subtitle ?? "How many tasks are done today")
                        .font(ApprchFont.caption())
                        .foregroundStyle(ApprchTheme.inkSecondary)
                }
            }
            card(.medium)
            card(.large)
        }
    }

    static func sample(_ kind: TaskViewKind) -> PreviewSample.Result {
        switch kind {
        case .freshness:
            return PreviewSample.make(kind: kind, name: "Fed Momo", icon: "🐾", accentHex: "#E67E22", intervalDays: 1, toleranceDays: 0, dailyTarget: 8)
        case .weekStrip:
            return PreviewSample.make(kind: kind, name: "Stretch", icon: "✨", accentHex: "#9B59B6", intervalDays: 1, toleranceDays: 0, dailyTarget: 8)
        case .fillGoal:
            return PreviewSample.make(kind: kind, name: "Glasses of water", icon: "💧", accentHex: "#1ABC9C", intervalDays: 1, toleranceDays: 0, dailyTarget: 8)
        case .whoDidIt:
            return PreviewSample.make(kind: kind, name: "Took out the trash", icon: "🗑️", accentHex: "#3498DB", intervalDays: 3, toleranceDays: 1, dailyTarget: 8)
        case .statusCard:
            return PreviewSample.make(kind: kind, name: "Locked the door", icon: "🔒", accentHex: "#34495E", intervalDays: 1, toleranceDays: 0, dailyTarget: 8)
        case .heatmap:
            return PreviewSample.make(kind: kind, name: "Watered plants", icon: "🌱", accentHex: "#2ECC71", intervalDays: 2, toleranceDays: 1, dailyTarget: 8)
        }
    }

    static var sampleTasks: [Trigger] {
        TaskViewKind.allCases.prefix(5).enumerated().map { index, kind in
            var task = sample(kind).trigger
            if index >= 3 { task.lastLoggedAt = Timestamp(date: Date().addingTimeInterval(-3 * 86_400)); task.countToday = 0 }
            return task
        }
    }
}

/// The page tone behind the dot grid, for overscroll and empty space.
struct DotGridBackgroundPaper: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View { DotGridBackground.paper(scheme) }
}

// MARK: iOS-style editing

extension WidgetSize {
    /// The glyph in the long-press menu's size row; filled for the current size.
    func symbol(selected: Bool) -> String {
        switch self {
        case .small: return selected ? "square.fill" : "square"
        case .medium: return selected ? "rectangle.fill" : "rectangle"
        case .large: return selected ? "square.grid.2x2.fill" : "square.grid.2x2"
        }
    }
}

/// One page of the widget gallery: a view type at a size.
struct WidgetOption: Hashable, Identifiable {
    let style: HomeWidgetStyle
    let size: WidgetSize

    var id: String { "\(style.rawValue).\(size.rawValue)" }

    var name: String {
        style == .summary ? "Today" : style.title
    }

    var description: String {
        style == .summary ? "How many tasks are done today, with the streak" : style.subtitle
    }

    static let summaryOptions = WidgetSize.allCases.map { WidgetOption(style: .summary, size: $0) }

    /// Every view that makes sense for this task, each in all three sizes.
    /// Fill goal only for counted tasks; Who did it only in a group.
    static func options(for task: Trigger, isSolo: Bool) -> [WidgetOption] {
        let kinds: [HomeWidgetStyle] = [.freshness, .weekStrip, .fillGoal, .whoDidIt, .statusCard, .heatmap].filter { style in
            switch style {
            case .fillGoal: return task.isCounted
            case .whoDidIt: return !isSolo
            default: return true
            }
        }
        // The task's own view first, like an app's main widget.
        let own = HomeWidgetStyle.allCases.first { $0.viewKind == TaskViewKind.resolve(task.defaultView) }
        let ordered = kinds.sorted { lhs, _ in lhs == own }
        return ordered.flatMap { style in WidgetSize.allCases.map { WidgetOption(style: style, size: $0) } }
    }
}

/// Swipe through a task's widgets, each drawn live at its true size, then add one.
struct WidgetGalleryPages: View {
    let title: String
    let options: [WidgetOption]
    let initial: WidgetOption?
    /// True when the previews use sample data because the task has no logs yet.
    var sample = false
    let actionTitle: String
    let render: (WidgetOption, PlaygroundMetrics) -> AnyView
    let onPick: (WidgetOption) -> Void

    @State private var selection: String = ""

    var body: some View {
        GeometryReader { geo in
            let metrics = PlaygroundMetrics(containerWidth: geo.size.width, inset: 28)
            let current = options.first { $0.id == selection } ?? options.first
            VStack(spacing: 0) {
                Text(title)
                    .font(ApprchFont.headline())
                    .foregroundStyle(ApprchTheme.ink)
                    .padding(.top, 8)
                TabView(selection: $selection) {
                    ForEach(options) { option in
                        VStack {
                            Spacer(minLength: 0)
                            render(option, metrics)
                                .allowsHitTesting(false)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity)
                        .tag(option.id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .indexViewStyle(.page(backgroundDisplayMode: .always))
                .frame(height: metrics.size(for: .large).height + 90)

                if let current {
                    VStack(spacing: 4) {
                        Text("\(current.name) · \(current.size.title)\(sample && current.style != .summary ? " · Sample data" : "")")
                            .font(ApprchFont.headline())
                            .foregroundStyle(ApprchTheme.ink)
                        Text(current.description)
                            .font(ApprchFont.subhead())
                            .foregroundStyle(ApprchTheme.inkSecondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 12)
                    .animation(nil, value: selection)
                }
                Spacer(minLength: 12)
                Button {
                    if let current { onPick(current) }
                } label: {
                    Label(actionTitle, systemImage: actionTitle == "Save" ? "checkmark" : "plus.circle.fill")
                        .font(ApprchFont.body(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(ApprchTheme.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
            }
            .background(DotGridBackground(step: metrics.step, originX: metrics.inset).ignoresSafeArea())
        }
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if selection.isEmpty { selection = (initial ?? options.first)?.id ?? "" }
        }
    }
}

/// The gallery in its own sheet, for Edit Widget.
struct WidgetGallerySheet: View {
    let title: String
    let options: [WidgetOption]
    let initial: WidgetOption?
    var sample = false
    let actionTitle: String
    let render: (WidgetOption, PlaygroundMetrics) -> AnyView
    let onPick: (WidgetOption) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            WidgetGalleryPages(title: title, options: options, initial: initial, sample: sample, actionTitle: actionTitle, render: render) { option in
                onPick(option)
                dismiss()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

/// The gentle wobble of Edit Home. Still when Reduce Motion is on.
struct Jiggle: ViewModifier {
    let on: Bool
    let seed: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tilt = false

    func body(content: Content) -> some View {
        let active = on && !reduceMotion
        // A gentle wobble: under a degree, each widget a touch different.
        let angle = 0.6 + Double(abs(seed) % 4) * 0.08
        content
            .rotationEffect(.degrees(active ? (tilt ? angle : -angle) : 0))
            .onAppear {
                guard active else { return }
                // Each widget starts at its own moment, so they don't move in lockstep.
                let delay = Double(abs(seed) % 9) * 0.03
                withAnimation(.easeInOut(duration: 0.2).repeatForever(autoreverses: true).delay(delay)) {
                    tilt = true
                }
            }
    }
}

/// Edit Home's resize corner, like iOS: a dark-gray arc hugs the bottom-right corner.
/// Drag it and the widget itself snaps between Small, Medium and Large as you cross each size,
/// with a tap of haptics per snap. Nothing follows the finger in between.
struct ResizeHandle: View {
    let size: WidgetSize
    let metrics: PlaygroundMetrics
    var cornerRadius: CGFloat = 22
    /// While dragging: the size to show now. The layout itself only changes on release.
    var onLive: ((WidgetSize) -> Void)? = nil
    var onRelease: (() -> Void)? = nil
    let onSnap: (WidgetSize) -> Void

    /// The size when the finger landed; the drag is measured from its corner.
    @State private var startSize: WidgetSize?
    @State private var snaps = 0

    var body: some View {
        CornerArc(radius: cornerRadius)
            .stroke(Color(white: 0.29), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            .frame(width: 48, height: 48)
            .contentShape(Rectangle())
            .gesture(ImmediateDrag { change in
                let base = startSize ?? size
                if startSize == nil { startSize = size }
                let frame = metrics.size(for: base)
                let next = Self.snap(width: frame.width + change.width, height: frame.height + change.height,
                                     current: size, metrics: metrics)
                if next != size {
                    snaps += 1
                    if let onLive { onLive(next) } else { onSnap(next) }
                }
            } onEnd: { _ in
                startSize = nil
                onRelease?()
            })
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .accessibilityElement()
            .accessibilityLabel("Resize")
            .accessibilityValue(size.title)
            .accessibilityAdjustableAction { direction in
                let all = WidgetSize.allCases
                guard let index = all.firstIndex(of: size) else { return }
                switch direction {
                case .increment: if index < all.count - 1 { onSnap(all[index + 1]) }
                case .decrement: if index > 0 { onSnap(all[index - 1]) }
                @unknown default: break
                }
            }
    }

    /// Like `snap`, but a size only changes once the finger is clearly past the line,
    /// so it doesn't flicker back and forth right at the edge.
    static func snap(width: CGFloat, height: CGFloat, current: WidgetSize, metrics: PlaygroundMetrics) -> WidgetSize {
        let margin = metrics.step
        let wideLine = metrics.column + (metrics.width - metrics.column) / 2
        let tallLine = metrics.column + (metrics.column + metrics.step) / 2
        let wide = current == .small ? width > wideLine + margin : width > wideLine - margin
        if !wide { return .small }
        let tall = current == .large ? height > tallLine - margin : height > tallLine + margin
        return tall ? .large : .medium
    }

    /// Narrow → Small; wide but short → Medium; wide and tall → Large.
    static func snap(width: CGFloat, height: CGFloat, metrics: PlaygroundMetrics) -> WidgetSize {
        if width < metrics.column + (metrics.width - metrics.column) / 2 { return .small }
        if height < metrics.column + (metrics.column + metrics.step) / 2 { return .medium }
        return .large
    }
}

/// The quarter-circle that hugs a widget's bottom-right corner in Edit Home.
private struct CornerArc: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        // Centered where the card's rounded corner is centered, a little outside the card's edge.
        let center = CGPoint(x: rect.maxX - radius, y: rect.maxY - radius)
        var path = Path()
        path.addArc(center: center, radius: radius + 3, startAngle: .degrees(5), endAngle: .degrees(85), clockwise: false)
        return path
    }
}

/// Outside Edit Home: hold a widget and Home starts wiggling. Hold its bottom-right corner and keep
/// moving, and it resizes in the same touch, no lifting in between. Child buttons (Appi, +) still get
/// quick taps; once the hold is recognized it takes the touch from them.
struct HoldToEdit: UIGestureRecognizerRepresentable {
    /// Off in Edit Home, where the corner handle and reordering take over.
    let enabled: Bool
    let size: CGSize
    let onBegin: (_ inCorner: Bool) -> Void
    let onMove: (CGSize) -> Void
    let onEnd: () -> Void

    final class Coordinator {
        var start: CGPoint = .zero
        var corner = false
        var active = false
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0.35
        recognizer.allowableMovement = 12
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        // Entering Edit Home mid-hold must not cancel the hold that's resizing.
        if !context.coordinator.active { recognizer.isEnabled = enabled }
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let point = recognizer.location(in: recognizer.view?.window)
        let coordinator = context.coordinator
        switch recognizer.state {
        case .began:
            let local = context.converter.localLocation
            let zoneX = max(64, size.width * 0.3), zoneY = max(64, size.height * 0.3)
            coordinator.corner = local.x > size.width - zoneX && local.y > size.height - zoneY
            coordinator.start = point
            coordinator.active = true
            onBegin(coordinator.corner)
        case .changed:
            guard coordinator.corner else { return }
            onMove(CGSize(width: point.x - coordinator.start.x, height: point.y - coordinator.start.y))
        case .ended, .cancelled, .failed:
            if coordinator.active {
                coordinator.active = false
                onEnd()
            }
            recognizer.isEnabled = enabled
        default:
            break
        }
    }
}

/// A drag that starts the moment a finger lands, so the scroll view and the reorder drag
/// can't take the touch first. Reports the finger's movement; `onEnd(false)` if cancelled.
private struct ImmediateDrag: UIGestureRecognizerRepresentable {
    let onChange: (CGSize) -> Void
    let onEnd: (Bool) -> Void

    final class Coordinator {
        var start: CGPoint = .zero
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0
        recognizer.allowableMovement = .greatestFiniteMagnitude
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let point = recognizer.location(in: recognizer.view?.window)
        switch recognizer.state {
        case .began:
            context.coordinator.start = point
            onChange(.zero)
        case .changed:
            let start = context.coordinator.start
            onChange(CGSize(width: point.x - start.x, height: point.y - start.y))
        case .ended:
            onEnd(true)
        case .cancelled, .failed:
            onEnd(false)
        default:
            break
        }
    }
}
