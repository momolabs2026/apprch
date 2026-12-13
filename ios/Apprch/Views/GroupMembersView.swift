import SwiftUI
import FirebaseAuth
import FirebaseFirestore

extension GroupStore {
    /// Takes someone else out of a group. The rules only let a member change `memberUids`
    /// while staying in it, so this can't be used to leave.
    static func removeMember(_ uid: String, fromGroupId groupId: String) async throws {
        guard let me = Auth.auth().currentUser?.uid else { throw GroupStoreError.signedOut }
        guard uid != me else { throw GroupStoreError.unavailable }
        try await Firestore.firestore().collection("groups").document(groupId)
            .updateData(["memberUids": FieldValue.arrayRemove([uid])])
    }
}

/// Who is in the group, with Invite and swipe-to-remove.
struct GroupMembersView: View {
    let groupId: String

    @Environment(\.dismiss) private var dismiss
    @State private var members: [SpaceMember] = []
    @State private var loaded = false
    @State private var listener: ListenerRegistration?
    @State private var showingInvite = false
    @State private var removing: SpaceMember?
    @State private var errorMessage: String?

    private var myUid: String? { Auth.auth().currentUser?.uid }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(members) { member in
                        HStack(spacing: 12) {
                            MemberAvatar(member: member, size: 36)
                            Text(member.name)
                                .font(ApprchFont.body())
                                .foregroundStyle(ApprchTheme.ink)
                            if member.id == myUid {
                                Text("You")
                                    .font(ApprchFont.caption(.semibold))
                                    .foregroundStyle(ApprchTheme.inkSecondary)
                            }
                            Spacer()
                        }
                        .swipeActions {
                            if member.id != myUid {
                                Button("Remove", role: .destructive) { removing = member }
                            }
                        }
                    }
                    if !loaded {
                        ProgressView()
                    }
                } header: {
                    Text(members.count == 1 ? "1 member" : "\(members.count) members")
                } footer: {
                    if members.count > 1 {
                        Text("Swipe left on someone to remove them from the group.")
                    }
                }

                Section {
                    Button {
                        showingInvite = true
                    } label: {
                        Label("Invite people", systemImage: "person.badge.plus")
                    }
                }
            }
            .navigationTitle("Members")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showingInvite) {
                InviteGroupView(groupId: groupId)
            }
            .confirmationDialog(
                "Remove \(removing?.name ?? "this person")?",
                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                titleVisibility: .visible,
                presenting: removing
            ) { member in
                Button("Remove from group", role: .destructive) {
                    Task { await remove(member) }
                }
                Button("Cancel", role: .cancel) { removing = nil }
            } message: { _ in
                Text("They’ll stop seeing this group’s tasks. You can invite them again later.")
            }
            .alert("Couldn’t remove", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .task(id: groupId) {
            listener?.remove()
            listener = Firestore.firestore().collection("groups").document(groupId)
                .addSnapshotListener { _, _ in
                    Task {
                        members = (try? await GroupStore.members(in: groupId)) ?? members
                        loaded = true
                    }
                }
        }
        .onDisappear {
            listener?.remove()
            listener = nil
        }
    }

    private func remove(_ member: SpaceMember) async {
        removing = nil
        do {
            try await GroupStore.removeMember(member.id, fromGroupId: groupId)
        } catch {
            errorMessage = EventStore.userFacingMessage(for: error)
        }
    }
}
