import Foundation

/// How a physical tag relates to a task. The link lives on the sticker as
/// `https://apprch.web.app/t/{taskId}`. Several stickers can carry the same id.
enum TagAssociation: Equatable {
    case task(String)
    case empty
    case notApprch
}

enum TagRemoval: Equatable {
    /// Wipe the sticker. The task stays, so this sticker or another one can be linked again.
    case tagOnly(taskId: String?)
    /// Wipe the sticker and delete that task. Other stickers that still carry the link lose the task.
    case tagAndTask(String)
}

enum TagLinkPolicy {
    static func association(from url: URL?) -> TagAssociation {
        guard let url else { return .empty }
        guard let id = AppLinks.triggerId(from: url) else { return .notApprch }
        return .task(id)
    }

    static func sharesTask(_ first: URL, _ second: URL) -> Bool {
        guard case .task(let left) = association(from: first),
              case .task(let right) = association(from: second) else { return false }
        return left == right
    }

    static func removal(taskId: String?, alsoDeleteTask: Bool) -> TagRemoval {
        if alsoDeleteTask, let taskId, !taskId.isEmpty {
            return .tagAndTask(taskId)
        }
        return .tagOnly(taskId: taskId)
    }
}

/// One physical tap should log once, even if iOS also hands us the same tag a moment later.
enum TagLogGate {
    /// A second log of the same task this soon is a double tap. Matches firestore.rules and logEvent.
    static let duplicateWindow: TimeInterval = 5
    private static var last: [String: Date] = [:]
    private static let lock = NSLock()

    static func claim(_ taskId: String, now: Date = .now) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let previous = last[taskId], now.timeIntervalSince(previous) < duplicateWindow {
            return false
        }
        last[taskId] = now
        return true
    }

    static func release(_ taskId: String) {
        lock.lock()
        last[taskId] = nil
        lock.unlock()
    }
}
