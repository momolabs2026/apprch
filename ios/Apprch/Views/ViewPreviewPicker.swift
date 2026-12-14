import SwiftUI
import FirebaseFirestore

/// Create/Edit task: pick how the task shows, with a live preview built from sample logs.
struct ViewPreviewPicker: View {
    @Binding var kind: TaskViewKind
    /// The template's own view. Only matters if views ever go behind Plus (PlusRules).
    let templateDefault: TaskViewKind
    let name: String
    let icon: String
    let accentHex: String
    let intervalDays: Int
    let toleranceDays: Int
    let dailyTarget: Int
    /// Views already saved on the task stay selectable even if they'd now need Plus.
    var alreadyChosen: TaskViewKind? = nil

    @ObservedObject private var plus = PlusStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var paywallReason: PlusFeature?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(TaskViewKind.allCases) { option in
                        chip(option)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 2)
            }
            .padding(.horizontal, -16)

            Text(kind.subtitle)
                .font(ApprchFont.footnote())
                .foregroundStyle(ApprchTheme.inkSecondary)
                .id("subtitle-\(kind.rawValue)")

            preview
        }
        .sheet(item: $paywallReason) { reason in
            PaywallView(reason: reason)
        }
    }

    private func isLocked(_ option: TaskViewKind) -> Bool {
        !plus.isPlus && option != alreadyChosen
            && !PlusRules.isViewFree(option, templateDefault: templateDefault)
    }

    private func chip(_ option: TaskViewKind) -> some View {
        let selected = option == kind
        let locked = isLocked(option)
        let accent = Color(hex: accentHex)
        return Button {
            if locked {
                paywallReason = option == .whoDidIt ? .personSplit : .moreViews
            } else if !selected {
                if reduceMotion { kind = option } else { withAnimation(.easeInOut(duration: 0.25)) { kind = option } }
            }
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    MiniViewGlyph(kind: option, accent: accent)
                        .frame(width: 56, height: 40)
                        .opacity(locked ? 0.45 : 1)
                    if locked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(ApprchTheme.inkSecondary)
                            .padding(3)
                    }
                }
                Text(option.title)
                    .font(ApprchFont.caption(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? ApprchTheme.ink : ApprchTheme.inkSecondary)
                    .lineLimit(1)
            }
            .padding(8)
            .frame(width: 80)
            .background(selected ? accent.opacity(0.12) : ApprchTheme.track.opacity(0.5),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(selected ? accent : .clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(locked ? "\(option.title), needs Apprch Plus" : option.title)
        .accessibilityHint(option.subtitle)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var preview: some View {
        let sample = PreviewSample.make(
            kind: kind, name: name, icon: icon, accentHex: accentHex,
            intervalDays: intervalDays, toleranceDays: toleranceDays, dailyTarget: dailyTarget
        )
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(icon)
                    .font(.system(size: 20))
                    .frame(width: 34, height: 34)
                    .background(Color(hex: accentHex).opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(sample.trigger.name)
                    .font(ApprchFont.body(.semibold))
                    .foregroundStyle(ApprchTheme.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            TaskVisualView(kind: kind, trigger: sample.trigger, events: sample.events,
                           names: sample.names, myUid: PreviewSample.me)
            .id(kind)
            .transition(reduceMotion ? .identity : .opacity)
            .allowsHitTesting(false)
            Text("Preview · sample data")
                .font(ApprchFont.caption())
                .foregroundStyle(ApprchTheme.inkSecondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(16)
        .background(ApprchTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(ApprchTheme.hairline, lineWidth: 1)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview with sample data: \(sample.trigger.name) shown as \(kind.title). \(kind.subtitle).")
    }
}

/// A tiny drawing of each view for the picker chips.
private struct MiniViewGlyph: View {
    let kind: TaskViewKind
    let accent: Color

    var body: some View {
        switch kind {
        case .freshness:
            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(ApprchTheme.track).frame(height: 8)
                    .overlay(alignment: .leading) { Capsule().fill(accent).frame(width: 34, height: 8) }
                Capsule().fill(ApprchTheme.track).frame(width: 30, height: 5)
            }
            .padding(.horizontal, 4)
        case .weekStrip:
            HStack(spacing: 3) {
                ForEach(0..<7, id: \.self) { i in
                    Circle().fill([0, 1, 3, 4, 6].contains(i) ? accent : ApprchTheme.track)
                        .frame(width: 6, height: 6)
                }
            }
        case .fillGoal:
            ZStack {
                Circle().stroke(ApprchTheme.track, lineWidth: 5)
                Circle().trim(from: 0, to: 0.65)
                    .stroke(accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 30, height: 30)
        case .whoDidIt:
            VStack(spacing: 4) {
                HStack(spacing: 0) {
                    Rectangle().fill(accent).frame(width: 30)
                    Rectangle().fill(accent.opacity(0.4)).frame(width: 18)
                }
                .frame(height: 8)
                .clipShape(Capsule())
                HStack(spacing: 4) {
                    Circle().fill(accent).frame(width: 9, height: 9)
                    Circle().fill(accent.opacity(0.4)).frame(width: 9, height: 9)
                }
            }
        case .statusCard:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(accent)
        case .heatmap:
            VStack(spacing: 2) {
                ForEach(0..<4, id: \.self) { row in
                    HStack(spacing: 2) {
                        ForEach(0..<7, id: \.self) { col in
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(accent.opacity([0.15, 0.4, 0.7, 1][(row * 3 + col * 5) % 4]))
                                .frame(width: 5, height: 5)
                        }
                    }
                }
            }
        }
    }
}

/// Believable sample logs for the preview, shaped by how often the task happens.
enum PreviewSample {
    static let me = "preview-me"
    static let partner = "preview-sam"

    struct Result {
        let trigger: Trigger
        let events: [TriggerEvent]
        let names: [String: String]
    }

    static func make(kind: TaskViewKind, name: String, icon: String, accentHex: String,
                     intervalDays: Int, toleranceDays: Int, dailyTarget: Int,
                     now: Date = Date(), calendar: Calendar = .current) -> Result {
        let today = calendar.startOfDay(for: now)
        let step = max(1, intervalDays)
        var events: [TriggerEvent] = []
        // About 10 weeks back, on schedule with a few skipped and a few early, alternating people.
        var day = 0
        var index = 0
        while day <= 70 {
            let skip = index % 5 == 3
            if !skip, let date = calendar.date(byAdding: .day, value: -day, to: today) {
                let hour = 8 + (index * 5) % 12
                let at = calendar.date(byAdding: .hour, value: hour, to: date) ?? date
                if at <= now || day > 0 {
                    events.append(event(at: min(at, now), by: index % 3 == 2 ? partner : me))
                }
            }
            day += step == 1 ? 1 : (index % 4 == 1 ? step - 1 : step)
            index += 1
        }
        // A counted goal fills part of today.
        let target = max(1, dailyTarget)
        let todaySoFar = kind == .fillGoal ? max(1, Int((Double(target) * 0.6).rounded())) : 0
        let last = events.map(\.date).max()

        let trigger = Trigger(
            id: nil,
            groupId: "preview",
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Your task" : name,
            icon: icon,
            notificationMessage: "",
            visualizationType: kind == .fillGoal ? VisualizationType.counter.rawValue : VisualizationType.log.rawValue,
            createdByUid: me,
            createdAt: nil,
            lastLoggedAt: last.map { Timestamp(date: $0) },
            lastLoggedByUid: events.first?.loggedByUid,
            eventCount: events.count,
            accentColorHex: accentHex,
            tags: nil,
            template: nil,
            intervalDays: intervalDays,
            toleranceDays: toleranceDays,
            defaultView: kind.rawValue,
            dailyTarget: kind == .fillGoal ? target : nil,
            countDay: kind == .fillGoal ? Trigger.dayKey() : nil,
            countToday: todaySoFar
        )
        return Result(trigger: trigger, events: events, names: [me: "You", partner: "Sam"])
    }

    private static func event(at date: Date, by uid: String) -> TriggerEvent {
        TriggerEvent(id: nil, groupId: "preview", taskId: "preview", loggedByUid: uid,
                     timestamp: Timestamp(date: date), metadata: nil)
    }
}
