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
                    await refresh()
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

    private func hasUnlockEntitlement() async -> Bool {
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.productID == Self.unlockProductID,
               transaction.revocationDate == nil {
                return true
            }
        }
        return false
    }
}
