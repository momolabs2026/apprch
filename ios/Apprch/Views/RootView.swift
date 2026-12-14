import SwiftUI
import FirebaseAuth

struct RootView: View {
    @EnvironmentObject var authVM: AuthViewModel
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("apprch.appearance") private var appearanceRaw = AppAppearance.system.rawValue
    @AppStorage("apprch.hasSeenOnboarding") private var hasSeenOnboarding = false
    /// Signed in already (Firebase restores it from the keychain at launch): skip the splash and go
    /// straight to Home. The animated splash only plays for someone who still has to sign in.
    @State private var splashDone = Auth.auth().currentUser != nil
    @Environment(\.colorScheme) private var scheme
    @State private var replayingOnboarding = ProcessInfo.processInfo.arguments.contains("-showOnboarding")
    @State private var replayingSteps = ProcessInfo.processInfo.arguments.contains("-showSteps")

    var body: some View {
        ZStack {
            appContent

            if replayingOnboarding {
                OnboardingReplay {
                    withAnimation(.smooth(duration: 0.45)) { replayingOnboarding = false }
                }
                .transition(.opacity)
                .zIndex(2)
            } else if replayingSteps {
                GroupSetupView(reviewMode: true) {
                    withAnimation(.smooth(duration: 0.45)) { replayingSteps = false }
                }
                .transition(.opacity)
                .zIndex(2)
            } else if showsWelcome {
                WelcomeFlowView(splashDone: $splashDone)
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .animation(.easeInOut(duration: 0.5), value: showsWelcome)
        .preferredColorScheme(showsWelcome || replayingOnboarding ? .dark : AppAppearance(rawValue: appearanceRaw)?.colorScheme)
        .onChange(of: showsWelcome) { _, showing in
            if !showing { hasSeenOnboarding = true }
        }
        // A tag tapped outside the app: log it once Home is up. The space's card shows it.
        .task(id: "\(authVM.pendingTrigger?.id ?? "")|\(isReady)") {
            guard isReady, authVM.pendingTrigger != nil else { return }
            await authVM.logPendingTrigger()
        }
    }

    private var isReady: Bool {
        if case .ready = authVM.state { return true }
        return false
    }

    private var showsWelcome: Bool {
        guard splashDone else { return true }
        switch authVM.state {
        case .loading:
            // Signed in, loading your spaces: Home's paper shows instead of the splash.
            return Auth.auth().currentUser == nil
        case .unauthenticated:
            return true
        case .needsGroup, .ready:
            return false
        }
    }

    @ViewBuilder
    private var appContent: some View {
        switch authVM.state {
        case .loading, .unauthenticated:
            DotGridBackground.paper(scheme).ignoresSafeArea()

        case .needsGroup:
            GroupSetupView()

        case .ready(let active, let spaces):
            HomeView(active: active, spaces: spaces)
                .alert(
                    "This task isn’t available",
                    isPresented: Binding(
                        get: { authVM.linkErrorMessage != nil },
                        set: { if !$0 { authVM.linkErrorMessage = nil } }
                    )
                ) {
                    Button("OK", role: .cancel) { authVM.linkErrorMessage = nil }
                } message: {
                    Text(authVM.linkErrorMessage ?? "")
                }
                .task(id: spaces.map(\.id).joined(separator: ",")) {
                    await WidgetSnapshotSync.refresh(groupIds: spaces.map(\.id))
                }
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    Task { await WidgetSnapshotSync.refresh(groupIds: spaces.map(\.id)) }
                }
        }
    }
}

/// The three welcome steps, shown on demand so they can be reviewed after sign in.
private struct OnboardingReplay: View {
    let onFinish: () -> Void
    @State private var appi = AppiController()

    var body: some View {
        ZStack {
            WelcomeBackground()
            AppiView(playsIntro: false)
            OnboardingView {
                appi.cheer()
                onFinish()
            }
        }
        .environment(appi)
    }
}
