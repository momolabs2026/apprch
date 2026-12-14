import SwiftUI
import RevenueCat

/// Copy lives in PlusCopy.strings so it's easy to edit.
func plusCopy(_ key: String) -> String {
    NSLocalizedString(key, tableName: "PlusCopy", comment: "")
}

/// Why Plus exists, what it adds, and the plans. Opened from a limit (with `reason`) or from Profile.
struct PaywallView: View {
    var reason: PlusFeature? = nil

    @ObservedObject private var store = PlusStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var selected: Package?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    if let reason {
                        Text(plusCopy("reason.\(reason.rawValue)"))
                            .font(ApprchFont.subhead(.semibold))
                            .foregroundStyle(ApprchTheme.accent)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(ApprchTheme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                    }
                    why
                    features
                    if store.isPlus {
                        Label(plusCopy("paywall.thanksPlus"), systemImage: "heart.fill")
                            .font(ApprchFont.headline())
                            .foregroundStyle(ApprchTheme.accent)
                    } else {
                        plans
                    }
                    footer
                }
                .padding(20)
            }
            .background(ApprchTheme.paper)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task { await store.refresh() }
            .onChange(of: store.isPlus) { _, isPlus in
                if isPlus && reason != nil { dismiss() }
            }
            .alert("Apprch Plus", isPresented: Binding(
                get: { store.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(store.errorMessage ?? "")
            }
        }
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Apprch Plus")
                    .font(ApprchFont.footnote(.semibold))
                    .foregroundStyle(ApprchTheme.accent)
                Text(plusCopy("paywall.title"))
                    .font(ApprchFont.title2())
                    .foregroundStyle(ApprchTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            AppiPeek(mood: .cheer, trigger: 0, height: 64)
                .frame(width: 80)
                .accessibilityHidden(true)
        }
    }

    private var why: some View {
        VStack(alignment: .leading, spacing: 12) {
            point("checkmark.circle.fill", "paywall.point.free")
            point("server.rack", "paywall.point.servers")
            point("sparkles", "paywall.point.figurines")
            point("heart.fill", "paywall.point.thanks")
        }
        .padding(16)
        .background(ApprchTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func point(_ symbol: String, _ key: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(ApprchTheme.accent)
                .frame(width: 22)
            Text(plusCopy(key))
                .font(ApprchFont.subhead())
                .foregroundStyle(ApprchTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(plusCopy("paywall.features.title"))
                .font(ApprchFont.headline())
                .foregroundStyle(ApprchTheme.ink)
            // Only what's actually behind Plus (PlusRules.plusFeatures).
            ForEach(PlusFeature.allCases.filter(PlusRules.needsPlus).compactMap(\.featureKey), id: \.self) { key in
                Label(plusCopy("paywall.feature.\(key)"), systemImage: "plus.circle.fill")
                    .font(ApprchFont.subhead())
                    .foregroundStyle(ApprchTheme.ink)
                    .labelStyle(PlusFeatureLabelStyle())
            }
        }
    }

    @ViewBuilder private var plans: some View {
        if PlusStore.config.apiKey == nil {
            Text(plusCopy("paywall.notSetUp"))
                .font(ApprchFont.footnote())
                .foregroundStyle(ApprchTheme.inkSecondary)
        } else if store.packages.isEmpty {
            ProgressView().frame(maxWidth: .infinity)
        } else {
            VStack(spacing: 10) {
                ForEach(store.packages, id: \.identifier) { package in
                    let isSelected = (selected ?? store.packages.first)?.identifier == package.identifier
                    Button { selected = package } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(package.periodLabel)
                                    .font(ApprchFont.body(.semibold))
                                    .foregroundStyle(ApprchTheme.ink)
                                if let trial = package.trialLabel {
                                    Text(trial)
                                        .font(ApprchFont.caption(.semibold))
                                        .foregroundStyle(ApprchTheme.accent)
                                }
                            }
                            Spacer()
                            Text(package.priceLabel)
                                .font(ApprchFont.subhead(.semibold))
                                .foregroundStyle(ApprchTheme.ink)
                        }
                        .padding(14)
                        .background(ApprchTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14)
                                .strokeBorder(isSelected ? ApprchTheme.accent : ApprchTheme.hairline, lineWidth: isSelected ? 2 : 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }

                Button {
                    if let package = selected ?? store.packages.first {
                        Task { await store.purchase(package) }
                    }
                } label: {
                    Group {
                        if store.isLoading {
                            ProgressView().tint(.white)
                        } else {
                            Text((selected ?? store.packages.first)?.trialLabel != nil ? "Start free trial" : "Get Apprch Plus")
                        }
                    }
                    .font(ApprchFont.body(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(ApprchTheme.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(store.isLoading)
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 10) {
            Button(plusCopy("paywall.restore")) { Task { await store.restore() } }
                .font(ApprchFont.subhead(.semibold))
            Text(plusCopy("paywall.cancelAnytime"))
                .font(ApprchFont.caption())
                .foregroundStyle(ApprchTheme.inkSecondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 16) {
                if let terms = PlusStore.config.termsURL {
                    Button(plusCopy("paywall.terms")) { openURL(terms) }
                }
                if let privacy = PlusStore.config.privacyURL {
                    Button(plusCopy("paywall.privacy")) { openURL(privacy) }
                }
            }
            .font(ApprchFont.caption(.semibold))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }
}

private struct PlusFeatureLabelStyle: LabelStyle {
    func makeBody(configuration: LabelStyleConfiguration) -> some View {
        HStack(spacing: 10) {
            configuration.icon.foregroundStyle(ApprchTheme.accent)
            configuration.title
        }
    }
}

/// A small lock badge for things that need Plus.
struct PlusBadge: View {
    var body: some View {
        Label("Plus", systemImage: "lock.fill")
            .font(ApprchFont.caption(.semibold))
            .foregroundStyle(ApprchTheme.accent)
            .labelStyle(.titleAndIcon)
    }
}

private extension PlusFeature {
    /// Its line in PlusCopy.strings ("paywall.feature.<key>").
    var featureKey: String? {
        switch self {
        case .moreMembers: return "members"
        case .moreGroups: return "groups"
        case .moreViews: return "views"
        case .fullHistory, .csvExport: return self == .fullHistory ? "history" : nil
        case .moreWidgets: return "widgets"
        case .personSplit: return "split"
        }
    }
}
