import AudioToolbox

import Combine
import Foundation
import UIKit
@preconcurrency import CoreNFC

@MainActor
final class NFCTagController: NSObject, ObservableObject {
    enum Status: Equatable {
        case idle
        case success(String)
        case failed(String)
    }

    @Published var status: Status = .idle
    /// True after the person closes the system scan card, until the next scan starts.
    @Published private(set) var userStoppedScan = false
    /// Set after a link scan finds the sticker already in use; the view shows a dialog for it.
    @Published var linkConflict: LinkConflict?

    struct LinkConflict: Identifiable {
        enum Kind {
            /// The sticker already carries the task being linked.
            case sameTask
            /// The sticker carries a different task; `name` is nil when it can't be looked up.
            case otherTask
        }
        let id = UUID()
        let kind: Kind
        let name: String?
        /// The link that was being written, so “Move it here” can try again.
        let url: URL
    }

    static var unavailableMessage: String {
        "NFC needs a physical iPhone, not the Simulator."
    }

    static var isAvailable: Bool {
        NFCNDEFReaderSession.readingAvailable
    }

    nonisolated private let pending = Pending()
    private var session: NFCNDEFReaderSession?

    /// `replacing` skips the check for a sticker that already carries another task.
    func write(url: URL, replacing: Bool = false) {
        guard Self.isAvailable else {
            status = .failed(Self.unavailableMessage)
            return
        }
        linkConflict = nil
        pending.allowReplace = replacing
        pending.conflict = nil
        pending.urlToWrite = url
        pending.linkEmptyTo = nil
        pending.onRead = nil
        pending.onEmpty = nil
        pending.onCleared = nil
        pending.pairing = true
        pending.clearing = false
        status = .idle
        // The first heartbeat plays before the scan card opens, so it is felt even if the card mutes the rest.
        TagHaptics.shared.startHeartbeat()
        cueGeneration += 1
        let generation = cueGeneration
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: TagHaptics.linkCueLength)
            guard let self, self.cueGeneration == generation else { return }
            self.beginSession(alert: "Hold the top of your iPhone on the tag to link this task.")
        }
    }

    private var cueGeneration = 0

    /// The sticker from the most recent scan, by hardware ID, when iOS reveals it.
    var lastTagId: String? { pending.tagId }

    /// Stickers read through an NDEF session are still MIFARE / ISO 15693 / ISO 7816 / FeliCa
    /// tags underneath, which carry a hardware ID.
    nonisolated static func hardwareId(of tag: any NFCNDEFTag) -> String? {
        let data: Data?
        if let mifare = tag as? NFCMiFareTag {
            data = mifare.identifier
        } else if let iso15693 = tag as? NFCISO15693Tag {
            data = iso15693.identifier
        } else if let iso7816 = tag as? NFCISO7816Tag {
            data = iso7816.identifier
        } else if let felica = tag as? NFCFeliCaTag {
            data = felica.currentIDm
        } else {
            data = nil
        }
        guard let data, !data.isEmpty else { return nil }
        return "uid_" + data.map { String(format: "%02x", $0) }.joined()
    }

    /// NFC Forum external type for the sticker's own ID, written after the link record.
    nonisolated private static let tagIdType = Data("apprch.web.app:tag".utf8)

    nonisolated static func tagIdRecord(_ tagId: String) -> NFCNDEFPayload {
        NFCNDEFPayload(format: .nfcExternal, type: tagIdType, identifier: Data(), payload: Data(tagId.utf8))
    }

    /// The ID an earlier link wrote onto this sticker, if any.
    nonisolated static func storedTagId(in message: NFCNDEFMessage?) -> String? {
        guard let record = message?.records.first(where: { $0.typeNameFormat == .nfcExternal && $0.type == tagIdType }),
              let id = String(data: record.payload, encoding: .utf8),
              !id.isEmpty
        else { return nil }
        return id
    }

    /// `onEmpty` runs when the tag has no Apprch link yet; without it an empty tag is reported as an error.
    /// With `linkEmptyTo`, an empty tag is written with that link in the same scan instead,
    /// and `onEmpty` runs once it is linked.
    func read(
        alert: String = "Hold the top of your iPhone on the tag to read it.",
        onURL: @escaping (URL) -> Void,
        linkEmptyTo: URL? = nil,
        onEmpty: (() -> Void)? = nil
    ) {
        guard Self.isAvailable else {
            status = .failed(Self.unavailableMessage)
            return
        }
        pending.urlToWrite = nil
        pending.linkEmptyTo = linkEmptyTo
        pending.allowReplace = false
        pending.onRead = onURL
        pending.onEmpty = onEmpty
        pending.onCleared = nil
        pending.pairing = false
        pending.clearing = false
        status = .idle
        userStoppedScan = false
        cueGeneration += 1
        TagHaptics.shared.cancel()
        beginSession(alert: alert)
    }

    /// Erases the sticker. The task is left alone; `onCleared` receives the link that was on it, if any.
    /// With `onlyTag`, any other sticker is left alone and the card says so.
    /// With `keepingTag`, the sticker stays listed on its task: used to blank a sticker
    /// for a Shortcuts automation, which only works on a sticker with nothing on it.
    func clear(
        onlyTag: (id: String, name: String)? = nil,
        keepingTag: Bool = false,
        onCleared: @escaping (URL?) -> Void
    ) {
        guard Self.isAvailable else {
            status = .failed(Self.unavailableMessage)
            return
        }
        pending.expectedTag = onlyTag
        pending.urlToWrite = nil
        pending.linkEmptyTo = nil
        pending.onRead = nil
        pending.onEmpty = nil
        pending.onCleared = onCleared
        pending.allowReplace = false
        pending.pairing = false
        pending.clearing = true
        pending.keepsTag = keepingTag
        status = .idle
        userStoppedScan = false
        cueGeneration += 1
        TagHaptics.shared.cancel()
        beginSession(alert: onlyTag.map { keepingTag
            ? "Hold the top of your iPhone on “\($0.name)” to clear it."
            : "Hold the top of your iPhone on “\($0.name)” to unlink it." }
            ?? "Hold the top of your iPhone on the tag to clear it.")
    }

    private func beginSession(alert: String) {
        didSucceed = false
        sessionEnded = false
        afterDismiss = nil
        pending.didSucceed = false
        pending.tagId = nil
        pending.conflict = nil
        pending.delivered = false
        pending.silence?.cancel()
        pending.onFinish = nil
        let next = NFCNDEFReaderSession(delegate: self, queue: nil, invalidateAfterFirstRead: false)
        next.alertMessage = alert
        let previous = session
        pending.activeSession = next
        session = next
        previous?.invalidate()
        userStoppedScan = false
        next.begin()
    }

    private var didSucceed = false
    private var sessionEnded = false
    private var afterDismiss: (() -> Void)?

    /// The system scan sheet lingers on its checkmark after `invalidate()`, so read results
    /// are handed over only once the session has ended and the sheet has slid away.
    fileprivate func deliverAfterDismiss(_ action: @escaping () -> Void) {
        afterDismiss = action
        if sessionEnded {
            flushAfterSheetCloses()
        } else {
            Task {
                try? await Task.sleep(for: .seconds(3))
                flush()
            }
        }
    }

    fileprivate func sessionDidEnd() {
        sessionEnded = true
        flushAfterSheetCloses()
        TagHaptics.shared.scanEnded()
    }

    private func flushAfterSheetCloses() {
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            flush()
        }
    }

    private func flush() {
        guard let action = afterDismiss else { return }
        afterDismiss = nil
        action()
    }

    fileprivate func publish(success: Bool, message: String) {
        if success {
            didSucceed = true
            if !pending.pairing, !pending.clearing {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        } else {
            guard !didSucceed else { return }
            if pending.pairing || pending.clearing {
                queue(.failed)
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
        status = success ? .success(message) : .failed(message)
    }

    /// Ends a scan we already handled. Waits until the tag has left so iOS does not
    /// post its own "Open in Apprch" card on top of the app.
    private func finishHold() {
        guard pending.didSucceed, !pending.delivered else { return }
        pending.delivered = true
        pending.silence?.cancel()
        let action = pending.onFinish
        let message = pending.successMessage
        pending.activeSession?.invalidate()
        // Right after invalidate is when the logging haptic is felt, so the link/clear result plays here too.
        TagHaptics.shared.scanReleased()
        publish(success: true, message: message)
        if let action {
            deliverAfterDismiss(action)
        }
    }

    fileprivate func tick(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    fileprivate func queue(_ feel: TagHaptics.Feel) {
        TagHaptics.shared.queueAfterScan(feel)
    }
}

/// Haptics for linking and clearing stickers.
///
/// While Apple's Ready to Scan card is up, iOS drops every haptic the app plays (impact,
/// notification, vibrate and Core Haptics were all tried on device). Only two moments get
/// through: just before the card opens, and as the scan ends at the checkmark. So a link
/// gets a “get ready” pulse on the button tap and a success at the checkmark; in between,
/// the card's own detect tap is all there is.
/// Shared, so a sheet closing right after a link does not cut the checkmark haptic off.
@MainActor
final class TagHaptics {
    static let shared = TagHaptics()

    enum Feel: String {
        /// The checkmark success.
        case linked
        /// A hard break, then a softer one.
        case cleared
        case failed
    }

    /// How long the “get ready” pulse gets before the scan card opens and mutes the app.
    static let linkCueLength: Duration = .milliseconds(450)

    private let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private let notify = UINotificationFeedbackGenerator()

    private var loop: Task<Void, Never>?
    private var queued: Feel?
    private var scanOver = false
    private var activeObserver: NSObjectProtocol?

    private init() {
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                TagHaptics.shared.flushIfReady()
            }
        }
    }

    // MARK: Phases

    private func pulse(_ kind: UINotificationFeedbackGenerator.FeedbackType) {
        UINotificationFeedbackGenerator().notificationOccurred(kind)
    }

    /// Link button tapped: a strong thump and a double pulse while the app is still in front.
    func startHeartbeat() {
        stopLoop()
        queued = nil
        scanOver = false
        heavy.prepare()
        heavy.impactOccurred(intensity: 1)
        loop = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(140))
            guard let self, !Task.isCancelled else { return }
            self.pulse(.success)
        }
    }

    /// Plays `feel` as the scan ends.
    func queueAfterScan(_ feel: Feel) {
        stopLoop()
        queued = feel
        flushIfReady()
    }

    /// The card has just been told to close after a success: this is the moment haptics get through.
    func scanReleased() {
        stopLoop()
        guard let feel = queued else { return }
        queued = nil
        play(feel)
    }

    /// The scan session ended (link, clear, cancel or error).
    func scanEnded() {
        stopLoop()
        scanOver = true
        guard queued != nil else { return }
        // If the app never left the active state, give the sheet time to slide away.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            self?.flushIfReady()
        }
    }

    /// A new read or clear: nothing from a previous link should play.
    func cancel() {
        stopLoop()
        queued = nil
        scanOver = false
    }

    // MARK: Playback

    private func flushIfReady() {
        guard scanOver, let feel = queued, UIApplication.shared.applicationState == .active else { return }
        queued = nil
        play(feel)
    }

    private func play(_ feel: Feel) {
        switch feel {
        case .linked:
            pulse(.success)
        case .cleared:
            // Three short drops: the sticker letting go.
            pulse(.error)
        case .failed:
            notify.notificationOccurred(.error)
        }
    }

    private func stopLoop() {
        loop?.cancel()
        loop = nil
    }
}

extension NFCTagController: NFCNDEFReaderSessionDelegate {
    nonisolated func readerSessionDidBecomeActive(_ session: NFCNDEFReaderSession) {
        let pairing = pending.pairing
        Task { @MainActor in
            if !pairing {
                self.tick(.light)
            }
        }
    }

    nonisolated func readerSession(_ session: NFCNDEFReaderSession, didInvalidateWithError error: Error) {
        guard pending.activeSession === session else { return }
        let succeeded = pending.didSucceed
        let conflict = pending.conflict
        Task { @MainActor in
            self.sessionDidEnd()
            if let conflict {
                self.deliverAfterDismiss {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    self.linkConflict = conflict
                }
                return
            }
            if succeeded {
                self.finishHold()
                return
            }
            let nfcError = error as NSError
            if nfcError.domain == NFCReaderError.errorDomain,
               nfcError.code == NFCReaderError.readerSessionInvalidationErrorUserCanceled.rawValue {
                self.userStoppedScan = true
                return
            }
            self.publish(success: false, message: error.localizedDescription)
        }
    }

    nonisolated func readerSession(_ session: NFCNDEFReaderSession, didDetectNDEFs messages: [NFCNDEFMessage]) {}

    nonisolated func readerSession(_ session: NFCNDEFReaderSession, didDetect tags: [any NFCNDEFTag]) {
        guard pending.activeSession === session else { return }
        if pending.didSucceed {
            session.alertMessage = pending.holdAlert
            session.restartPolling()
            scheduleRelease()
            return
        }
        guard let first = tags.first else { return }
        pending.tagId = Self.hardwareId(of: first)
        if tags.count > 1 {
            session.alertMessage = "More than one tag found. Try again with a single tag."
            session.restartPolling()
            return
        }

        session.alertMessage = pending.onCleared != nil
            ? "Tag found. Clearing…"
            : (pending.urlToWrite == nil ? "Tag found. Reading…" : "Tag found. Writing…")
        // No app haptic here: the scan card mutes it. The card plays its own detect tap.

        let pending = self.pending
        nonisolated(unsafe) let connectedSession = session
        nonisolated(unsafe) let connectedTag = first
        connectedSession.connect(to: connectedTag) { [weak self] error in
            if let error {
                connectedSession.invalidate(errorMessage: error.localizedDescription)
                return
            }
            if pending.onCleared != nil {
                self?.clear(connectedTag, session: connectedSession)
            } else if let url = pending.urlToWrite {
                self?.write(url, to: connectedTag, session: connectedSession)
            } else {
                self?.read(from: connectedTag, session: connectedSession)
            }
        }
    }

    nonisolated fileprivate func write(
        _ url: URL,
        to tag: any NFCNDEFTag,
        session: NFCNDEFReaderSession,
        then: @escaping () -> Void = {}
    ) {
        nonisolated(unsafe) let connectedSession = session
        nonisolated(unsafe) let connectedTag = tag
        // A task made in this scan is not saved yet; its form adds the sticker when saved.
        let recordsTag = pending.linkEmptyTo == nil
        let pending = self.pending
        // Note what the sticker pointed at before, so it leaves that task's list,
        // and reuse the ID it already carries so relinking never lists it twice.
        connectedTag.readNDEF { [weak self] old, _ in
            let previous = old?.records.compactMap { $0.wellKnownTypeURIPayload() }.first
            let tagId = pending.tagId ?? Self.storedTagId(in: old) ?? TaskTags.fallbackId()
            pending.tagId = tagId
            nonisolated(unsafe) let then = then
            let link: @Sendable () -> Void = { [weak self] in
                self?.writeLink(url, tagId: tagId, to: connectedTag, session: connectedSession, then: then) {
                    guard recordsTag, let taskId = AppLinks.triggerId(from: url) else { return }
                    Task {
                        if let oldId = previous.flatMap(AppLinks.triggerId(from:)), oldId != taskId {
                            await TaskTags.remove(taskId: oldId, tagId: tagId)
                        }
                        await TaskTags.record(taskId: taskId, tagId: tagId)
                    }
                }
            }
            let stop: @Sendable (NFCTagController.LinkConflict.Kind, String) -> Void = { kind, taskId in
                Task {
                    let name = await TaskStore.name(for: taskId)
                    pending.conflict = NFCTagController.LinkConflict(kind: kind, name: name, url: url)
                    connectedSession.invalidate()
                }
            }
            guard recordsTag,
                  let oldId = previous.flatMap(AppLinks.triggerId(from:)),
                  let newId = AppLinks.triggerId(from: url)
            else {
                link()
                return
            }
            if oldId != newId {
                // A different task: ask before taking the sticker away from it.
                if pending.allowReplace {
                    link()
                } else {
                    connectedSession.alertMessage = "Checking this tag…"
                    Task {
                        // Its old task was deleted (or isn't yours): just take it, no second scan.
                        if await TaskStore.name(for: oldId) == nil {
                            link()
                        } else {
                            stop(.otherTask, oldId)
                        }
                    }
                }
                return
            }
            // Same task: only “already linked” if it is still on the task's list.
            // A sticker taken off the list is linked again as normal.
            connectedSession.alertMessage = "Checking this tag…"
            Task {
                if await TaskTags.isListed(taskId: newId, tagId: tagId) {
                    stop(.sameTask, newId)
                } else {
                    link()
                }
            }
        }
    }

    nonisolated private func writeLink(
        _ url: URL,
        tagId: String,
        to tag: any NFCNDEFTag,
        session: NFCNDEFReaderSession,
        then: @escaping () -> Void,
        onWritten: @escaping @Sendable () -> Void
    ) {
        nonisolated(unsafe) let connectedSession = session
        nonisolated(unsafe) let connectedTag = tag
        connectedTag.queryNDEFStatus { [weak self] status, capacity, error in
            if let error {
                connectedSession.invalidate(errorMessage: error.localizedDescription)
                return
            }
            guard status != .notSupported else {
                connectedSession.invalidate(errorMessage: "This tag isn’t writable.")
                return
            }
            guard status != .readOnly else {
                connectedSession.invalidate(errorMessage: "This tag is locked and can’t be written.")
                return
            }
            guard let payload = NFCNDEFPayload.wellKnownTypeURIPayload(url: url) else {
                connectedSession.invalidate(errorMessage: "Couldn’t build the tag link.")
                return
            }
            // The link stays the first record, so iOS still opens it from the sticker as before.
            let withId = NFCNDEFMessage(records: [payload, Self.tagIdRecord(tagId)])
            let message = withId.length <= capacity ? withId : NFCNDEFMessage(records: [payload])
            guard message.length <= capacity else {
                connectedSession.invalidate(errorMessage: "This tag doesn’t have enough space.")
                return
            }
            connectedTag.writeNDEF(message) { error in
                if let error {
                    connectedSession.invalidate(errorMessage: error.localizedDescription)
                    return
                }
                onWritten()
                Task { @MainActor in
                    self?.queue(.linked)
                }
                self?.hold(
                    connectedSession,
                    alert: "Tag linked. Move your iPhone away.",
                    message: "Tag linked.",
                    then: then
                )
            }
        }
    }

    nonisolated fileprivate func read(from tag: any NFCNDEFTag, session: NFCNDEFReaderSession) {
        nonisolated(unsafe) let connectedSession = session
        nonisolated(unsafe) let connectedTag = tag
        let onRead = pending.onRead
        let onEmpty = pending.onEmpty
        let linkEmptyTo = pending.linkEmptyTo
        let pending = self.pending
        connectedTag.readNDEF { [weak self] message, error in
            let isEmpty = (error as NSError?)?.code == NFCReaderError.ndefReaderSessionErrorZeroLengthMessage.rawValue
            if let error, !isEmpty {
                connectedSession.invalidate(errorMessage: error.localizedDescription)
                return
            }
            let url = message?.records.compactMap { $0.wellKnownTypeURIPayload() }.first
            guard let url else {
                if let linkEmptyTo {
                    // Empty sticker: link it now so the person scans only once.
                    pending.pairing = true
                    connectedSession.alertMessage = "Empty tag. Linking…"
                    self?.write(linkEmptyTo, to: connectedTag, session: connectedSession, then: { onEmpty?() })
                    return
                }
                guard let onEmpty else {
                    connectedSession.invalidate(errorMessage: "No link found on this tag.")
                    return
                }
                self?.hold(
                    connectedSession,
                    alert: "Empty tag. Move your iPhone away.",
                    message: "Empty tag found.",
                    then: onEmpty
                )
                return
            }
            // Logging a sticker also lists it on its task, so stickers linked before this list existed show up.
            if let tagId = pending.tagId ?? Self.storedTagId(in: message), let taskId = AppLinks.triggerId(from: url) {
                Task { await TaskTags.record(taskId: taskId, tagId: tagId) }
            }
            self?.hold(
                connectedSession,
                alert: "Got it. Move your iPhone away.",
                message: "Tag read.",
                then: { onRead?(url) }
            )
        }
    }

    nonisolated fileprivate func clear(_ tag: any NFCNDEFTag, session: NFCNDEFReaderSession) {
        nonisolated(unsafe) let connectedSession = session
        nonisolated(unsafe) let connectedTag = tag
        let onCleared = pending.onCleared
        let tagId = pending.tagId
        let expected = pending.expectedTag
        let keepsTag = pending.keepsTag
        connectedTag.readNDEF { [weak self] message, error in
            let isEmpty = (error as NSError?)?.code == NFCReaderError.ndefReaderSessionErrorZeroLengthMessage.rawValue
            if let error, !isEmpty {
                connectedSession.invalidate(errorMessage: error.localizedDescription)
                return
            }
            let previous = message?.records.compactMap { $0.wellKnownTypeURIPayload() }.first
            let tagId = tagId ?? Self.storedTagId(in: message)
            if let expected, let tagId, tagId != expected.id {
                connectedSession.invalidate(errorMessage: "That’s a different tag. Hold your iPhone on “\(expected.name)”.")
                return
            }
            connectedTag.queryNDEFStatus { status, _, error in
                if let error {
                    connectedSession.invalidate(errorMessage: error.localizedDescription)
                    return
                }
                guard status == .readWrite else {
                    let message = status == .readOnly
                        ? "This tag is locked and can’t be cleared."
                        : "This tag can’t be cleared."
                    connectedSession.invalidate(errorMessage: message)
                    return
                }
                let empty = NFCNDEFPayload(format: .empty, type: Data(), identifier: Data(), payload: Data())
                connectedTag.writeNDEF(NFCNDEFMessage(records: [empty])) { error in
                    if let error {
                        connectedSession.invalidate(errorMessage: error.localizedDescription)
                        return
                    }
                    if !keepsTag, let tagId, let taskId = previous.flatMap(AppLinks.triggerId(from:)) {
                        Task { await TaskTags.remove(taskId: taskId, tagId: tagId) }
                    }
                    Task { @MainActor in
                        self?.queue(.cleared)
                    }
                    self?.hold(
                        connectedSession,
                        alert: "Tag cleared. Move your iPhone away.",
                        message: "Tag cleared.",
                        then: { onCleared?(previous) }
                    )
                }
            }
        }
    }

    /// Keeps the system scan session alive while the sticker is still in range.
    nonisolated private func hold(
        _ session: NFCNDEFReaderSession,
        alert: String,
        message: String,
        then: @escaping () -> Void
    ) {
        pending.didSucceed = true
        pending.successMessage = message
        pending.holdAlert = alert
        pending.onFinish = then
        session.alertMessage = alert
        session.restartPolling()
        scheduleRelease()
    }

    nonisolated private func scheduleRelease() {
        pending.silence?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.finishHold()
            }
        }
        pending.silence = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3, execute: work)
    }
}

/// CoreNFC callbacks are not Sendable; this box lets the session read the pending URL off the main actor.
nonisolated private final class Pending: @unchecked Sendable {
    var urlToWrite: URL?
    var linkEmptyTo: URL?
    /// Hardware ID of the sticker in this scan, when iOS reveals it.
    var tagId: String?
    /// Unlinking one listed tag: the sticker that should be wiped.
    var expectedTag: (id: String, name: String)?
    /// Link scans: overwrite a sticker that carries another task without asking.
    var allowReplace = false
    /// Why a link scan stopped without writing, shown once the card closes.
    var conflict: NFCTagController.LinkConflict?
    var onRead: ((URL) -> Void)?
    var onEmpty: (() -> Void)?
    var onCleared: ((URL?) -> Void)?
    var onFinish: (() -> Void)?
    var activeSession: NFCNDEFReaderSession?
    var didSucceed = false
    var delivered = false
    var successMessage = "Tag read."
    var holdAlert = "Move your iPhone away."
    var silence: DispatchWorkItem?
    var pairing = false
    var clearing = false
    var keepsTag = false
}
