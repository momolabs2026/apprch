import FirebaseAuth
import Lottie
import SwiftUI

struct GroupSetupView: View {
    @EnvironmentObject var authVM: AuthViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var reviewMode = false
    var onReviewDone: () -> Void = {}

    @State private var showsAboutYou: Bool
    @State private var mode: Mode = .choose
    @State private var groupName = ""
    @State private var inviteCode = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var paywallReason: PlusFeature?

    enum Mode { case choose, create, join }

    init(reviewMode: Bool = false, onReviewDone: @escaping () -> Void = {}) {
        self.reviewMode = reviewMode
        self.onReviewDone = onReviewDone
        _showsAboutYou = State(initialValue: reviewMode || !SurveyStore.isDone(uid: Auth.auth().currentUser?.uid))
    }

    var body: some View {
        if showsAboutYou {
            AboutYouView(savesAnswers: !reviewMode) {
                if !reviewMode {
                    SurveyStore.markDone(uid: Auth.auth().currentUser?.uid)
                }
                showsAboutYou = false
            }
            .transition(.opacity)
        } else {
            setup
                .transition(.opacity)
                .sheet(item: $paywallReason) { reason in
                    PaywallView(reason: reason)
                }
        }
    }

    private var setup: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button(reviewMode ? "Done" : "Sign out") {
                    if reviewMode {
                        onReviewDone()
                    } else {
                        try? authVM.signOut()
                    }
                }
                .buttonStyle(.apprchLink(font: ApprchFont.footnote(.semibold)))
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)

            ScrollView {
                VStack(spacing: 0) {
                    VStack(spacing: 32) {
                        header
                        content
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 120)

                    animation
                        .padding(.top, mode.animationSpacing)
                }
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .background(ApprchTheme.paper.ignoresSafeArea())
    }

    private var header: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(ApprchFont.title())
                .foregroundStyle(ApprchTheme.ink)
            Text(subtitle)
                .font(ApprchFont.subhead())
                .foregroundStyle(ApprchTheme.inkSecondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var content: some View {
        switch mode {
        case .choose:
            VStack(spacing: 16) {
                Button {
                    Task { await startSolo() }
                } label: {
                    loadingLabel("Use solo")
                }
                .buttonStyle(.apprchPrimary)

                Button {
                    withAnimation { mode = .create }
                } label: {
                    Text("Create a group").frame(maxWidth: .infinity)
                }
                .buttonStyle(.apprchSecondary)

                Button {
                    withAnimation { mode = .join }
                } label: {
                    Text("Join with invite code").frame(maxWidth: .infinity)
                }
                .buttonStyle(.apprchSecondary)

                errorLabel
            }
            .disabled(isLoading)

        case .create:
            VStack(spacing: 32) {
                ApprchUnderlineField(placeholder: "Group name (e.g. The Appi Friends)", text: $groupName)
                    .onChange(of: groupName) { _, newValue in
                        if newValue.count > GroupStore.maxNameLength {
                            groupName = GroupStore.limitName(newValue)
                            errorMessage = "Group name is too long!"
                        }
                    }
                    .submitLabel(.done)
                    .onSubmit { Task { await createGroup() } }

                VStack(spacing: 16) {
                    errorLabel
                    submitButton("Create group") { await createGroup() }
                    backButton
                }
            }

        case .join:
            VStack(spacing: 32) {
                ApprchUnderlineField(placeholder: "Join Code", text: $inviteCode)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .submitLabel(.join)
                    .onSubmit { Task { await joinGroup() } }

                VStack(spacing: 16) {
                    errorLabel
                    submitButton("Join group") { await joinGroup() }
                    backButton
                }
            }
        }
    }

    private var animation: some View {
        LottieView(animation: LottieAnimation.named(mode.animationName))
            .resizable()
            .playbackMode(reduceMotion
                ? .paused(at: .progress(0))
                : .playing(.fromProgress(0, toProgress: 1, loopMode: .loop)))
            .frame(width: mode.animationSide, height: mode.animationSide)
            .id(mode)
            .transition(.opacity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var title: String {
        switch mode {
        case .choose: return "Let’s set you up!"
        case .create: return "Create a group"
        case .join: return "Join a group"
        }
    }

    private var subtitle: String {
        switch mode {
        case .choose: return "You’ll always keep a Solo space. Groups are extra spaces you can move Tasks into."
        case .create: return "This adds a group next to your Solo space. Tasks stay private until you move one."
        case .join: return "Enter the invite code. Your Solo space stays yours."
        }
    }

    @ViewBuilder private var errorLabel: some View {
        if let msg = errorMessage {
            Text(msg)
                .font(ApprchFont.caption())
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
        }
    }

    private var backButton: some View {
        Button("Back") {
            errorMessage = nil
            withAnimation { mode = .choose }
        }
        .buttonStyle(.apprchLink)
        .disabled(isLoading)
    }

    private func loadingLabel(_ label: String) -> some View {
        ZStack {
            Text(label).opacity(isLoading ? 0 : 1)
            if isLoading {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func submitButton(_ label: String, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            loadingLabel(label)
        }
        .buttonStyle(.apprchPrimary)
        .disabled(isLoading)
    }

    private func startSolo() async {
        guard !reviewMode else { return }
        isLoading = true
        errorMessage = nil
        do {
            try await GroupStore.create(name: "Solo", solo: true)
        } catch {
            errorMessage = GroupStore.userFacingMessage(for: error)
        }
        isLoading = false
    }

    private func createGroup() async {
        guard !groupName.isEmpty else { return }
        guard !reviewMode else { return }
        isLoading = true
        errorMessage = nil
        do {
            try await GroupStore.create(name: groupName.trimmingCharacters(in: .whitespacesAndNewlines), solo: false)
        } catch {
            errorMessage = GroupStore.userFacingMessage(for: error)
            paywallReason = GroupStore.plusFeature(for: error)
        }
        isLoading = false
    }

    private func joinGroup() async {
        guard !inviteCode.isEmpty else { return }
        guard !reviewMode else { return }
        isLoading = true
        errorMessage = nil
        do {
            try await GroupStore.join(inviteCode: inviteCode)
        } catch {
            errorMessage = GroupStore.userFacingMessage(for: error)
            paywallReason = GroupStore.plusFeature(for: error)
        }
        isLoading = false
    }
}

private extension GroupSetupView.Mode {
    var animationName: String {
        switch self {
        case .choose: return "apprch-setup-solo"
        case .create: return "apprch-setup-group"
        case .join: return "apprch-setup-join"
        }
    }

    var animationSide: CGFloat {
        self == .create ? 320 : 260
    }

    /// The Lottie canvases have transparent margins, so Create and Join tuck up under the buttons.
    var animationSpacing: CGFloat {
        switch self {
        case .choose: return 12
        case .create: return -46
        case .join: return -26
        }
    }
}
