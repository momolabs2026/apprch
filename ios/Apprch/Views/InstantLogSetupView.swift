import SwiftUI
import FirebaseFirestore

extension Notification.Name {
    /// The Shortcuts “Log task” action just ran. `object` is the task ID.
    static let apprchInstantLogRan = Notification.Name("apprch.instantLogRan")
}

/// Which stickers log through a Shortcuts automation on this iPhone. iOS doesn't let apps
/// see automations, so this comes from the setup and from the action actually running.
/// Kept on the device, since automations are per device.
enum InstantLogStore {
    private static let instantKey = "apprch.instantLogTags"
    private static let runsKey = "apprch.instantLogRuns"

    static func isInstant(_ tagId: String) -> Bool {
        set(instantKey).contains(tagId)
    }

    static func setInstant(_ tagId: String, _ on: Bool) {
        var tags = set(instantKey)
        if on { tags.insert(tagId) } else { tags.remove(tagId) }
        UserDefaults.standard.set(Array(tags), forKey: instantKey)
    }

    /// When the Shortcuts action last logged this task.
    static func lastRun(taskId: String) -> Date? {
        let runs = UserDefaults.standard.dictionary(forKey: runsKey) as? [String: Double] ?? [:]
        return runs[taskId].map(Date.init(timeIntervalSince1970:))
    }

    @MainActor
    static func recordRun(taskId: String) {
        var runs = UserDefaults.standard.dictionary(forKey: runsKey) as? [String: Double] ?? [:]
        runs[taskId] = Date().timeIntervalSince1970
        UserDefaults.standard.set(runs, forKey: runsKey)
        NotificationCenter.default.post(name: .apprchInstantLogRan, object: taskId)
    }

    private static func set(_ key: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }
}

struct InstantLogTarget: Identifiable {
    let trigger: Trigger
    /// Set when opened from a sticker that already logs on its own.
    var tagId: String?
    var tagName: String?
    var id: String { "\(trigger.id ?? "")|\(tagId ?? "")" }
}

/// “Log without opening Apprch”: blank the sticker, scan it into a new Shortcuts
/// automation, add that task’s Log action, then tap it once to prove it works.
struct InstantLogSetupView: View {
    let target: InstantLogTarget
    var onChange: () -> Void = {}

    private enum Sticker: Equatable {
        case linked(id: String, name: String)
        case blank
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var nfc = NFCTagController()
    @State private var sticker: Sticker?
    @State private var worked = false
    @State private var isInstant: Bool
    @State private var openedAt = Date()
    @State private var confirmingSwitchBack = false

    init(target: InstantLogTarget, onChange: @escaping () -> Void = {}) {
        self.target = target
        self.onChange = onChange
        _isInstant = State(initialValue: target.tagId.map(InstantLogStore.isInstant) ?? false)
    }

    private var trigger: Trigger { target.trigger }
    private var taskId: String { trigger.id ?? "" }
    private var taskLabel: String { "\(trigger.icon) \(trigger.name)" }

    /// What to call the sticker in Shortcuts.
    private var stickerName: String {
        if case .linked(_, let name) = sticker { return name }
        return trigger.name
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if isInstant, let name = target.tagName {
                        instantState(name)
                    } else if worked {
                        successState
                    } else {
                        intro
                        stepOne
                        stepTwo
                        stepThree
                        whyNote
                    }
                }
                .padding(20)
            }
            .background(ApprchTheme.paper.ignoresSafeArea())
            .navigationTitle(isInstant || worked ? "" : "Log without opening")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(worked || isInstant ? "Done" : "Close") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .onReceive(NotificationCenter.default.publisher(for: .apprchInstantLogRan)) { note in
            if (note.object as? String) == taskId { finish() }
        }
        .onChange(of: scenePhase) { _, phase in
            // The test tap usually happens while Apprch is in the background.
            if phase == .active, sticker != nil,
               let last = InstantLogStore.lastRun(taskId: taskId), last > openedAt {
                finish()
            } else if phase == .active, sticker != nil {
                Task { await checkServerForTestLog() }
            }
        }
    }

    // MARK: Setup

    private var intro: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: "bolt.fill")
                .font(.title3)
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(ApprchTheme.accent, in: RoundedRectangle(cornerRadius: 12))
            Text("Tap the sticker, it’s logged")
                .font(ApprchFont.title2(.bold))
                .foregroundStyle(ApprchTheme.ink)
            Text("Right now a tap shows a notification you open to log. With a Shortcuts automation, the tap logs by itself. You’ll just see “\(taskLabel) · Logged” for a moment.")
                .font(ApprchFont.subhead())
                .foregroundStyle(ApprchTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("About a minute. Once per sticker, on this iPhone.")
                .font(ApprchFont.footnote())
                .foregroundStyle(ApprchTheme.inkSecondary)
        }
    }

    private var stepOne: some View {
        StepCard(number: 1, title: "Clear the sticker", isDone: sticker != nil, isActive: true) {
            if let sticker {
                Label(sticker == .blank ? "Using a blank sticker" : "“\(stickerName)” is blank and still listed on this task",
                      systemImage: "checkmark.circle.fill")
                    .font(ApprchFont.subhead(.semibold))
                    .foregroundStyle(.green)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Shortcuts only works with a blank sticker. Clearing takes Apprch’s link off it. The task and its history stay.")
                    .font(ApprchFont.subhead())
                    .foregroundStyle(ApprchTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                let tags = trigger.linkedTags.filter { !InstantLogStore.isInstant($0.id) }
                ForEach(tags, id: \.id) { item in
                    Button {
                        nfc.clear(onlyTag: (id: item.id, name: item.tag.name), keepingTag: true) { _ in
                            withAnimation(.smooth) { sticker = .linked(id: item.id, name: item.tag.name) }
                        }
                    } label: {
                        Label("Clear “\(item.tag.name)”", systemImage: "wave.3.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.apprchPrimary)
                }
                Button(tags.isEmpty ? "My sticker is blank" : "I’m using a new, blank sticker") {
                    withAnimation(.smooth) { sticker = .blank }
                }
                .font(ApprchFont.subhead(.semibold))
                .foregroundStyle(ApprchTheme.accent)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var stepTwo: some View {
        StepCard(number: 2, title: "Make the automation", isDone: false, isActive: sticker != nil) {
            Text("Shortcuts remembers stickers you’ve scanned before and offers those names again. Don’t pick one from the list. Scan this sticker.")
                .font(ApprchFont.subhead())
                .foregroundStyle(ApprchTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            miniStep(1, "Open the **Automation** tab, tap **+**, then **NFC**.")
            miniStep(2, "Tap **Scan** and hold your iPhone on this sticker.")
            miniStep(3, "If an old name appears, tap it and rename it to **\(trigger.name)**. That name is only a label.")
            miniStep(4, "Add an action, search **Apprch**, and tap **Log \(taskLabel)**.")
            miniStep(5, "Turn off **Ask Before Running**, then tap **Done**.")
            Text("The blue task under Log has to be \(taskLabel). Tap it if another task is filled in. A leftover task won’t log this one.")
                .font(ApprchFont.subhead())
                .foregroundStyle(ApprchTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                if let url = URL(string: "shortcuts://automations") { openURL(url) }
            } label: {
                Label("Open Shortcuts", systemImage: "arrow.up.forward.app")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.apprchPrimary)
            .disabled(sticker == nil)
        }
    }

    private func miniStep(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(ApprchFont.caption(.bold))
                .foregroundStyle(ApprchColor.Primary.c600)
                .frame(width: 22, height: 22)
                .background(ApprchColor.Primary.c100, in: Circle())
            Text(text)
                .font(ApprchFont.subhead())
                .foregroundStyle(ApprchTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var stepThree: some View {
        StepCard(number: 3, title: "Tap to test", isDone: false, isActive: sticker != nil) {
            Text("With your iPhone unlocked, tap the sticker. When “\(taskLabel) · Logged” shows up, you’re set. This screen updates by itself.")
                .font(ApprchFont.subhead())
                .foregroundStyle(ApprchTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if sticker != nil {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Waiting for a tap…")
                        .font(ApprchFont.footnote(.semibold))
                        .foregroundStyle(ApprchTheme.inkSecondary)
                }
            }
        }
    }

    private var whyNote: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Why do I have to set this up?")
                .font(ApprchFont.subhead(.semibold))
                .foregroundStyle(ApprchTheme.ink)
            Text("iOS doesn’t let apps create automations, so you always control what runs on your iPhone. Apprch adds a “Log” action for each task. You connect it to this sticker.")
                .font(ApprchFont.footnote())
                .foregroundStyle(ApprchTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The automation may run in another process. Ask Firestore whether a log came in since this opened.
    private func checkServerForTestLog() async {
        guard let snapshot = try? await Firestore.firestore().collection("tasks").document(taskId).getDocument(source: .server),
              let last = (snapshot.data()?["lastLoggedAt"] as? Timestamp)?.dateValue(),
              last > openedAt else { return }
        finish()
    }

    private func finish() {
        guard !worked else { return }
        if case .linked(let id, _) = sticker {
            InstantLogStore.setInstant(id, true)
        }
        onChange()
        withAnimation(.smooth) { worked = true }
    }

    // MARK: Results

    private var successState: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.green)
                .symbolEffect(.bounce, value: worked)
            Text("It works")
                .font(ApprchFont.title2(.bold))
                .foregroundStyle(ApprchTheme.ink)
            Text("Tapping “\(stickerName)” now logs \(taskLabel) on its own, with no notification to open.")
                .font(ApprchFont.subhead())
                .foregroundStyle(ApprchTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
        .sensoryFeedback(.success, trigger: worked)
    }

    private func instantState(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "bolt.fill")
                    .font(.title3)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(ApprchTheme.accent, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text("“\(name)” logs on its own")
                        .font(ApprchFont.headline(.bold))
                        .foregroundStyle(ApprchTheme.ink)
                    Text(lastRunText)
                        .font(ApprchFont.footnote())
                        .foregroundStyle(ApprchTheme.inkSecondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ApprchTheme.surface, in: RoundedRectangle(cornerRadius: 16))

            Text("If a tap stops logging, check the automation in Shortcuts. It needs **Run Immediately** and your iPhone unlocked.")
                .font(ApprchFont.footnote())
                .foregroundStyle(ApprchTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Button("Open Shortcuts") {
                if let url = URL(string: "shortcuts://") { openURL(url) }
            }
            .font(ApprchFont.body(.semibold))

            Button("Switch back to tap and open") { confirmingSwitchBack = true }
                .font(ApprchFont.body(.semibold))
                .confirmationDialog("Switch “\(name)” back?", isPresented: $confirmingSwitchBack, titleVisibility: .visible) {
                    Button("Put Apprch’s link back") { switchBack() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("You’ll hold your iPhone on the sticker. Delete its automation in Shortcuts too, or both will run.")
                }
        }
    }

    private var lastRunText: String {
        guard let last = InstantLogStore.lastRun(taskId: taskId) else { return "Tap it with your iPhone unlocked." }
        return "Last logged this way \(last.formatted(.relative(presentation: .named)))."
    }

    private func switchBack() {
        guard let tagId = target.tagId, let url = URL(string: AppLinks.tagURL(triggerId: taskId)) else { return }
        nfc.write(url: url, replacing: true)
        InstantLogStore.setInstant(tagId, false)
        onChange()
        isInstant = false
        dismiss()
    }
}

/// One numbered step. Later steps stay dimmed until the one before is done.
private struct StepCard<Content: View>: View {
    let number: Int
    let title: String
    let isDone: Bool
    let isActive: Bool
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(isDone ? Color.green : (isActive ? ApprchTheme.accent : ApprchTheme.track))
                    if isDone {
                        Image(systemName: "checkmark").font(.caption.weight(.bold))
                    } else {
                        Text("\(number)").font(ApprchFont.footnote(.bold))
                    }
                }
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                Text(title)
                    .font(ApprchFont.headline(.bold))
                    .foregroundStyle(ApprchTheme.ink)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ApprchTheme.surface, in: RoundedRectangle(cornerRadius: 16))
        .opacity(isActive ? 1 : 0.45)
        .allowsHitTesting(isActive)
        .animation(.smooth, value: isActive)
    }
}

