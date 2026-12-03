import SwiftUI

/// Thin strip shown during the free trial. Tapping it opens the unlock screen.
struct TrialBanner: View {
    let daysLeft: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(daysLeft == 1 ? "Free trial: 1 day left" : "Free trial: \(daysLeft) days left")
                Text("Unlock")
                    .bold()
                    .foregroundStyle(.tint)
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tint)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(Color(red: 0.04, green: 0.07, blue: 0.14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Free trial, \(daysLeft) days left. Unlock EV Display.")
    }
}
