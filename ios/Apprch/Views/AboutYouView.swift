import SwiftUI

/// Optional questions shown once, right after a new account is created and before Setup.
struct AboutYouView: View {
    var savesAnswers = true
    let onFinish: () -> Void

    @EnvironmentObject var authVM: AuthViewModel
    @State private var step = Question.useCases
    @State private var answers = SurveyStore.Answers()
    @State private var isSaving = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                ProgressBar(index: step.rawValue, count: Question.allCases.count)
                Button("Skip") { Task { await finish(skipped: true) } }
                    .buttonStyle(.apprchLink(font: ApprchFont.footnote(.semibold)))
                    .disabled(isSaving)
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)

            ScrollView {
                VStack(spacing: 32) {
                    header
                    chips
                }
                .padding(.horizontal, 24)
                .padding(.top, 72)
                .padding(.bottom, 24)
                .id(step)
                .transition(.asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .leading).combined(with: .opacity)
                ))
            }
            .scrollBounceBehavior(.basedOnSize)

            VStack(spacing: 16) {
                Button {
                    advance()
                } label: {
                    ZStack {
                        Text(step.next == nil ? "Done" : "Continue").opacity(isSaving ? 0 : 1)
                        if isSaving { ProgressView().tint(.white) }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.apprchPrimary)
                .disabled(isSaving)

                Button("Back") {
                    guard let previous = step.previous else { return }
                    withAnimation(.smooth(duration: 0.35)) { step = previous }
                }
                .buttonStyle(.apprchLink)
                .opacity(step.previous == nil ? 0 : 1)
                .disabled(step.previous == nil || isSaving)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
        .background(ApprchTheme.paper.ignoresSafeArea())
    }

    private var header: some View {
        VStack(spacing: 8) {
            if step == .useCases {
                Text(greeting)
                    .font(ApprchFont.subhead(.semibold))
                    .foregroundStyle(ApprchTheme.accent)
            }
            Text(step.title)
                .font(ApprchFont.title())
                .foregroundStyle(ApprchTheme.ink)
            Text(step.allowsMany ? "Optional · Pick any that fit" : "Optional · Pick one")
                .font(ApprchFont.subhead())
                .foregroundStyle(ApprchTheme.inkSecondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private var greeting: String {
        let first = authVM.profileName.split(separator: " ").first.map(String.init) ?? ""
        return first.isEmpty ? "Nice to meet you!" : "Nice to meet you, \(first)!"
    }

    private var chips: some View {
        FlowLayout(spacing: 10) {
            ForEach(step.options, id: \.self) { option in
                let isSelected = isSelected(option)
                Button {
                    toggle(option)
                } label: {
                    HStack(spacing: 6) {
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .bold))
                        }
                        Text(option)
                            .font(ApprchFont.subhead(.semibold))
                    }
                    .foregroundStyle(isSelected ? ApprchTheme.accent : ApprchTheme.ink)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 40)
                    .background(isSelected ? ApprchColor.Primary.c100 : ApprchTheme.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(
                        isSelected ? ApprchTheme.accent : ApprchTheme.hairline,
                        lineWidth: isSelected ? 1.5 : 1
                    ))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selectionCount)
    }

    private var selectionCount: Int {
        answers.useCases.count + answers.usingWith.count
            + (answers.nfcTags == nil ? 0 : 1) + (answers.heardFrom == nil ? 0 : 1)
    }

    private func isSelected(_ option: String) -> Bool {
        switch step {
        case .useCases: return answers.useCases.contains(option)
        case .usingWith: return answers.usingWith.contains(option)
        case .nfcTags: return answers.nfcTags == option
        case .heardFrom: return answers.heardFrom == option
        }
    }

    private func toggle(_ option: String) {
        withAnimation(.snappy(duration: 0.2)) {
            switch step {
            case .useCases: answers.useCases.formSymmetricDifference([option])
            case .usingWith: answers.usingWith.formSymmetricDifference([option])
            case .nfcTags: answers.nfcTags = answers.nfcTags == option ? nil : option
            case .heardFrom: answers.heardFrom = answers.heardFrom == option ? nil : option
            }
        }
    }

    private func advance() {
        if let next = step.next {
            withAnimation(.smooth(duration: 0.35)) { step = next }
        } else {
            Task { await finish(skipped: false) }
        }
    }

    private func finish(skipped: Bool) async {
        isSaving = true
        if savesAnswers {
            try? await SurveyStore.save(answers, skipped: skipped)
        }
        isSaving = false
        withAnimation(.smooth(duration: 0.4)) { onFinish() }
    }
}

private enum Question: Int, CaseIterable {
    case useCases, usingWith, nfcTags, heardFrom

    var title: String {
        switch self {
        case .useCases: return "What will you use Apprch for?"
        case .usingWith: return "Who will you use it with?"
        case .nfcTags: return "Do you have NFC tags yet?"
        case .heardFrom: return "How did you hear about Apprch?"
        }
    }

    var allowsMany: Bool {
        self == .useCases || self == .usingWith
    }

    var options: [String] {
        switch self {
        case .useCases:
            return ["Chores & home", "Pets", "Plants", "Meds & health", "Habits", "Work", "Something else"]
        case .usingWith:
            return ["Just me", "Partner", "Roommates", "Family", "Coworkers"]
        case .nfcTags:
            return ["Yes, I have some", "Not yet", "What’s an NFC tag?"]
        case .heardFrom:
            return ["Friend or family", "Instagram", "TikTok", "App Store", "Reddit", "Somewhere else"]
        }
    }

    var next: Question? { Question(rawValue: rawValue + 1) }
    var previous: Question? { Question(rawValue: rawValue - 1) }
}

private struct ProgressBar: View {
    let index: Int
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i <= index ? ApprchTheme.accent : ApprchTheme.hairline)
                    .frame(height: 4)
            }
        }
        .animation(.smooth, value: index)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Question")
        .accessibilityValue("\(index + 1) of \(count)")
    }
}

/// Wraps chips onto new lines, centering each line.
private struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(for: subviews, width: proposal.width ?? .infinity)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(for: subviews, width: bounds.width) {
            var x = bounds.minX + (bounds.width - row.width) / 2
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(for subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let extra = rows[rows.count - 1].indices.isEmpty ? size.width : size.width + spacing
            if rows[rows.count - 1].width + extra > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            let isFirst = rows[rows.count - 1].indices.isEmpty
            rows[rows.count - 1].indices.append(index)
            rows[rows.count - 1].width += isFirst ? size.width : size.width + spacing
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}
