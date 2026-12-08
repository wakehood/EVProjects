import Foundation
import StoreKit

/// Tracks the 30-day free trial and the one-time "full unlock" in-app purchase.
@MainActor
@Observable
final class EntitlementManager {
    enum Status: Equatable {
        case loading
        case trial(daysLeft: Int)
        case expired
        case purchased
    }

    /// Non-consumable product ID. Must match the product created in App Store Connect.
    static let unlockProductID = "com.evdisplay.fullunlock"
    static let trialLengthDays = 30

    private(set) var status: Status = .loading
    private(set) var product: Product?
    private(set) var isPurchasing = false
    private(set) var errorMessage: String?

    @ObservationIgnored private var updatesTask: Task<Void, Never>?

    init() {
        // Pick up purchases completed outside the paywall (Ask to Buy, other devices, refunds).
        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                if case .verified(let transaction) = update {
                    await transaction.finish()
                }
                await self?.refresh()
            }
        }
    }

    deinit { updatesTask?.cancel() }

    /// Recomputes status from the StoreKit entitlement and the Keychain trial start date.
    func refresh() async {
        #if DEBUG
        applyDebugTrialOverrides()
        #endif

        if await hasUnlockEntitlement() {
            status = .purchased
            return
        }

        let start: Date
        if let stored = TrialKeychain.readStartDate() {
            start = stored
        } else {
            start = Date()
            TrialKeychain.saveStartDate(start)
        }

        let elapsedDays = Calendar.current.dateComponents([.day], from: start, to: Date()).day ?? 0
        let daysLeft = Self.trialLengthDays - elapsedDays
        status = daysLeft > 0 ? .trial(daysLeft: daysLeft) : .expired
    }

    func loadProduct() async {
        guard product == nil else { return }
        do {
            product = try await Product.products(for: [Self.unlockProductID]).first
            if product == nil { errorMessage = "The purchase is not available right now." }
        } catch {
            errorMessage = "Could not reach the App Store. Check your connection and try again."
        }
    }

    func purchase() async {
        guard let product else { return }
        isPurchasing = true
        errorMessage = nil
        defer { isPurchasing = false }

        do {
            switch try await product.purchase() {
            case .success(let verification):
                if case .verified(let transaction) = verification {
                    await transaction.finish()
                    // A verified purchase result is proof of payment. Trust it directly rather than
                    // re-querying currentEntitlements, which can briefly lag behind the purchase.
                    if transaction.productID == Self.unlockProductID, transaction.revocationDate == nil {
                        status = .purchased
                    }
                } else {
                    errorMessage = "The purchase could not be verified."
                }
            case .pending, .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            errorMessage = "The purchase failed. Please try again."
        }
    }

    /// Re-syncs with the App Store for customers who already bought on another device or reinstalled.
    func restorePurchases() async {
        errorMessage = nil
        do {
            try await AppStore.sync()
            await refresh()
            if status != .purchased { errorMessage = "No previous purchase was found." }
        } catch {
            errorMessage = "Could not restore purchases. Please try again."
        }
    }

    #if DEBUG
    /// Test hooks, set as launch arguments in the Xcode scheme (Run, Arguments):
    ///   -ResetTrial 1         deletes the saved start date so the trial starts fresh
    ///   -TrialStartDaysAgo N  rewrites the start date to N days ago
    /// Launch arguments are not saved, so removing the argument returns to normal behaviour.
    private func applyDebugTrialOverrides() {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "ResetTrial") {
            TrialKeychain.deleteStartDate()
        }
        // Launch arguments arrive as strings, so read with integer(forKey:), which converts them.
        if defaults.object(forKey: "TrialStartDaysAgo") != nil,
           let start = Calendar.current.date(byAdding: .day, value: -defaults.integer(forKey: "TrialStartDaysAgo"), to: Date()) {
            TrialKeychain.deleteStartDate()
            TrialKeychain.saveStartDate(start)
        }
    }
    #endif

    private func hasUnlockEntitlement() async -> Bool {
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.productID == Self.unlockProductID,
               transaction.revocationDate == nil {
                return true
            }
        }

        // currentEntitlements can come back empty even when the purchase exists (seen on device in
        // the Xcode test environment). For a one-time unlock, the latest transaction for the product,
        // if it has not been revoked, also means the customer owns it.
        if let latest = await Transaction.latest(for: Self.unlockProductID),
           case .verified(let transaction) = latest,
           transaction.revocationDate == nil {
            return true
        }
        return false
    }
}
