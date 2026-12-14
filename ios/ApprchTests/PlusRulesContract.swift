import Foundation

/// What's free vs Apprch Plus. Today only more members and more groups need Plus.
/// Run: swiftc -parse-as-library -o /tmp/plus-rules-contract ios/Apprch/Models/TaskViews.swift ios/Apprch/Plus/PlusRules.swift ios/ApprchTests/PlusRulesContract.swift && /tmp/plus-rules-contract
@main
enum PlusRulesContract {
    static func main() {
        var failures: [String] = []
        func check(_ condition: Bool, _ message: String) {
            if !condition { failures.append(message) }
        }

        check(PlusRules.plusFeatures == [.moreMembers, .moreGroups], "Only more members and more groups need Plus")

        // Members
        check(PlusRules.canAddMember(currentMembers: 1, groupHasPlus: false, userHasPlus: false), "A 2nd member is free")
        check(!PlusRules.canAddMember(currentMembers: 2, groupHasPlus: false, userHasPlus: false), "A 3rd member needs Plus")
        check(PlusRules.canAddMember(currentMembers: 2, groupHasPlus: true, userHasPlus: false), "A Plus group takes a 3rd member")
        check(PlusRules.canAddMember(currentMembers: 5, groupHasPlus: false, userHasPlus: true), "A Plus user can add more members")

        // Groups
        check(PlusRules.canAddGroup(currentGroups: 0, userHasPlus: false), "The first group is free")
        check(!PlusRules.canAddGroup(currentGroups: 1, userHasPlus: false), "A 2nd group needs Plus")
        check(PlusRules.canAddGroup(currentGroups: 3, userHasPlus: true), "Plus allows more groups")

        // Everything else is free
        for kind in TaskViewKind.allCases {
            check(PlusRules.isViewFree(kind, templateDefault: .fillGoal), "\(kind) view is free")
        }
        check(PlusRules.canAddTaskWidget(currentTaskWidgets: 5, userHasPlus: false), "Widgets are free")
        check(PlusRules.historyWeeks(userHasPlus: false) == 53, "Full history is free")
        check(PlusRules.historyCutoff(userHasPlus: false) == nil, "No history cutoff")
        for feature in [PlusFeature.moreViews, .fullHistory, .csvExport, .moreWidgets, .personSplit] {
            check(PlusRules.isAvailable(feature, userHasPlus: false), "\(feature) is free")
        }
        check(!PlusRules.isAvailable(.moreGroups, userHasPlus: false), "More groups needs Plus")
        check(PlusRules.isAvailable(.moreGroups, userHasPlus: true), "Plus unlocks more groups")

        if failures.isEmpty {
            print("Plus rules contract passed")
        } else {
            for failure in failures { print("FAIL: \(failure)") }
            exit(1)
        }
    }
}
