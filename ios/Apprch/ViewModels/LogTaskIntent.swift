import AppIntents
import UserNotifications
import FirebaseAuth
import FirebaseCore
import FirebaseFirestore

/// A task as Shortcuts sees it. Every task shows up as its own ready-made
/// “Log …” shortcut under Apprch, so there is nothing to type or configure.
struct ApprchTaskEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Task")
    static let defaultQuery = ApprchTaskQuery()

    let id: String
    let name: String
    let icon: String
    let groupId: String
    let spaceName: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(icon) \(name)", subtitle: "\(spaceName)")
    }
}

struct ApprchTaskQuery: EntityQuery {
    /// Resolving has to succeed before Shortcuts will run the action. A network
    /// lookup here used to fail on a cold scan, so the tap never logged.
    func entities(for identifiers: [String]) async throws -> [ApprchTaskEntity] {
        let known = TaskShortcutCatalog.entities(for: identifiers)
        let knownIds = Set(known.map(\.id))
        let shells = identifiers.filter { !knownIds.contains($0) }.map {
            ApprchTaskEntity(id: $0, name: "Task", icon: "📌", groupId: "", spaceName: "")
        }
        return known + shells
    }

    func suggestedEntities() async throws -> [ApprchTaskEntity] {
        let cached = TaskShortcutCatalog.all()
        if !cached.isEmpty { return cached }
        return (try? await Self.fetchRemote()) ?? []
    }

    /// Used only before the app has opened and saved a task list on this iPhone.
    private static func fetchRemote() async throws -> [ApprchTaskEntity] {
        try await TaskIntentSupport.ready()
        let spaces = try await GroupStore.spaces()
        var results: [ApprchTaskEntity] = []
        for space in spaces {
            let snapshot = try await Firestore.firestore().collection("tasks")
                .whereField("groupId", isEqualTo: space.id)
                .getDocuments()
            for doc in snapshot.documents {
                let data = doc.data()
                results.append(ApprchTaskEntity(
                    id: doc.documentID,
                    name: data["name"] as? String ?? "Task",
                    icon: data["icon"] as? String ?? "📌",
                    groupId: space.id,
                    spaceName: space.title
                ))
            }
        }
        return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

/// Tasks Shortcuts can offer, saved on this iPhone as the lists load.
/// A scan can wake the app before Firestore is ready, so the action reads this first.
enum TaskShortcutCatalog {
    private static let key = "apprch.shortcutTasks"

    struct Item: Codable, Equatable {
        var id: String
        var name: String
        var icon: String
        var groupId: String
        var spaceName: String
    }

    static func replace(groupId: String, spaceName: String, tasks: [Trigger]) {
        var items = load().filter { $0.groupId != groupId }
        for task in tasks {
            guard let id = task.id, !id.isEmpty else { continue }
            items.append(Item(id: id, name: task.name, icon: task.icon, groupId: groupId, spaceName: spaceName))
        }
        items.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        save(items)
    }

    static func all() -> [ApprchTaskEntity] {
        load().map(\.entity)
    }

    static func entities(for identifiers: [String]) -> [ApprchTaskEntity] {
        let items = load()
        return identifiers.compactMap { id in items.first { $0.id == id }?.entity }
    }

    private static func load() -> [Item] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let items = try? JSONDecoder().decode([Item].self, from: data) else { return [] }
        return items
    }

    private static func save(_ items: [Item]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(items), forKey: key)
    }
}

private extension TaskShortcutCatalog.Item {
    var entity: ApprchTaskEntity {
        ApprchTaskEntity(id: id, name: name, icon: icon, groupId: groupId, spaceName: spaceName)
    }
}

/// Logs a task without opening the app. Paired with a Shortcuts NFC automation,
/// tapping a sticker logs straight away.
struct LogTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Log task"
    static let description = IntentDescription("Marks an Apprch task as done, without opening the app.")
    static let openAppWhenRun = false

    @Parameter(title: "Task")
    var task: ApprchTaskEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$task)")
    }

    init() {}

    init(task: ApprchTaskEntity) {
        self.task = task
    }

    func perform() async throws -> some IntentResult {
        try await TaskIntentSupport.ready()
        let resolved = try await TaskIntentSupport.details(for: task)
        // Same path as a tap in the app: duplicate protection, counted goals, widgets.
        let result: LogResult
        do {
            result = try await EventStore.log(triggerId: task.id, groupId: resolved.groupId)
        } catch {
            await LogBanner.show(title: "Couldn’t log \(resolved.title)", body: EventStore.userFacingMessage(for: error))
            throw TaskIntentError.message(EventStore.userFacingMessage(for: error))
        }
        // A light confirmation now (a quiet banner that clears itself, plus a tap from the
        // shortcut's own haptic); the full celebration waits for the next time Apprch opens.
        await LogBanner.show(
            title: resolved.title,
            body: result == .alreadyLogged ? "Already logged just now" : "Logged",
            quiet: true
        )
        if result == .logged {
            await InstantLogStore.recordRun(taskId: task.id)
            PendingCelebration.add(taskId: task.id, groupId: resolved.groupId, title: resolved.title)
        }
        return .result()
    }
}

enum LogBanner {
    /// `quiet`: no sound, and it doesn't light up the screen. Used for Instant mode logs.
    static func show(title: String, body: String, quiet: Bool = false) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.threadIdentifier = "apprch.instantLog"
        content.interruptionLevel = quiet ? .passive : .active
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }
}

/// One prefilled shortcut per task (“Log 🧹 Tidy up”), listed under Apprch in Shortcuts.
struct ApprchShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LogTaskIntent(),
            phrases: [
                "Log \(\.$task) in \(.applicationName)",
                "Log \(\.$task) with \(.applicationName)",
                "Mark \(\.$task) done in \(.applicationName)",
                "I did \(\.$task) in \(.applicationName)",
                "Log a task in \(.applicationName)",
            ],
            shortTitle: "Log a task",
            systemImageName: "checkmark.circle"
        )
    }
}

enum TaskIntentError: Error, CustomLocalizedStringResourceConvertible {
    case message(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .message(let text): return "\(text)"
        }
    }
}

enum TaskIntentSupport {
    /// Shortcuts can start the app in the background before Firebase is set up or the
    /// saved sign-in has loaded.
    @MainActor
    static func ready() async throws {
        if FirebaseApp.app() == nil { FirebaseApp.configure() }
        if Auth.auth().currentUser != nil { return }
        let signedIn = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            let wait = AuthWait()
            wait.handle = Auth.auth().addStateDidChangeListener { _, user in
                if user != nil { wait.finish(true, cont) }
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(8))
                wait.finish(Auth.auth().currentUser != nil, cont)
            }
        }
        guard signedIn else {
            throw TaskIntentError.message("Open Apprch and sign in first.")
        }
    }

    /// The name and space saved with the shortcut, or the task document when that
    /// shortcut was created before this iPhone had a local copy.
    static func details(for task: ApprchTaskEntity) async throws -> (groupId: String, title: String) {
        if !task.groupId.isEmpty {
            return (task.groupId, "\(task.icon) \(task.name)")
        }
        let snapshot = try await Firestore.firestore().collection("tasks").document(task.id).getDocument()
        guard let data = snapshot.data(),
              let groupId = data["groupId"] as? String, !groupId.isEmpty else {
            throw TaskIntentError.message("This task isn’t available.")
        }
        let name = data["name"] as? String ?? "Task"
        let icon = data["icon"] as? String ?? "📌"
        return (groupId, "\(icon) \(name)")
    }
}

/// One-shot gate so the auth wait and its timeout can't both resume.
private final class AuthWait: @unchecked Sendable {
    var handle: AuthStateDidChangeListenerHandle?
    private let lock = NSLock()
    private var done = false

    func finish(_ value: Bool, _ cont: CheckedContinuation<Bool, Never>) {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return }
        done = true
        if let handle {
            Auth.auth().removeStateDidChangeListener(handle)
        }
        cont.resume(returning: value)
    }
}

/// Logs made without opening the app (Instant mode, widgets, Siri). They get a quiet banner at the
/// time, then the full celebration the next time Apprch opens.
enum PendingCelebration {
    private static let key = "apprch.pendingCelebrations"

    struct Item: Codable, Equatable {
        var taskId: String
        var groupId: String
        var title: String
        var at: Date
    }

    static func add(taskId: String, groupId: String, title: String) {
        var items = load()
        items.removeAll { $0.taskId == taskId }
        items.append(Item(taskId: taskId, groupId: groupId, title: title, at: Date()))
        save(items)
    }

    /// Today's pending celebrations, newest last. Clears the list.
    static func takeAll() -> [Item] {
        let items = load().filter { Calendar.current.isDateInToday($0.at) }
        save([])
        return items
    }

    private static func load() -> [Item] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let items = try? JSONDecoder().decode([Item].self, from: data) else { return [] }
        return items
    }

    private static func save(_ items: [Item]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(items), forKey: key)
    }
}
