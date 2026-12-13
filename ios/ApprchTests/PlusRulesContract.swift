import Foundation

/// What's free vs Apprch Plus.
/// Run: swiftc -parse-as-library -o /tmp/plus-rules-contract ios/Apprch/Models/TaskViews.swift ios/Apprch/Plus/PlusRules.swift ios/ApprchTests/PlusRulesContract.swift && /tmp/plus-rules-contract
@main
enum PlusRulesContract {
    static func main() {
        var failures: [String] = []
        func check(_ condition: Bool, _ message: String) {
            if !condition { failures.append(message) }
        }

        // Members
        check(PlusRules.canAddMember(currentMembers: 1, groupHasPlus: false, userHasPlus: false), "A 2nd member is free")
        check(!PlusRules.canAddMember(currentMembers: 2, groupHasPlus: false, userHasPlus: false), "A 3rd member needs Plus")
        check(PlusRules.canAddMember(currentMembers: 2, groupHasPlus: true, userHasPlus: false), "A Plus group takes a 3rd member")
        check(PlusRules.canAddMember(currentMembers: 5, groupHasPlus: false, userHasPlus: true), "A Plus user can add more members")

        // Groups
        check(PlusRules.canAddGroup(currentGroups: 0, userHasPlus: false), "The first group is free")
        check(!PlusRules.canAddGroup(currentGroups: 1, userHasPlus: false), "A 2nd group needs Plus")
        check(PlusRules.canAddGroup(currentGroups: 3, userHasPlus: true), "Plus allows more groups")

        // Views
        check(PlusRules.isViewFree(.heatmap, templateDefault: .fillGoal), "The heatmap is always free")
        check(PlusRules.isViewFree(.fillGoal, templateDefault: .fillGoal), "A task's own default view is free")
        check(!PlusRules.isViewFree(.whoDidIt, templateDefault: .fillGoal), "Other views need Plus")
        check(PlusRules.isViewFree(.heatmap, templateDefault: .heatmap), "Custom tasks keep the heatmap free")

        // Widgets
        check(PlusRules.canAddTaskWidget(currentTaskWidgets: 0, userHasPlus: false), "One task widget is free")
        check(!PlusRules.canAddTaskWidget(currentTaskWidgets: 1, userHasPlus: false), "A 2nd task widget needs Plus")
        check(PlusRules.canAddTaskWidget(currentTaskWidgets: 4, userHasPlus: true), "Plus allows more widgets")

        // History
        check(PlusRules.historyWeeks(userHasPlus: false) == 13, "Free history is about 90 days (13 weeks)")
        check(PlusRules.historyWeeks(userHasPlus: true) == 53, "Plus shows the full year")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        check(PlusRules.historyCutoff(userHasPlus: false, now: now) == now.addingTimeInterval(-90 * 86_400), "Free cutoff is 90 days back")
        check(PlusRules.historyCutoff(userHasPlus: true, now: now) == nil, "Plus has no cutoff")

        // Everything else
        for feature in PlusFeature.allCases {
            check(!PlusRules.isAvailable(feature, userHasPlus: false), "\(feature) should need Plus")
            check(PlusRules.isAvailable(feature, userHasPlus: true), "\(feature) should be on with Plus")
        }

        if failures.isEmpty {
            print("Plus rules contract passed")
        } else {
            for failure in failures { print("FAIL: \(failure)") }
            exit(1)
        }
    }
}
