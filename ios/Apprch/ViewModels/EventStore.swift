import Foundation
import FirebaseAuth
import FirebaseFirestore

/// What a log attempt did.
enum LogResult: Equatable {
    case logged
    /// Someone (you or a group member) logged it seconds ago, so this one was folded into theirs.
    case alreadyLogged
}

enum EventStore {
    /// `countUp`: an in-app +1 on a counted goal, where quick repeat taps are on purpose.
    @discardableResult
    static func log(triggerId: String, groupId: String, countUp: Bool = false) async throws -> LogResult {
        guard let uid = Auth.auth().currentUser?.uid else {
            throw EventStoreError.signedOut
        }
        guard countUp || TagLogGate.claim(triggerId) else { return .alreadyLogged }

        let db = Firestore.firestore()
        let taskRef = db.collection("tasks").document(triggerId)
        let snapshot: DocumentSnapshot
        do {
            snapshot = try await taskRef.getDocument()
        } catch {
            TagLogGate.release(triggerId)
            throw error
        }
        guard snapshot.exists, snapshot.data()?["groupId"] as? String == groupId else {
            TagLogGate.release(triggerId)
            throw EventStoreError.unavailable
        }

        let eventRef = db.collection("events").document()
        let batch = db.batch()
        batch.setData(
            [
                "groupId": groupId,
                "taskId": triggerId,
                "loggedByUid": uid,
                "timestamp": FieldValue.serverTimestamp()
            ],
            forDocument: eventRef
        )
        var taskUpdate: [String: Any] = [
            "lastLoggedAt": FieldValue.serverTimestamp(),
            "lastLoggedByUid": uid,
            "eventCount": FieldValue.increment(Int64(1))
        ]
        if snapshot.data()?["dailyTarget"] != nil {
            let today = Trigger.dayKey()
            let sameDay = snapshot.data()?["countDay"] as? String == today
            taskUpdate["countDay"] = today
            taskUpdate["countToday"] = sameDay ? FieldValue.increment(Int64(1)) : 1
        }
        batch.updateData(taskUpdate, forDocument: taskRef)
        do {
            try await batch.commit()
        } catch {
            // The rules turn away a second log within 5 seconds (say, two people tapping at once).
            // That's not a failure: the task is logged, by whoever was first.
            if await loggedMomentsAgo(taskRef) { return .alreadyLogged }
            TagLogGate.release(triggerId)
            throw error
        }
        await WidgetSnapshotSync.refreshTrigger(id: triggerId, groupId: groupId)
        return .logged
    }

    private static func loggedMomentsAgo(_ taskRef: DocumentReference) async -> Bool {
        guard let snapshot = try? await taskRef.getDocument(source: .server),
              let last = (snapshot.data()?["lastLoggedAt"] as? Timestamp)?.dateValue() else { return false }
        return Date().timeIntervalSince(last) < TagLogGate.duplicateWindow + 5
    }

    /// Nil when it undid today's log. Counted goals always count up one.
    @discardableResult
    static func toggleToday(triggerId: String, groupId: String, currentlyComplete: Bool, counted: Bool = false) async throws -> LogResult? {
        if counted {
            return try await log(triggerId: triggerId, groupId: groupId, countUp: true)
        }
        if currentlyComplete {
            try await undoToday(triggerId: triggerId, groupId: groupId)
            return nil
        }
        return try await log(triggerId: triggerId, groupId: groupId)
    }

    /// Counted goals: takes back the latest log from today, one at a time.
    static func undoOne(triggerId: String, groupId: String) async throws {
        guard Auth.auth().currentUser?.uid != nil else {
            throw EventStoreError.signedOut
        }
        let db = Firestore.firestore()
        let taskRef = db.collection("tasks").document(triggerId)
        let snapshot = try await taskRef.getDocument()
        guard snapshot.exists, snapshot.data()?["groupId"] as? String == groupId else {
            throw EventStoreError.unavailable
        }
        let eventsSnap = try await db.collection("events")
            .whereField("groupId", isEqualTo: groupId)
            .whereField("taskId", isEqualTo: triggerId)
            .getDocuments()
        func date(_ doc: QueryDocumentSnapshot) -> Date {
            (doc.data()["timestamp"] as? Timestamp)?.dateValue() ?? Date()
        }
        let sorted = eventsSnap.documents.sorted { date($0) > date($1) }
        guard let latest = sorted.first, Calendar.current.isDateInToday(date(latest)) else { return }

        let batch = db.batch()
        batch.deleteDocument(latest.reference)
        var taskUpdate: [String: Any] = ["eventCount": FieldValue.increment(Int64(-1))]
        if snapshot.data()?["countDay"] as? String == Trigger.dayKey() {
            let current = snapshot.data()?["countToday"] as? Int ?? 1
            taskUpdate["countToday"] = max(0, current - 1)
        }
        if sorted.count > 1 {
            let previous = sorted[1].data()
            taskUpdate["lastLoggedAt"] = previous["timestamp"] ?? FieldValue.delete()
            taskUpdate["lastLoggedByUid"] = previous["loggedByUid"] ?? FieldValue.delete()
        } else {
            taskUpdate["lastLoggedAt"] = FieldValue.delete()
            taskUpdate["lastLoggedByUid"] = FieldValue.delete()
        }
        batch.updateData(taskUpdate, forDocument: taskRef)
        try await batch.commit()
        TagLogGate.release(triggerId)
        await WidgetSnapshotSync.refreshTrigger(id: triggerId, groupId: groupId)
    }

    static func undoToday(triggerId: String, groupId: String) async throws {
        guard Auth.auth().currentUser?.uid != nil else {
            throw EventStoreError.signedOut
        }

        let db = Firestore.firestore()
        let taskRef = db.collection("tasks").document(triggerId)
        let snapshot = try await taskRef.getDocument()
        guard snapshot.exists, snapshot.data()?["groupId"] as? String == groupId else {
            throw EventStoreError.unavailable
        }

        let eventsSnap = try await db.collection("events")
            .whereField("groupId", isEqualTo: groupId)
            .whereField("taskId", isEqualTo: triggerId)
            .getDocuments()

        let startOfDay = Calendar.current.startOfDay(for: Date())
        var today: [QueryDocumentSnapshot] = []
        var earlier: [QueryDocumentSnapshot] = []
        for doc in eventsSnap.documents {
            guard let timestamp = doc.data()["timestamp"] as? Timestamp else {
                today.append(doc)
                continue
            }
            if timestamp.dateValue() >= startOfDay {
                today.append(doc)
            } else {
                earlier.append(doc)
            }
        }

        let latestEarlier = earlier.max { lhs, rhs in
            let l = (lhs.data()["timestamp"] as? Timestamp)?.dateValue() ?? .distantPast
            let r = (rhs.data()["timestamp"] as? Timestamp)?.dateValue() ?? .distantPast
            return l < r
        }

        let batch = db.batch()
        for doc in today {
            batch.deleteDocument(doc.reference)
        }

        let currentCount = (snapshot.data()?["eventCount"] as? Int)
            ?? (snapshot.data()?["eventCount"] as? Int64).map(Int.init)
            ?? eventsSnap.documents.count
        var taskUpdate: [String: Any] = [
            "eventCount": max(0, currentCount - today.count)
        ]
        if snapshot.data()?["dailyTarget"] != nil {
            taskUpdate["countToday"] = 0
        }
        if let latestEarlier {
            let earlier = latestEarlier.data()
            if let timestamp = earlier["timestamp"] {
                taskUpdate["lastLoggedAt"] = timestamp
            }
            if let loggedBy = earlier["loggedByUid"] ?? earlier["triggeredByUid"] {
                taskUpdate["lastLoggedByUid"] = loggedBy
            }
        } else {
            taskUpdate["lastLoggedAt"] = FieldValue.delete()
            taskUpdate["lastLoggedByUid"] = FieldValue.delete()
        }
        batch.updateData(taskUpdate, forDocument: taskRef)
        try await batch.commit()
        // Undone on purpose, so logging it again right away is allowed.
        TagLogGate.release(triggerId)
        await WidgetSnapshotSync.refreshTrigger(id: triggerId, groupId: groupId)
    }

    static func userFacingMessage(for error: Error) -> String {
        if let storeError = error as? EventStoreError {
            return storeError.localizedDescription
        }
        let text = error.localizedDescription
        if text.localizedCaseInsensitiveContains("permission")
            || text.localizedCaseInsensitiveContains("unauthenticated") {
            return "Couldn’t log this. Check that you’re signed in and try again."
        }
        return text
    }
}

enum EventStoreError: LocalizedError {
    case signedOut
    case unavailable

    var errorDescription: String? {
        switch self {
        case .signedOut: return "Please sign in again."
        case .unavailable: return "This task isn’t available."
        }
    }
}
