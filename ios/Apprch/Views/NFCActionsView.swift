import SwiftUI

extension View {
    /// After a link scan finds the sticker already in use: “already on this task”,
    /// or “linked to another task — move it here?”.
    func tagLinkConflictAlert(_ nfc: NFCTagController, taskName: String? = nil) -> some View {
        modifier(TagLinkConflictAlert(nfc: nfc, taskName: taskName))
    }
}

private struct TagLinkConflictAlert: ViewModifier {
    @ObservedObject var nfc: NFCTagController
    /// The task you're linking from, so the buttons can name it.
    let taskName: String?

    func body(content: Content) -> some View {
        content.alert(
            title,
            isPresented: Binding(
                get: { nfc.linkConflict != nil },
                set: { if !$0 { nfc.linkConflict = nil } }
            ),
            presenting: nfc.linkConflict
        ) { conflict in
            switch conflict.kind {
            case .sameTask:
                Button("OK", role: .cancel) { nfc.linkConflict = nil }
            case .otherTask:
                Button("Cancel", role: .cancel) { nfc.linkConflict = nil }
                Button(taskName.map { "Use for “\($0)”" } ?? "Use for this task") {
                    nfc.linkConflict = nil
                    nfc.write(url: conflict.url, replacing: true)
                }
                .keyboardShortcut(.defaultAction)
            }
        } message: { conflict in
            switch conflict.kind {
            case .sameTask:
                Text("This sticker already logs “\(conflict.name ?? taskName ?? "this task")”.")
            case .otherTask:
                Text("This sticker logs “\(conflict.name ?? "another task")” right now. Switch it to \(taskName.map { "“\($0)”" } ?? "this task")? You’ll hold it to your iPhone once more.")
            }
        }
    }

    private var title: String {
        switch nfc.linkConflict?.kind {
        case .sameTask: return "Already linked"
        case .otherTask, .none:
            if let name = nfc.linkConflict?.name { return "Already used for “\(name)”" }
            return "Sticker already in use"
        }
    }
}

extension View {
    /// After a sticker is wiped, asks whether the task it pointed at should be deleted too.
    func tagClearAlert(
        prompt: Binding<ClearedTagPrompt?>,
        onDelete: @escaping (String) -> Void
    ) -> some View {
        alert(
            "Tag cleared",
            isPresented: Binding(
                get: { prompt.wrappedValue != nil },
                set: { if !$0 { prompt.wrappedValue = nil } }
            ),
            presenting: prompt.wrappedValue
        ) { item in
            if let taskId = item.taskId {
                Button("Keep the task", role: .cancel) { prompt.wrappedValue = nil }
                Button("Delete the task", role: .destructive) { onDelete(taskId) }
            } else {
                Button("OK", role: .cancel) { prompt.wrappedValue = nil }
            }
        } message: { item in
            if item.taskId != nil {
                Text("“\(item.taskName)” stays unless you delete it. Another tag can point at it, and more than one tag can share it.")
            } else {
                Text("Nothing was linked to this tag.")
            }
        }
    }
}

struct NFCWriteButton: View {
    let urlString: String
    /// Runs as soon as the sticker is linked.
    var onLinked: (() -> Void)? = nil
    /// Names the task in the “already used” dialog.
    var taskName: String? = nil
    @StateObject private var nfc = NFCTagController()

    var body: some View {
        VStack(spacing: 8) {
            Button {
                guard let url = URL(string: urlString) else { return }
                nfc.write(url: url)
            } label: {
                Label("Link a tag", systemImage: "wave.3.right")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)

            if !NFCTagController.isAvailable {
                Text(NFCTagController.unavailableMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            statusLabel
        }
        .onChange(of: nfc.status) { _, status in
            if case .success = status { onLinked?() }
        }
        .tagLinkConflictAlert(nfc, taskName: taskName)
    }

    @ViewBuilder private var statusLabel: some View {
        switch nfc.status {
        case .idle:
            EmptyView()
        case .success(let message):
            Text(message).font(.caption).foregroundStyle(.green)
        case .failed(let message):
            Text(message).font(.caption).foregroundStyle(.red)
        }
    }
}

struct NFCReadButton: View {
    let onURL: (URL) -> Void
    @StateObject private var nfc = NFCTagController()

    var body: some View {
        Button {
            nfc.read(onURL: onURL)
        } label: {
            Label("Read tag", systemImage: "wave.3.right.circle")
        }
    }
}
