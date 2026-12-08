import SwiftUI
import OBD2Kit

struct ContentView: View {
    @State private var entitlements = EntitlementManager()
    @State private var showingUnlock = false

    /// Days left while on the free trial; nil once purchased (hides the banner).
    private var trialDaysLeft: Int? {
        if case .trial(let daysLeft) = entitlements.status { return daysLeft }
        return nil
    }

    var body: some View {
        Group {
            switch entitlements.status {
            case .loading:
                Color.clear
            case .trial, .purchased:
                // One branch for both, so buying mid-trial keeps the dashboard (and its
                // Bluetooth connection) alive instead of rebuilding it.
                ProportionalDashboardView(trialDaysLeft: trialDaysLeft) { showingUnlock = true }
            case .expired:
                PaywallView()
            }
        }
        .environment(entitlements)
        .sheet(isPresented: $showingUnlock) {
            PaywallView(onClose: { showingUnlock = false })
                .environment(entitlements)
        }
        .onChange(of: entitlements.status) { _, newStatus in
            if newStatus == .purchased { showingUnlock = false }
        }
        .task { await entitlements.refresh() }
    }
}

struct ProportionalDashboardView: View {
    @State private var connectionManager = OBD2ConnectionManager(isPreviewMock: false)

    /// Days left in the free trial; nil once purchased (hides the trial banner).
    var trialDaysLeft: Int?
    var onUnlockTap: () -> Void = {}

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        GeometryReader { geometry in
            if horizontalSizeClass == .compact && verticalSizeClass == .regular {
                iPhonePortraitLayout(geometry: geometry)
            } else {
                landscapeLayout(geometry: geometry)
            }
        }
        .environment(connectionManager)
    }

    // MARK: - iPhone Portrait
    private func iPhonePortraitLayout(geometry: GeometryProxy) -> some View {
        let sp: CGFloat = 16
        return ScrollView(.vertical, showsIndicators: false) {
            MCUDashboardCardView()
                .frame(height: max(geometry.size.height * 0.82, 520))
                .padding([.horizontal, .top], sp)
            trialBanner
                .padding(.horizontal, sp)
                .padding(.top, 8)
            #if DEBUG
            if !connectionManager.isPreviewMock {
                busLog
                    .padding(.horizontal, sp)
                    .padding(.top, 8)
            }
            #endif
        }
        .background(Color("Shadow Background"))
    }

    // MARK: - iPad + iPhone Landscape
    private func landscapeLayout(geometry: GeometryProxy) -> some View {
        let sp: CGFloat = 12
        let cardH = max(geometry.size.height - sp * 2, 280)
        let totalWidth = geometry.size.width - sp * 2

        return ScrollView(.vertical, showsIndicators: false) {
            MCUDashboardCardView()
                .frame(width: totalWidth, height: cardH)
                .padding(sp)

            trialBanner
                .padding(.horizontal, sp)
                .padding(.bottom, sp)
            #if DEBUG
            if !connectionManager.isPreviewMock {
                busLog
                    .padding(.horizontal, sp)
            }
            #endif
        }
        .background(Color("Shadow Background"))
    }

    // MARK: - Trial banner
    // Sits below the card (where the debug bus log goes) so it never takes space from the card.
    @ViewBuilder private var trialBanner: some View {
        if let trialDaysLeft {
            TrialBanner(daysLeft: trialDaysLeft, action: onUnlockTap)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    // MARK: - Bus console log
    private var busLog: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Bus Active Line Traces")
                .font(.caption2)
                .foregroundColor(.secondary)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(0..<connectionManager.receivedLogs.count, id: \.self) { index in
                            Text(connectionManager.receivedLogs[index])
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundColor(.green)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(index)
                        }
                    }
                    .padding(6)
                }
                .frame(height: 80)
                .background(Color.black)
                .cornerRadius(6)
                .onChange(of: connectionManager.receivedLogs.count) { _, newValue in
                    if newValue > 0 { withAnimation { proxy.scrollTo(newValue - 1) } }
                }
            }
        }
    }
}

#Preview("iPad Landscape") {
    ProportionalDashboardView()
        .environment(OBD2ConnectionManager(isPreviewMock: true))
}

#Preview("iPhone Portrait") {
    ProportionalDashboardView()
        .environment(OBD2ConnectionManager(isPreviewMock: true))
}
