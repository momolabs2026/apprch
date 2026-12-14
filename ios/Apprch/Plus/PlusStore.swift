import Foundation
import Combine
import RevenueCat

/// Apprch Plus through RevenueCat. Entitlement "plus"; products apprch_plus_monthly,
/// apprch_plus_yearly and (optional) apprch_plus_lifetime.
/// The public SDK key comes from RevenueCat.plist, which is gitignored. Without it, everyone is free.
@MainActor
final class PlusStore: ObservableObject {
    static let shared = PlusStore()
    static let entitlementId = "plus"

    @Published private(set) var isPlus = false
    @Published private(set) var packages: [Package] = []
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?

    private(set) var isConfigured = false
    private var updatesTask: Task<Void, Never>?

    struct Config {
        var apiKey: String?
        var termsURL: URL?
        var privacyURL: URL?
    }

    static let config: Config = {
        guard let url = Bundle.main.url(forResource: "RevenueCat", withExtension: "plist"),
              let dict = NSDictionary(contentsOf: url) as? [String: Any] else {
            return Config(apiKey: nil, termsURL: URL(string: "https://apprch.web.app/terms"), privacyURL: URL(string: "https://apprch.web.app/privacy"))
        }
        let key = (dict["APIKey"] as? String).flatMap { $0.contains("YOUR_") || $0.isEmpty ? nil : $0 }
        return Config(
            apiKey: key,
            termsURL: (dict["TermsURL"] as? String).flatMap(URL.init(string:)),
            privacyURL: (dict["PrivacyURL"] as? String).flatMap(URL.init(string:))
        )
    }()

    /// Call once signed in. The Firebase uid is the RevenueCat app user id, so Plus follows the account.
    func start(uid: String) {
        guard let key = Self.config.apiKey else { return }
        if !isConfigured {
            Purchases.logLevel = .warn
            Purchases.configure(withAPIKey: key, appUserID: uid)
            isConfigured = true
            updatesTask = Task { [weak self] in
                for await info in Purchases.shared.customerInfoStream {
                    self?.apply(info)
                }
            }
        } else {
            Task {
                if let (info, _) = try? await Purchases.shared.logIn(uid) { apply(info) }
            }
        }
        Task { await refresh() }
    }

    func signedOut() {
        isPlus = false
        guard isConfigured else { return }
        Task { _ = try? await Purchases.shared.logOut() }
    }

    func refresh() async {
        guard isConfigured else { return }
        isLoading = true
        if let info = try? await Purchases.shared.customerInfo() { apply(info) }
        if let offerings = try? await Purchases.shared.offerings() {
            packages = (offerings.current?.availablePackages ?? []).sorted { $0.sortRank < $1.sortRank }
        }
        isLoading = false
    }

    func purchase(_ package: Package) async {
        guard isConfigured else { return }
        isLoading = true
        do {
            let result = try await Purchases.shared.purchase(package: package)
            if !result.userCancelled { apply(result.customerInfo) }
        } catch {
            errorMessage = "Couldn’t finish the purchase. You haven’t been charged."
        }
        isLoading = false
    }

    func restore() async {
        guard isConfigured else {
            errorMessage = "Purchases aren’t set up in this build yet."
            return
        }
        isLoading = true
        do {
            let info = try await Purchases.shared.restorePurchases()
            apply(info)
            if !isPlus { errorMessage = "No Apprch Plus purchase found for this Apple ID." }
        } catch {
            errorMessage = "Couldn’t restore purchases. Try again."
        }
        isLoading = false
    }

    private func apply(_ info: CustomerInfo) {
        isPlus = info.entitlements[Self.entitlementId]?.isActive == true
    }
}

extension Package {
    fileprivate var sortRank: Int {
        switch packageType {
        case .annual: return 0
        case .monthly: return 1
        case .lifetime: return 2
        default: return 3
        }
    }

    var periodLabel: String {
        switch packageType {
        case .annual: return "Yearly"
        case .monthly: return "Monthly"
        case .lifetime: return "Lifetime"
        default: return storeProduct.localizedTitle
        }
    }

    var priceLabel: String {
        switch packageType {
        case .annual: return "\(storeProduct.localizedPriceString) / year"
        case .monthly: return "\(storeProduct.localizedPriceString) / month"
        case .lifetime: return "\(storeProduct.localizedPriceString) once"
        default: return storeProduct.localizedPriceString
        }
    }

    /// "14-day free trial" when the store has an intro offer set up.
    var trialLabel: String? {
        guard let intro = storeProduct.introductoryDiscount, intro.paymentMode == .freeTrial else { return nil }
        let period = intro.subscriptionPeriod
        switch period.unit {
        case .day: return "\(period.value)-day free trial"
        case .week: return "\(period.value * 7)-day free trial"
        case .month: return period.value == 1 ? "1-month free trial" : "\(period.value)-month free trial"
        default: return "Free trial"
        }
    }
}
