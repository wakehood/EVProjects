//
//  HealthDashboardCardView.swift
//  EvDisplay
//
//  Created by Sylvia Wake-Hood on 7/27/26.
//

import SwiftUI
import OBD2Kit

struct HealthDashboardCardView: View {
    @Environment(\.dismiss) var dismiss

    @Environment(OBD2ConnectionManager.self) private var environmentManager: OBD2ConnectionManager?
    @State private var localPreviewSource = OBD2ConnectionManager(isPreviewMock: true)
    
    private var manager: OBD2ConnectionManager {
        environmentManager ?? localPreviewSource
    }
    
    private var activeAlerts: [String] {
        var alerts: [String] = []
        if manager.alertGroundFault == 1 { alerts.append("Ground Fault") }
        if manager.alertHardware == 1 { alerts.append("Hardware Fault") }
        if manager.alertCCensus == 1 { alerts.append("Cell Census Fault") }
        if manager.alertTCensus == 1 { alerts.append("Thermistor Census Fault") }
        if manager.alertHVC == 1 { alerts.append("High Voltage Cutoff") }
        if manager.alertLVC == 1 { alerts.append("Low Voltage Cutoff") }
        if manager.alertHiTemp == 1 { alerts.append("High Temperature") }
        if manager.alertLoTemp == 1 { alerts.append("Low Temperature") }
        if manager.alertNotLocked == 1 { alerts.append("Config Not Locked") }
        return alerts
    }
    
    private var healthColor: Color {
        activeAlerts.isEmpty ? Color("Primary Green") : .red
    }
    
    private var alertItems: [(label: String, isActive: Bool, setMessage: String, clearMessage: String)] {
        [
            ("Ground Fault",
             manager.alertGroundFault == 1,
             "Ground Fault has been detected.",
             "No Ground Fault detected."),
            ("Hardware Fault",
             manager.alertHardware == 1,
             "LTC diagnostic failure.",
             "LTC diagnostics passed."),
            ("Cell Census Fault",
             manager.alertCCensus == 1,
             "Cell Census failure. Missing cells detected.",
             "Cell Census passed."),
            ("Thermistor Census Fault",
             manager.alertTCensus == 1,
             "Thermistor Census failure. Expected thermistor is not detected.",
             "Thermistor Census passed."),
            ("High Voltage Cutoff",
             manager.alertHVC == 1,
             "Cell voltage has exceeded High Voltage Cutoff (HVC).",
             "All cell voltages are below High Voltage Cutoff."),
            ("Low Voltage Cutoff",
             manager.alertLVC == 1,
             "Cell voltage is below Low Voltage Cutoff (LVC).",
             "All cell voltages are above Low Voltage Cutoff."),
            ("High Temperature",
             manager.alertHiTemp == 1,
             "Thermistor temperature reading has exceeded maximum temperature threshold.",
             "All thermistor readings are below maximum temperature threshold."),
            ("Low Temperature",
             manager.alertLoTemp == 1,
             "Thermistor temperature reading is below minimum temperature threshold.",
             "All thermistor readings are above minimum temperature threshold."),
            ("Config Not Locked",
             manager.alertNotLocked == 1,
             "Discovered cells are not locked.",
             "All detected cells are configured and locked."),
        ]
    }
    
    var body: some View {
        BaseDashboardCard(title: "Health", themeColor: healthColor) {
            // Scrolls so the larger text never clips in the medium sheet detent.
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(activeAlerts.isEmpty ? "No Active Alerts" : "Active Alerts")
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .foregroundColor(healthColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)

                        Spacer()

                        Text("\(activeAlerts.count)/\(alertItems.count)")
                            .font(.system(size: 20, weight: .bold, design: .monospaced))
                            .foregroundColor(.primary)
                    }

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                        ForEach(alertItems, id: \.label) { item in
                            HealthAlertFlagView(label: item.label, isActive: item.isActive,
                                                setMessage: item.setMessage, clearMessage: item.clearMessage)
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 12)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button(action: { dismiss()}) {
                Image(systemName: "xmark")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.secondary)
                    .padding(12)
            }
        }
    }
}

private struct HealthAlertFlagView: View {
    let label: String
    let isActive: Bool
    let setMessage: String
    let clearMessage: String

    @State private var showingExplanation = false

    private var message: String { isActive ? setMessage : clearMessage }

    private var color: Color {
        isActive ? .red : Color("Primary Green")
    }

    var body: some View {
        Button {
            showingExplanation = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isActive ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(color)

                Text(label)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundColor(.primary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
            .background(color.opacity(0.08))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(color.opacity(isActive ? 0.5 : 0.25), lineWidth: 1)
            )
            .cornerRadius(8)
        }
        .buttonStyle(.plain)
        .alert(label, isPresented: $showingExplanation) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message)
        }
    }
}

#Preview() {
    HealthDashboardCardView()
        .environment(OBD2ConnectionManager(isPreviewMock: true))
        .frame(width: 400, height: 420)
        .padding()
}
