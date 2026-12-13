import Foundation
import FirebaseAuth
import FirebaseFirestore

struct ClearedTagPrompt: Identifiable {
    let id = UUID()
    let taskId: String?
    let taskName: String

    static func make(from url: URL?) async -> ClearedTagPrompt {
        guard case .task(let id) = TagLinkPolicy.association(from: url) else {
            return ClearedTagPrompt(taskId: nil, taskName: "")
        }
        let name = await TaskStore.name(for: id) ?? "This task"
        return ClearedTagPrompt(taskId: id, taskName: name)
    }
}

enum TaskStore {
    /// Removes the task and its log. Tags are physical, so this does not wipe stickers
    /// that are not against the phone. Those stickers still carry the old link.
    static func delete(taskId: String) async throws {
        guard Auth.auth().currentUser != nil else {
            throw EventStoreError.signedOut
        }

        let db = Firestore.firestore()
        let taskRef = db.collection("tasks").document(taskId)
        let snapshot = try await taskRef.getDocument()
        guard snapshot.exists, let groupId = snapshot.data()?["groupId"] as? String else {
            throw EventStoreError.unavailable
        }

        let events = try await db.collection("events")
            .whereField("groupId", isEqualTo: groupId)
            .whereField("taskId", isEqualTo: taskId)
            .getDocuments()

        var index = 0
        let docs = events.documents
        while index < docs.count {
            let batch = db.batch()
            let end = min(index + 400, docs.count)
            for doc in docs[index..<end] {
                batch.deleteDocument(doc.reference)
            }
            try await batch.commit()
            index = end
        }

        try await taskRef.delete()
        WidgetSnapshotStore.remove(ids: [taskId])
    }

    static func name(for taskId: String) async -> String? {
        let snapshot = try? await Firestore.firestore().collection("tasks").document(taskId).getDocument()
        return (try? snapshot?.data(as: Trigger.self))?.name
    }
}
