import SwiftUI
import FirebaseFirestore

struct MemberChipsView: View {
    let groupId: String

    @State private var members: [SpaceMember] = []
    @State private var listener: ListenerRegistration?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(members.enumerated()), id: \.element.id) { index, member in
                    HStack(spacing: 8) {
                        MemberAvatar(member: member, size: 24, tint: MemberAvatar.tint(at: index))
                        Text(member.name)
                            .font(ApprchFont.footnote(.semibold))
                            .foregroundStyle(ApprchTheme.ink)
                    }
                    .padding(.leading, 6)
                    .padding(.trailing, 12)
                    .padding(.vertical, 4)
                    .background(ApprchTheme.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(ApprchTheme.hairline))
                }
            }
            .padding(.horizontal, 24)
        }
        .task(id: groupId) {
            listener?.remove()
            listener = Firestore.firestore().collection("groups").document(groupId)
                .addSnapshotListener { _, _ in
                    Task {
                        members = (try? await GroupStore.members(in: groupId)) ?? []
                    }
                }
        }
        .onDisappear {
            listener?.remove()
            listener = nil
        }
    }
}

struct MemberAvatar: View {
    let member: SpaceMember
    var size: CGFloat = 28
    /// Fill behind the initial when there's no photo.
    var tint: Color?

    private static let tints = [
        ApprchColor.Tertiary.c200,
        ApprchColor.Secondary.c500,
        ApprchColor.Primary.c200,
        ApprchColor.Secondary.c200,
    ]

    static func tint(at index: Int) -> Color {
        tints[index % tints.count]
    }

    var body: some View {
        ZStack {
            if let photo = member.photo {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
            } else if let tint {
                Circle().fill(tint)
            } else {
                Circle().fill(Color.secondary.opacity(0.25))
                Text(member.initial)
                    .font(.system(size: size * 0.42, weight: .semibold))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}
