import FirebaseAuth
import FirebaseFirestore
import SwiftUI

struct NFCSuccess: Identifiable {
    let id = UUID()
    var title = "NFC Read"
    let message: String
    /// The screen shows the result itself, so the overlay only adds confetti and Appi.
    var inline = false
    /// Runs once the celebration is gone, so sheets it opens aren't covered.
    let then: () -> Void
}

extension EnvironmentValues {
    @Entry var celebrateNFC: (NFCSuccess) -> Void = { $0.then() }
    @Entry var nfcSuccess: NFCSuccess? = nil
}

/// Plays on top of Home after a tag is read: confetti over the screen and Appi
/// rising from the bottom with the result above him. Dismisses itself, or on tap.
struct NFCSuccessView: View {
    let success: NFCSuccess
    let onDone: () -> Void

    @State private var appi = AppiController()
    @State private var shown = false
    @State private var finished = false

    private static let duration: Duration = .seconds(2.8)

    var body: some View {
        GeometryReader { geo in
            let scale = WelcomeLayout.scale(for: geo.size.width)

            ZStack(alignment: .bottom) {
                LinearGradient(
                    colors: [ApprchTheme.paper.opacity(0), ApprchTheme.paper.opacity(0.95), ApprchTheme.paper],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: geo.size.height * 0.5)
                .opacity(shown && !success.inline ? 1 : 0)

                ConfettiView()
                    .allowsHitTesting(false)

                AppiView(playsIntro: false)

                VStack(spacing: 6) {
                    Label(success.title, systemImage: "wave.3.right.circle.fill")
                        .font(ApprchFont.title2())
                        .foregroundStyle(ApprchTheme.ink)
                        .labelStyle(SuccessLabelStyle())
                    Text(success.message)
                        .font(ApprchFont.subhead())
                        .foregroundStyle(ApprchTheme.inkSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 32)
                .padding(.bottom, WelcomeLayout.appiHeight * scale + geo.safeAreaInsets.bottom + 20)
                .scaleEffect(shown ? 1 : 0.9, anchor: .bottom)
                .opacity(shown && !success.inline ? 1 : 0)
                .offset(y: shown ? 0 : 16)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
        }
        .ignoresSafeArea()
        .environment(appi)
        .contentShape(.rect)
        .onTapGesture(perform: finish)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Continues")
        .task {
            try? await Task.sleep(for: .milliseconds(250))
            withAnimation(.spring(duration: 0.5, bounce: 0.35)) { shown = true }
            try? await Task.sleep(for: .milliseconds(500))
            appi.cheer()
            try? await Task.sleep(for: Self.duration - .milliseconds(750))
            finish()
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        appi.isTucked = true
        withAnimation(.smooth(duration: 0.3)) { shown = false }
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            onDone()
        }
    }
}

/// Shown after the lock-screen tag card is tapped: the task name in the middle,
/// confetti from the top, and Appi rising from the bottom. Logs the task itself.
struct TagLoggedView: View {
    let triggerId: String
    let onDone: () -> Void

    @EnvironmentObject private var authVM: AuthViewModel
    @State private var appi = AppiController()
    @State private var name: String?
    @State private var problem: String?
    @State private var shown = false
    @State private var finished = false

    var body: some View {
        ZStack {
            ApprchTheme.paper.ignoresSafeArea()
            ConfettiView()
                .allowsHitTesting(false)
            VStack(spacing: 8) {
                Text(problem == nil ? "Logged" : "Couldn’t log")
                    .font(ApprchFont.subhead(.semibold))
                    .foregroundStyle(problem == nil ? ApprchTheme.accent : .red)
                Text(name ?? problem ?? "Logging…")
                    .font(ApprchFont.largeTitle())
                    .foregroundStyle(ApprchTheme.ink)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scaleEffect(shown ? 1 : 0.92)
            .opacity(shown ? 1 : 0)
            AppiView(playsIntro: false)
        }
        .ignoresSafeArea()
        .environment(appi)
        .contentShape(.rect)
        .onTapGesture(perform: finish)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .task {
            withAnimation(.spring(duration: 0.5, bounce: 0.35)) { shown = true }
            await log()
            try? await Task.sleep(for: .milliseconds(500))
            appi.cheer()
            try? await Task.sleep(for: .seconds(2.4))
            finish()
        }
    }

    private func log() async {
        for _ in 0..<20 where Auth.auth().currentUser == nil {
            try? await Task.sleep(for: .milliseconds(250))
        }
        do {
            let snapshot = try await Firestore.firestore()
                .collection("tasks")
                .document(triggerId)
                .getDocument()
            guard snapshot.exists, let trigger = try? snapshot.data(as: Trigger.self) else {
                problem = "This task isn’t available"
                return
            }
            name = trigger.name
            try await EventStore.log(triggerId: triggerId, groupId: trigger.groupId)
            await authVM.selectSpace(trigger.groupId)
        } catch {
            problem = EventStore.userFacingMessage(for: error)
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        appi.isTucked = true
        withAnimation(.smooth(duration: 0.3)) { shown = false }
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            onDone()
        }
    }
}

private struct SuccessLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon
                .foregroundStyle(ApprchTheme.accent)
            configuration.title
        }
    }
}

/// One-shot confetti burst that falls from the top of the screen.
struct ConfettiView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date.now
    @State private var pieces: [Piece] = (0..<90).map { _ in Piece() }

    private static let colors: [Color] = [
        ApprchColor.Primary.c500,
        ApprchColor.Primary.c300,
        ApprchColor.Tertiary.c300,
        ApprchColor.Secondary.c400,
        Color(hex: 0xF7A8C4),
        Color(hex: 0x6FCF97),
    ]

    var body: some View {
        if reduceMotion {
            EmptyView()
        } else {
            TimelineView(.animation) { timeline in
                let t = timeline.date.timeIntervalSince(start)
                Canvas { context, size in
                    for piece in pieces {
                        let elapsed = t - piece.delay
                        guard elapsed > 0 else { continue }
                        let x = size.width * piece.x + piece.drift * sin(elapsed * piece.sway) * 30
                        let y = -20 + piece.speed * elapsed + 0.5 * 420 * elapsed * elapsed
                        guard y < size.height + 20 else { continue }
                        var ctx = context
                        ctx.opacity = min(1, max(0, 3.2 - elapsed))
                        ctx.translateBy(x: x, y: y)
                        ctx.rotate(by: .radians(piece.spin * elapsed))
                        ctx.scaleBy(x: cos(elapsed * piece.flip), y: 1)
                        let rect = CGRect(x: -piece.size / 2, y: -piece.size * 0.3, width: piece.size, height: piece.size * 0.6)
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(Self.colors[piece.color]))
                    }
                }
            }
        }
    }

    struct Piece {
        let x = Double.random(in: 0...1)
        let delay = Double.random(in: 0...0.5)
        let speed = Double.random(in: 60...220)
        let drift = Double.random(in: 0.4...1.2)
        let sway = Double.random(in: 2...5)
        let spin = Double.random(in: -6...6)
        let flip = Double.random(in: 3...9)
        let size = Double.random(in: 8...14)
        let color = Int.random(in: 0..<6)
    }
}
