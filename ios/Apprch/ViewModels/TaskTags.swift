import Foundation
import FirebaseFirestore

/// Keeps each task's list of stickers in the task document (`tags.<stickerId>`),
/// so no new collection or rule is needed.
enum TaskTags {
    /// Adds the sticker to the task with the next generic name, unless it is already listed.
    static func record(taskId: String, tagId: String) async {
        let ref = Firestore.firestore().collection("tasks").document(taskId)
        guard let snapshot = try? await ref.getDocument(), snapshot.exists else { return }
        let existing = snapshot.data()?["tags"] as? [String: Any] ?? [:]
        guard existing[tagId] == nil else { return }
        let names = existing.values.compactMap { ($0 as? [String: Any])?["name"] as? String }
        try? await ref.updateData([
            "tags.\(tagId)": entry(name: nextName(after: names))
        ])
    }

    static func isListed(taskId: String, tagId: String) async -> Bool {
        let snapshot = try? await Firestore.firestore().collection("tasks").document(taskId).getDocument()
        let tags = snapshot?.data()?["tags"] as? [String: Any] ?? [:]
        return tags[tagId] != nil
    }

    static func rename(taskId: String, tagId: String, to name: String) async throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try await Firestore.firestore().collection("tasks").document(taskId)
            .updateData(["tags.\(tagId).name": trimmed])
    }

    static func remove(taskId: String, tagId: String) async {
        try? await Firestore.firestore().collection("tasks").document(taskId)
            .updateData(["tags.\(tagId)": FieldValue.delete()])
    }

    /// The `tags` field for a task created from a sticker that was linked during the scan.
    static func initial(tagId: String) -> [String: Any] {
        [tagId: entry(name: "Tag 1")]
    }

    /// A stand-in ID for when iOS does not reveal the sticker's hardware ID.
    static func fallbackId() -> String {
        "tag_" + UUID().uuidString.prefix(8).lowercased()
    }

    private static func entry(name: String) -> [String: Any] {
        ["name": name, "linkedAt": FieldValue.serverTimestamp()]
    }

    private static func nextName(after names: [String]) -> String {
        var number = names.count + 1
        while names.contains("Tag \(number)") { number += 1 }
        return "Tag \(number)"
    }
}
