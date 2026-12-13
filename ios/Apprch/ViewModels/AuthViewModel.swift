import Combine
import Foundation
import FirebaseAuth
import FirebaseFirestore

struct PendingTrigger: Identifiable {
    let id: String
}

/// A task was just logged from a tag; the Today card or group card for that space pops confetti.
struct LogCelebration: Equatable {
    let id = UUID()
    let groupId: String
}

@MainActor
final class AuthViewModel: ObservableObject {

    enum AppState {
        case loading
        case unauthenticated
        case needsGroup
        case ready(active: Space, spaces: [Space])
    }

    @Published var state: AppState = .loading
    @Published var pendingTrigger: PendingTrigger?
    @Published var logCelebration: LogCelebration?
    /// A scanned sticker points at a task that was deleted (or isn't shared with you).
    @Published var orphanTagTaskId: String?
    @Published var linkErrorMessage: String?
    /// A scanned sticker whose task was never saved; Home opens the create form for it.
    @Published var tagDraftId: String?
    @Published var profileName: String = ""
    @Published var profileEmail: String = ""
    @Published var profilePhotoBase64: String?

    private var authListener: AuthStateDidChangeListenerHandle?
    private var userListener: ListenerRegistration?
    private var isMigrating = false

    init() {
        authListener = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            Task { @MainActor in
                if let user {
                    PlusStore.shared.start(uid: user.uid)
                    await self?.observeUserDoc(uid: user.uid)
                } else {
                    PlusStore.shared.signedOut()
                    self?.userListener?.remove()
                    self?.state = .unauthenticated
                    WidgetSnapshotStore.clear()
                }
            }
        }
    }

    deinit {
        if let h = authListener { Auth.auth().removeStateDidChangeListener(h) }
        userListener?.remove()
    }

    func refreshSpaces() async {
        guard case .ready(let active, _) = state else { return }
        let spaces = (try? await GroupStore.spaces()) ?? []
        guard let refreshedActive = spaces.first(where: { $0.id == active.id }) else { return }
        state = .ready(active: refreshedActive, spaces: spaces)
    }

    func signUp(email: String, password: String, displayName: String) async throws {
        let result = try await Auth.auth().createUser(withEmail: email, password: password)
        let changeRequest = result.user.createProfileChangeRequest()
        changeRequest.displayName = displayName
        try await changeRequest.commitChanges()
        try await Firestore.firestore().collection("users").document(result.user.uid).setData(
            GroupStore.directoryFields(displayName: displayName, email: email),
            merge: true
        )
    }

    func signIn(email: String, password: String) async throws {
        try await Auth.auth().signIn(withEmail: email, password: password)
    }

    func sendPasswordReset(email: String) async throws {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AuthResetError.emptyEmail
        }
        do {
            try await Auth.auth().sendPasswordReset(withEmail: trimmed)
        } catch {
            let nsError = error as NSError
            if nsError.domain == AuthErrorDomain,
               nsError.code == AuthErrorCode.userNotFound.rawValue {
                return
            }
            throw error
        }
    }

    func signOut() throws {
        try Auth.auth().signOut()
        profileName = ""
        profileEmail = ""
        profilePhotoBase64 = nil
        WidgetSnapshotStore.clear()
    }

    func updateDisplayName(_ name: String) async throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let user = Auth.auth().currentUser else { throw GroupStoreError.signedOut }
        let changeRequest = user.createProfileChangeRequest()
        changeRequest.displayName = trimmed
        try await changeRequest.commitChanges()
        try await Firestore.firestore().collection("users").document(user.uid).setData(
            GroupStore.directoryFields(displayName: trimmed, email: user.email),
            merge: true
        )
        profileName = trimmed
    }

    func confirmCurrentPassword(_ current: String) async throws {
        guard let user = Auth.auth().currentUser, let email = user.email else {
            throw GroupStoreError.signedOut
        }
        let credential = EmailAuthProvider.credential(withEmail: email, password: current)
        try await user.reauthenticate(with: credential)
    }

    func setNewPassword(_ new: String) async throws {
        guard let user = Auth.auth().currentUser else {
            throw GroupStoreError.signedOut
        }
        try await user.updatePassword(to: new)
    }

    func updatePhotoBase64(_ value: String?) async throws {
        guard let user = Auth.auth().currentUser else { throw GroupStoreError.signedOut }
        try await Firestore.firestore().collection("users").document(user.uid).setData(
            ["photoBase64": value ?? FieldValue.delete()],
            merge: true
        )
        profilePhotoBase64 = value
    }

    func presentTrigger(id: String) {
        linkErrorMessage = nil
        pendingTrigger = PendingTrigger(id: id)
    }

    func handleIncomingURL(_ url: URL) {
        if let triggerId = AppLinks.triggerId(from: url) {
            if TagDrafts.contains(triggerId) {
                // A sticker linked to a task whose form was cancelled: reopen the form.
                tagDraftId = triggerId
                return
            }
            presentTrigger(id: triggerId)
            return
        }
        linkErrorMessage = "This link isn’t a valid Apprch task."
    }

    func clearPendingTrigger() {
        pendingTrigger = nil
    }

    /// Logs the task from a tag tapped outside the app, then jumps to its space,
    /// where the card fills and pops confetti. No full-screen overlay.
    func logPendingTrigger() async {
        guard let pending = pendingTrigger else { return }
        for _ in 0..<20 where Auth.auth().currentUser == nil {
            try? await Task.sleep(for: .milliseconds(250))
        }
        do {
            let snapshot = try await Firestore.firestore().collection("tasks").document(pending.id).getDocument()
            guard snapshot.exists, let trigger = try? snapshot.data(as: Trigger.self) else {
                orphanTagTaskId = pending.id
                pendingTrigger = nil
                return
            }
            try await EventStore.log(triggerId: pending.id, groupId: trigger.groupId)
            await selectSpace(trigger.groupId)
            celebrateLog(groupId: trigger.groupId)
        } catch where Self.isTaskGone(error) {
            orphanTagTaskId = pending.id
        } catch {
            showLinkError(EventStore.userFacingMessage(for: error))
        }
        if pendingTrigger?.id == pending.id { pendingTrigger = nil }
    }

    /// Reading a deleted task is refused by the rules, so “permission denied” means it's gone.
    static func isTaskGone(_ error: Error) -> Bool {
        if case EventStoreError.unavailable = error { return true }
        let nsError = error as NSError
        return nsError.domain == FirestoreErrorDomain
            && nsError.code == FirestoreErrorCode.permissionDenied.rawValue
    }

    func celebrateLog(groupId: String) {
        logCelebration = LogCelebration(groupId: groupId)
    }

    func showLinkError(_ message: String) {
        pendingTrigger = nil
        linkErrorMessage = message
    }

    func selectSpace(_ groupId: String) async {
        // Already there: re-selecting reloads Home, which made the cards collapse and grow back.
        if case .ready(let active, _) = state, active.id == groupId { return }
        do {
            try await GroupStore.setActiveSpace(groupId)
        } catch {
            linkErrorMessage = GroupStore.userFacingMessage(for: error)
        }
    }

    private func observeUserDoc(uid: String) async {
        userListener?.remove()
        userListener = Firestore.firestore()
            .collection("users").document(uid)
            .addSnapshotListener { [weak self] snapshot, _ in
                Task { @MainActor in
                    await self?.applyUserSnapshot(snapshot?.data())
                }
            }
    }

    private func applyUserSnapshot(_ data: [String: Any]?) async {
        profileEmail = Auth.auth().currentUser?.email ?? ""
        profileName = (data?["displayName"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? Auth.auth().currentUser?.displayName
            ?? ""
        profilePhotoBase64 = data?["photoBase64"] as? String

        guard let data else {
            state = .needsGroup
            return
        }
        let groupId = (data["activeGroupId"] as? String) ?? (data["groupId"] as? String)
        guard let groupId else {
            state = .needsGroup
            return
        }

        if data["searchName"] == nil, !profileName.isEmpty, !isMigrating,
           let uid = Auth.auth().currentUser?.uid {
            isMigrating = true
            try? await Firestore.firestore().collection("users").document(uid).setData(
                GroupStore.directoryFields(displayName: profileName, email: Auth.auth().currentUser?.email),
                merge: true
            )
            isMigrating = false
        }

        if data["groupIds"] == nil, !isMigrating {
            isMigrating = true
            try? await GroupStore.migrateLegacyUserIfNeeded()
            isMigrating = false
        }

        let spaces = (try? await GroupStore.spaces()) ?? []
        let solo = data["solo"] as? Bool ?? false
        let active = spaces.first(where: { $0.id == groupId })
            ?? Space(id: groupId, name: solo ? "Solo" : "Group", solo: solo)
        var all = spaces
        if !all.contains(where: { $0.id == active.id }) {
            all.insert(active, at: 0)
        }
        state = .ready(active: active, spaces: all)
    }
}

enum AuthUserFacing {
    static func message(for error: Error) -> String {
        if let reset = error as? AuthResetError {
            return reset.errorDescription ?? "Enter the email on your account."
        }
        let nsError = error as NSError
        if nsError.domain == AuthErrorDomain, let code = AuthErrorCode(rawValue: nsError.code) {
            switch code {
            case .invalidCredential, .wrongPassword, .userNotFound, .invalidEmail:
                return Self.mismatch
            case .networkError:
                return "Check your connection and try again."
            case .tooManyRequests:
                return "Too many tries. Wait a minute and try again."
            case .userDisabled:
                return "This account is disabled."
            case .weakPassword:
                return "Use a password with at least 6 characters."
            case .emailAlreadyInUse:
                return "That email already has an account. Sign in or reset the password."
            case .expiredActionCode, .invalidActionCode:
                return "This reset link expired. Request a new one from Forgot password."
            default:
                break
            }
        }
        let text = nsError.localizedDescription
        if text.localizedCaseInsensitiveContains("malformed")
            || text.localizedCaseInsensitiveContains("invalid-credential")
            || text.localizedCaseInsensitiveContains("INVALID_LOGIN") {
            return Self.mismatch
        }
        return text
    }

    private static let mismatch =
        "That email or password doesn’t match. If you just reset, use the new password from the email."
}

private enum AuthResetError: LocalizedError {
    case emptyEmail

    var errorDescription: String? {
        "Enter the email on your account."
    }
}
