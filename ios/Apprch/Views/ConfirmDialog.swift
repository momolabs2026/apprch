import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import FirebaseAuth
import FirebaseFirestore

/// A question that needs a yes before something can't be undone, like deleting a task.
struct ConfirmRequest: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    var confirmTitle = "Delete"
    var isDestructive = true
    let action: () -> Void

    /// "Delete this task?" for a swipe on a row or the Delete task button in a task.
    static func deleteTask(_ trigger: Trigger, spaces: [Space], perform: @escaping () -> Void) -> ConfirmRequest {
        let space = spaces.first { $0.id == trigger.groupId }
        let what = "\(trigger.icon) \(trigger.name)"
        let message: String
        if let space, !space.solo {
            message = "This removes \(what) and its history for everyone in \(space.name)."
        } else {
            message = "This removes \(what) and its history."
        }
        return ConfirmRequest(title: "Delete this task?", message: message, action: perform)
    }
}

extension View {
    /// Shows `request` as a centered dialog over the whole screen, dimmed behind.
    /// Tapping the dimmed area cancels.
    func confirmDialog(_ request: Binding<ConfirmRequest?>) -> some View {
        modifier(ConfirmDialogPresenter(request: request))
    }
}

private struct ConfirmDialogPresenter: ViewModifier {
    @Binding var request: ConfirmRequest?
    /// Mirrors `request` without the cover's slide-up: the dialog fades and scales in by itself.
    @State private var presented: ConfirmRequest?

    func body(content: Content) -> some View {
        content
            // A cover reaches over the tab bar and navigation bar.
            .fullScreenCover(item: $presented) { request in
                ConfirmDialogView(request: request) {
                    self.request = nil
                }
                .presentationBackground(.clear)
            }
            .onChange(of: request?.id) { _, _ in
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { presented = request }
            }
    }
}

private struct ConfirmDialogView: View {
    let request: ConfirmRequest
    let close: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @AccessibilityFocusState private var titleFocused: Bool

    var body: some View {
        ZStack {
            Color.black.opacity(shown ? 0.4 : 0)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { finish(confirmed: false) }
                .accessibilityHidden(true)

            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    Text(request.title)
                        .font(ApprchFont.headline(.bold))
                        .foregroundStyle(ApprchTheme.ink)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($titleFocused)
                    Text(request.message)
                        .font(ApprchFont.subhead())
                        .foregroundStyle(ApprchTheme.inkSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 20)
                .padding(.top, 24)
                .padding(.bottom, 20)

                VStack(spacing: 10) {
                    Button {
                        finish(confirmed: true)
                    } label: {
                        Text(request.confirmTitle)
                            .font(ApprchFont.body(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(request.isDestructive ? Color.red : ApprchTheme.accent,
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    Button {
                        finish(confirmed: false)
                    } label: {
                        Text("Cancel")
                            .font(ApprchFont.body(.semibold))
                            .foregroundStyle(ApprchTheme.ink)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(ApprchTheme.ink.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .keyboardShortcut(.cancelAction)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .frame(maxWidth: 340)
            .background(ApprchTheme.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 24, y: 10)
            .padding(.horizontal, 28)
            .scaleEffect(shown || reduceMotion ? 1 : 0.92)
            .opacity(shown ? 1 : 0)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape) { finish(confirmed: false) }
        }
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.28, bounce: 0.18)) {
                shown = true
            }
            titleFocused = true
        }
    }

    private func finish(confirmed: Bool) {
        withAnimation(.easeOut(duration: 0.16)) { shown = false }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(170))
            close()
            if confirmed { request.action() }
        }
    }
}

// MARK: - Who can delete

enum TaskDeletePermission {
    private static var owners: [String: String?] = [:]

    /// The group's owner, or nil for older groups made before owners were saved.
    static func ownerUid(groupId: String) async -> String? {
        if let cached = owners[groupId] { return cached }
        let snapshot = try? await Firestore.firestore().collection("groups").document(groupId).getDocument()
        let owner = snapshot?.data()?["ownerUid"] as? String
        owners[groupId] = owner
        return owner
    }

    /// Solo: always. Groups: the owner or whoever made the task; any member in groups with no owner saved.
    /// The Firestore rules check the same thing.
    static func canDelete(_ trigger: Trigger, solo: Bool, ownerUid: String?) -> Bool {
        if solo { return true }
        guard let me = Auth.auth().currentUser?.uid else { return false }
        guard let ownerUid else { return true }
        return ownerUid == me || trigger.createdByUid == me
    }
}

extension View {
    /// The "Couldn't delete" alert that goes with a delete dialog.
    func deleteErrorAlert(_ message: Binding<String?>) -> some View {
        alert("Couldn’t delete", isPresented: Binding(
            get: { message.wrappedValue != nil },
            set: { if !$0 { message.wrappedValue = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}

extension ConfirmRequest {
    /// Asks, then deletes the task; a failure lands in `error`.
    static func deleteTask(_ trigger: Trigger, spaces: [Space], error: Binding<String?>) -> ConfirmRequest? {
        guard let id = trigger.id else { return nil }
        return deleteTask(trigger, spaces: spaces) {
            Task { @MainActor in
                do {
                    try await TaskStore.delete(taskId: id)
                } catch let failure {
                    error.wrappedValue = EventStore.userFacingMessage(for: failure)
                }
            }
        }
    }
}

// MARK: - Swipe to delete

extension View {
    /// Swipe the row right to left to show a red Delete. A long swipe, or a tap on Delete,
    /// calls `onDelete` (which asks first); it never deletes by itself.
    func swipeToDelete(enabled: Bool = true, onDelete: @escaping () -> Void) -> some View {
        modifier(SwipeToDelete(enabled: enabled, onDelete: onDelete))
    }
}

private struct SwipeToDelete: ViewModifier {
    let enabled: Bool
    let onDelete: () -> Void

    @State private var offset: CGFloat = 0
    @State private var startOffset: CGFloat = 0
    @State private var passedFull = false
    @State private var width: CGFloat = 360

    private let actionWidth: CGFloat = 88

    func body(content: Content) -> some View {
        if enabled {
            content
                .background(ApprchTheme.surface)
                .offset(x: offset)
                .overlay {
                    // While open, a tap on the row closes it instead of opening the task.
                    if offset < 0 {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { close() }
                            // Leaves the red Delete uncovered.
                            .padding(.trailing, -offset)
                    }
                }
                .background(alignment: .trailing) {
                    Button {
                        closeThenDelete()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "trash.fill")
                                .font(.system(size: 18, weight: .semibold))
                            Text("Delete")
                                .font(ApprchFont.caption(.semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(width: actionWidth)
                        .frame(width: max(actionWidth, -offset), alignment: passedFull ? .leading : .trailing)
                        .frame(maxHeight: .infinity)
                        .background(Color.red)
                    }
                    .buttonStyle(.plain)
                    .opacity(offset < 0 ? 1 : 0)
                    .accessibilityHidden(true)
                }
                .clipped()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .gesture(HorizontalPan { dx in
                    let next = min(0, startOffset + dx)
                    // Past the full-swipe point the Delete label rides with the finger, like Mail.
                    let past = -next > width * 0.55
                    if past != passedFull {
                        withAnimation(.snappy(duration: 0.15)) { passedFull = past }
                    }
                    offset = next
                } onEnd: { dx, velocity in
                    let final = min(0, startOffset + dx)
                    if -final > width * 0.55 || (velocity < -1200 && -final > actionWidth) {
                        closeThenDelete()
                    } else if -final > actionWidth / 2 || (velocity < -500 && final < 0) {
                        withAnimation(.snappy) { offset = -actionWidth }
                        startOffset = -actionWidth
                    } else {
                        close()
                    }
                })
                .sensoryFeedback(.impact(weight: .medium), trigger: passedFull) { _, new in new }
                .accessibilityAction(named: "Delete") { onDelete() }
        } else {
            content
        }
    }

    private func close() {
        withAnimation(.snappy) {
            offset = 0
            passedFull = false
        }
        startOffset = 0
    }

    private func closeThenDelete() {
        close()
        onDelete()
    }
}

/// A pan that only starts for sideways drags, so scrolling up and down still works.
private struct HorizontalPan: UIGestureRecognizerRepresentable {
    let onChange: (CGFloat) -> Void
    let onEnd: (CGFloat, CGFloat) -> Void

    final class Recognizer: UIPanGestureRecognizer {
        private var start: CGPoint?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            start = touches.first?.location(in: view)
            super.touchesBegan(touches, with: event)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            if state == .possible, let start, let point = touches.first?.location(in: view) {
                let dx = abs(point.x - start.x), dy = abs(point.y - start.y)
                if dy > 6 && dy > dx {
                    state = .failed
                    return
                }
            }
            super.touchesMoved(touches, with: event)
        }

        override func reset() {
            super.reset()
            start = nil
        }
    }

    func makeUIGestureRecognizer(context: Context) -> Recognizer {
        let recognizer = Recognizer()
        recognizer.maximumNumberOfTouches = 1
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: Recognizer, context: Context) {
        let dx = recognizer.translation(in: recognizer.view).x
        switch recognizer.state {
        case .changed:
            onChange(dx)
        case .ended:
            onEnd(dx, recognizer.velocity(in: recognizer.view).x)
        case .cancelled, .failed:
            onEnd(0, 0)
        default:
            break
        }
    }
}
