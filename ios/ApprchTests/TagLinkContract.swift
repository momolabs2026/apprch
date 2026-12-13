import Foundation

/// Guards the lock-screen card. If the tag URL, the app entitlement, and the
/// website association file drift apart, iOS shows "Website NFC Tag" and opens Safari.
@main
enum TagLinkContract {
    static func main() {
        var failures: [String] = []

        func check(_ condition: Bool, _ message: String) {
            if !condition { failures.append(message) }
        }

        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let written = AppLinks.tagURL(triggerId: "task123")
        check(written == "https://apprch.web.app/t/task123", "Tags are written to \(written)")
        check(AppLinks.triggerId(from: URL(string: written)!) == "task123", "A written tag URL does not yield its task id")
        check(AppLinks.triggerId(from: URL(string: "apprch://open?id=task123")!) == "task123", "The in-app handoff URL does not yield its task id")
        check(AppLinks.triggerId(from: URL(string: "https://example.com/t/task123")!) == nil, "A foreign website was accepted as a tag")

        let firstTag = URL(string: "https://apprch.web.app/t/task123")!
        let secondTag = URL(string: "https://apprch.web.app/t/task123")!
        let otherTask = URL(string: "https://apprch.web.app/t/task999")!
        check(TagLinkPolicy.sharesTask(firstTag, secondTag), "Two tags for the same task were treated as different tasks")
        check(!TagLinkPolicy.sharesTask(firstTag, otherTask), "Tags for different tasks were treated as the same task")
        check(TagLinkPolicy.association(from: nil) == .empty, "A cleared tag still looked linked")
        check(TagLinkPolicy.association(from: URL(string: "https://example.com/t/task123")) == .notApprch, "A foreign tag was treated as an Apprch task")
        check(TagLinkPolicy.removal(taskId: "task123", alsoDeleteTask: false) == .tagOnly(taskId: "task123"), "Clearing a tag also deleted its task")
        check(TagLinkPolicy.removal(taskId: "task123", alsoDeleteTask: true) == .tagAndTask("task123"), "Choosing to delete the task left it in place")
        check(TagLinkPolicy.removal(taskId: nil, alsoDeleteTask: true) == .tagOnly(taskId: nil), "A tag with no task tried to delete one")

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        check(TagLogGate.claim("task123", now: now), "The first tap of a tag was ignored")
        check(!TagLogGate.claim("task123", now: now.addingTimeInterval(3)), "A second tap of the same tag within a few seconds logged again")
        check(TagLogGate.claim("task999", now: now), "A different tag was blocked by another task’s tap")
        check(TagLogGate.claim("task123", now: now.addingTimeInterval(TagLogGate.duplicateWindow + 1)), "A later tap of the same tag was blocked")

        let entitlements = try! String(contentsOf: root.appendingPathComponent("ios/Apprch/Apprch.entitlements"), encoding: .utf8)
        check(entitlements.contains("applinks:apprch.web.app"), "The app no longer claims apprch.web.app")
        check(!entitlements.contains("TEAMID"), "The app entitlement still has a TEAMID placeholder")

        let associationURL = root.appendingPathComponent("backend/public/.well-known/apple-app-site-association")
        let association = try! JSONSerialization.jsonObject(with: Data(contentsOf: associationURL)) as! [String: Any]
        let details = (association["applinks"] as! [String: Any])["details"] as! [[String: Any]]
        let appIDs = details.flatMap { $0["appIDs"] as? [String] ?? [] }
        check(appIDs.contains("BWVF6H8HMY.com.momo-labs.Apprch"), "The website no longer names this app: \(appIDs)")
        let paths = details.flatMap { detail -> [String] in
            let components = detail["components"] as? [[String: Any]] ?? []
            return components.compactMap { $0["/"] as? String }
        }
        check(paths.contains("/t/*"), "The website no longer claims /t/* tag links: \(paths)")
        check(!appIDs.contains { $0.contains("TEAMID") }, "The website association still has a TEAMID placeholder")

        if failures.isEmpty {
            print("Tag link contract passed")
        } else {
            for failure in failures { print("FAIL: \(failure)") }
            exit(1)
        }
    }
}
