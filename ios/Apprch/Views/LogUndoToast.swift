import SwiftUI
import UIKit

/// After a log, "Logged Bell · Undo" sits above the tab bar for 5 seconds.
@MainActor
@Observable
final class LogUndoCenter {
    static let shared = LogUndoCenter()

    struct Item: Identifiable, Equatable {
        let id = UUID()
        let taskName: String
        let triggerId: String
        let groupId: String
        var alreadyLogged = false
        /// Counted goals undo one log, not the whole day.
        var counted = false

        var message: String {
            alreadyLogged ? "\(taskName) was already logged just now" : "Logged \(taskName)"
        }
    }

    static let visibleSeconds: Double = 5

    private(set) var current: Item?
    private(set) var isUndoing = false
    var errorMessage: String?

    func show(taskName: String, triggerId: String, groupId: String, result: LogResult = .logged, counted: Bool = false) {
        let item = Item(taskName: taskName, triggerId: triggerId, groupId: groupId, alreadyLogged: result == .alreadyLogged, counted: counted)
        withAnimation(.snappy) { current = item }
        UIAccessibility.post(notification: .announcement, argument: "\(item.message). Undo available.")
        Task {
            try? await Task.sleep(for: .seconds(Self.visibleSeconds))
            if current == item, !isUndoing { dismiss() }
        }
    }

    func dismiss() {
        withAnimation(.snappy) { current = nil }
    }

    func undo() async {
        guard let item = current, !isUndoing else { return }
        isUndoing = true
        do {
            if item.counted {
                try await EventStore.undoOne(triggerId: item.triggerId, groupId: item.groupId)
            } else {
                try await EventStore.undoToday(triggerId: item.triggerId, groupId: item.groupId)
            }
            UIAccessibility.post(notification: .announcement, argument: "Undid \(item.taskName).")
        } catch {
            errorMessage = EventStore.userFacingMessage(for: error)
        }
        isUndoing = false
        dismiss()
    }
}

struct LogUndoToast: View {
    @State private var center = LogUndoCenter.shared

    var body: some View {
        if let item = center.current {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(ApprchTheme.accent)
                Text(item.message)
                    .font(ApprchFont.subhead(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button {
                    Task { await center.undo() }
                } label: {
                    Text("Undo")
                        .font(ApprchFont.subhead(.bold))
                        .foregroundStyle(.white)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .disabled(center.isUndoing)
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .background(Color.black.opacity(0.85), in: Capsule())
            .padding(.horizontal, 16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(item.id)
        }
    }
}
