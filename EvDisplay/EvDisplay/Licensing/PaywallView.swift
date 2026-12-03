import SwiftUI
import StoreKit

/// The unlock screen. Shown full-screen when the free trial has ended, and as a
/// dismissible sheet when the user chooses to buy during the trial.
struct PaywallView: View {
    @Environment(EntitlementManager.self) private var entitlements

    /// Set when presented as a sheet during the trial; shows a close button.
    var onClose: (() -> Void)?

    private var isTrialActive: Bool {
        if case .trial = entitlements.status { return true }
        return false
    }

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "bolt.car.fill")
                .font(.system(size: 56))
                .foregroundStyle(.tint)

            Text(isTrialActive ? "Unlock EV Display" : "Your free trial has ended")
                .font(.title2.bold())

            Text(isTrialActive
                 ? "You can use EV Display free until your trial ends. To keep using it after that, unlock it with a single purchase. There's no subscription and no repeat charge."
                 : "Thanks for trying EV Display for \(EntitlementManager.trialLengthDays) days. Unlock it once to keep using it, with no subscription.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            if let message = entitlements.errorMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            Button {
                Task { await entitlements.purchase() }
            } label: {
                Group {
                    if entitlements.isPurchasing {
                        ProgressView()
                    } else if let product = entitlements.product {
                        Text("Unlock for \(product.displayPrice)")
                    } else {
                        Text("Unlock")
                    }
                }
                .frame(maxWidth: 280)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(entitlements.product == nil || entitlements.isPurchasing)

            Button("Restore Purchase") {
                Task { await entitlements.restorePurchases() }
            }
            .disabled(entitlements.isPurchasing)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.04, green: 0.07, blue: 0.14))
        .overlay(alignment: .topTrailing) {
            if let onClose {
                Button("Close", systemImage: "xmark.circle.fill", action: onClose)
                    .labelStyle(.iconOnly)
                    .font(.title)
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
        .task { await entitlements.loadProduct() }
    }
}
