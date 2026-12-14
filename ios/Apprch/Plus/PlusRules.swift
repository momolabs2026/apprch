import Foundation

/// What's free and what needs Apprch Plus. Foundation only, so it can be unit tested.
/// Logging tasks is always free.
enum PlusFeature: String, CaseIterable, Identifiable {
    case moreMembers
    case moreGroups
    case moreViews
    case fullHistory
    case csvExport
    case moreWidgets
    case personSplit

    var id: String { rawValue }
}

enum PlusRules {
    /// The one place that says what needs Plus. Everything else is free for everyone.
    /// Add a feature here to put it behind Plus; the app's checks all read this.
    static let plusFeatures: Set<PlusFeature> = [.moreMembers, .moreGroups]

    static func needsPlus(_ feature: PlusFeature) -> Bool { plusFeatures.contains(feature) }

    /// People in one group on the free plan. Matches firestore.rules and the joinGroup function.
    static let freeMemberLimit = 2
    /// Groups (besides your own Solo space) on the free plan.
    static let freeGroupLimit = 1
    /// Days of history shown on the free plan.
    static let freeHistoryDays = 90
    /// Task widgets on Home on the free plan. Today summary cards are always free.
    static let freeTaskWidgetLimit = 1

    /// A group can take one more person if it's under the free cap, or it (or you) has Plus.
    static func canAddMember(currentMembers: Int, groupHasPlus: Bool, userHasPlus: Bool) -> Bool {
        !needsPlus(.moreMembers) || groupHasPlus || userHasPlus || currentMembers < freeMemberLimit
    }

    /// Creating or joining one more group, given how many non-Solo groups you're already in.
    static func canAddGroup(currentGroups: Int, userHasPlus: Bool) -> Bool {
        !needsPlus(.moreGroups) || userHasPlus || currentGroups < freeGroupLimit
    }

    /// Every task's own default view and the heatmap are free; the rest are Plus.
    static func isViewFree(_ kind: TaskViewKind, templateDefault: TaskViewKind) -> Bool {
        !needsPlus(.moreViews) || kind == .heatmap || kind == templateDefault
    }

    static func canAddTaskWidget(currentTaskWidgets: Int, userHasPlus: Bool) -> Bool {
        !needsPlus(.moreWidgets) || userHasPlus || currentTaskWidgets < freeTaskWidgetLimit
    }

    /// How many weeks of heatmap to show: about 90 days free, a full year with Plus.
    static func historyWeeks(userHasPlus: Bool) -> Int {
        isAvailable(.fullHistory, userHasPlus: userHasPlus) ? 53 : (freeHistoryDays + 6) / 7
    }

    /// Logs older than this are hidden on the free plan.
    static func historyCutoff(userHasPlus: Bool, now: Date = Date()) -> Date? {
        isAvailable(.fullHistory, userHasPlus: userHasPlus) ? nil : now.addingTimeInterval(-Double(freeHistoryDays) * 86_400)
    }

    static func isAvailable(_ feature: PlusFeature, userHasPlus: Bool) -> Bool {
        userHasPlus || !needsPlus(feature)
    }
}
