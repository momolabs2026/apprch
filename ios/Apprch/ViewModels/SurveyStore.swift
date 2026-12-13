import Foundation
import FirebaseAuth
import FirebaseFirestore

/// Optional "Tell us about you" answers. Stored apart from `users/{uid}`, which other
/// signed-in people can read for member search; `surveys/{uid}` is write-only.
enum SurveyStore {
    struct Answers {
        var useCases: Set<String> = []
        var usingWith: Set<String> = []
        var nfcTags: String?
        var heardFrom: String?
    }

    static func isDone(uid: String?) -> Bool {
        guard let uid else { return true }
        return UserDefaults.standard.bool(forKey: doneKey(uid))
    }

    static func markDone(uid: String?) {
        guard let uid else { return }
        UserDefaults.standard.set(true, forKey: doneKey(uid))
    }

    static func save(_ answers: Answers, skipped: Bool) async throws {
        guard let uid = Auth.auth().currentUser?.uid else { throw GroupStoreError.signedOut }
        var fields: [String: Any] = [
            "useCases": answers.useCases.sorted(),
            "usingWith": answers.usingWith.sorted(),
            "skipped": skipped,
            "platform": "ios",
            "answeredAt": FieldValue.serverTimestamp()
        ]
        if let nfcTags = answers.nfcTags { fields["nfcTags"] = nfcTags }
        if let heardFrom = answers.heardFrom { fields["heardFrom"] = heardFrom }
        try await Firestore.firestore().collection("surveys").document(uid).setData(fields, merge: true)
    }

    private static func doneKey(_ uid: String) -> String {
        "apprch.aboutYouDone.\(uid)"
    }
}
