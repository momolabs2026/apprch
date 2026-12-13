import Foundation
import FirebaseFirestore

/// A task that an empty sticker was linked to before the task itself was saved.
/// The sticker is written during the first scan, so the form opens with its ID already chosen.
struct TagDraft: Identifiable {
    let space: Space
    let taskId: String
    var id: String { taskId }

    /// A fresh task ID, made on the phone before anything is saved.
    static func newTaskId() -> String {
        Firestore.firestore().collection("tasks").document().documentID
    }
}

/// Task IDs that were written onto stickers but not saved yet, kept on this phone,
/// with the sticker each one is on. If the create form is cancelled, scanning that
/// sticker again reopens it instead of reporting a missing task.
enum TagDrafts {
    private static let key = "unsavedTagDrafts"

    static func remember(_ taskId: String, tagId: String?) {
        var drafts = all
        drafts[taskId] = tagId ?? ""
        UserDefaults.standard.set(drafts, forKey: key)
    }

    static func forget(_ taskId: String) {
        var drafts = all
        drafts.removeValue(forKey: taskId)
        UserDefaults.standard.set(drafts, forKey: key)
    }

    static func contains(_ taskId: String) -> Bool {
        all[taskId] != nil
    }

    /// The sticker this draft was written to, if iOS revealed its ID.
    static func tagId(for taskId: String) -> String? {
        guard let id = all[taskId], !id.isEmpty else { return nil }
        return id
    }

    private static var all: [String: String] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    }
}
