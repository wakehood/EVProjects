//
//  MCUDashboardCardView.swift
//  EvDisplay
//
//  Created by Sylvia Wake-Hood on 8/2/26.
//

import SwiftUI
import OBD2Kit

struct MCUDashboardCardView: View {
    @Environment(OBD2ConnectionManager.self) private var manager: OBD2ConnectionManager
    @Environment(\.horizontalSizeClass) private var hSizeClass
    @Environment(\.verticalSizeClass) private var vSizeClass
    @State private var showingHealth = false
    @State private var showingFirmwareAlert = false
    @State private var showingAdapterAlert = false
    @State private var showingInfo = false
    @State private var longPressJustFired = false

    // iPad has regular in both axes; iPhone Pro Max landscape is regular/compact
    private var isIPad: Bool { hSizeClass == .regular && vSizeClass == .regular }

    private var infoButton: some View {
        Image(systemName: "info.circle")
            .font(.system(size: isIPad ? 20 : 16))
            .foregroundColor(.secondary)
            .onTapGesture {
                guard !longPressJustFired else { longPressJustFired = false; return }
                showingInfo = true
            }
            .onLongPressGesture(minimumDuration: 3.0) {
                longPressJustFired = true
                manager.activateDemoMode()
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(600))
                    longPressJustFired = false
                }
            }
    }

    private let scaleThresholds: [Double] = [0, 2, 5, 10, 20, 50, 100, 200, 500]

    // Height needed below the semicircle's centre line for the SOC value text.
    private var socGaugeExtra: CGFloat { isIPad ? 84 : 62 }

    /// The SOC arc only draws in the top half of its square frame, so the frame is trimmed to the
    /// visible part (arc + value text) instead of reserving empty space below it.
    private func socGauge(size: CGFloat) -> some View {
        Gauge(value: Double(manager.rawSOCPercentage), in: 0...100) {
            Text("Charge")
        } currentValueLabel: {
            Text.valueUnit("\(manager.rawSOCPercentage)", "%")
        }
        // Value text scales down with small gauges so "100%" never truncates or touches the limit labels.
        .gaugeStyle(AdaptiveSemicircleSoCStyle(valueFontSize: min(isIPad ? 64 : 44, size * 0.26),
                                               limitFontSize: isIPad ? 18 : 13))
        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: manager.rawSOCPercentage)
        .frame(width: size, height: size)
        .frame(width: size, height: min(size, size / 2 + socGaugeExtra), alignment: .top)
    }

    private var packValueSize: CGFloat { isIPad ? 28 : 32 }
    private var packUnitFont: Font {
        .system(size: packValueSize * GaugeMetrics.unitScale, weight: .bold, design: .monospaced)
    }

    private var packReadout: some View {
        HStack(spacing: isIPad ? 40 : 28) {
            Text.valueUnit(String(format: "%.1f", manager.rawPackVoltage), "V", thinSpace: true, unitFont: packUnitFont)
            Text.valueUnit(String(format: "%.1f", manager.smoothedPackCurrent), "A", thinSpace: true, unitFont: packUnitFont)
        }
        .font(.system(size: packValueSize, weight: .bold, design: .monospaced))
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    /// iPad stacks the "Pack" header over the readout; iPhone puts them on one line to save height.
    private var packLayout: AnyLayout {
        isIPad ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
               : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
    }

    private var anyAlert: Bool {
        manager.alertGroundFault == 1 || manager.alertHardware == 1 ||
        manager.alertCCensus == 1    || manager.alertTCensus == 1   ||
        manager.alertHVC == 1        || manager.alertLVC == 1       ||
        manager.alertHiTemp == 1     || manager.alertLoTemp == 1    ||
        manager.alertNotLocked == 1
    }

    var body: some View {
        let powerKW = manager.smoothedPowerKW
        let isCharging = powerKW >= 0
        let powerColor: Color = isCharging ? Color("Primary Green") : .red
        let normalizedPower = calculateLogProgress(for: abs(powerKW))

        BaseDashboardCard(themeColor: Color("Deep Contrast Teal"), outlineOpacity: 0.9, outlineWidth: 2.0) {
            GeometryReader { geo in
                if geo.size.width > geo.size.height {
                    landscapeLayout(geo: geo, powerKW: powerKW, isCharging: isCharging,
                                    powerColor: powerColor, normalizedPower: normalizedPower)
                } else {
                    portraitLayout(geo: geo, powerKW: powerKW, isCharging: isCharging,
                                   powerColor: powerColor, normalizedPower: normalizedPower)
                }
            }
            .padding(8)
        }
        .sheet(isPresented: $showingHealth) {
            HealthDashboardCardView()
                .environment(manager)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showingInfo) {
            AppInfoSheet(manager: manager)
                .presentationDetents([.medium])
        }
        .alert("Firmware Update Recommended", isPresented: $showingFirmwareAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("MCU firmware \(manager.mcuVersion) is below the recommended version \(MCUConstants.minimumFirmwareString). The app will work, but updating the MCU firmware gives faster, more consistent readings.")
        }
        .alert("Bluetooth Adapter Limitation", isPresented: $showingAdapterAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Your Bluetooth adapter is not passing multi-frame data, so the app has switched to single-request polling. Readings will update more slowly. Unplugging and reconnecting the adapter may help; if not, try a different adapter.")
        }
        .onChange(of: manager.hasReceivedStatus) { _, received in
            if received && manager.firmwareTooOld {
                showingFirmwareAlert = true
            }
        }
        .onChange(of: manager.multiFrameFallbackActive) { _, active in
            if active {
                showingAdapterAlert = true
            }
        }
    }

    // MARK: - Landscape
    //
    // Two rows:
    //   Top (expands):  Left = SOC + kWh  |  Right = Power (top) / Temp (bottom)
    //   Bottom (fixed): Left = Status + Alert  |  Right = Cells gauge
    @ViewBuilder
    private func landscapeLayout(
        geo: GeometryProxy,
        powerKW: Double,
        isCharging: Bool,
        powerColor: Color,
        normalizedPower: Double
    ) -> some View {
        let bottomH:  CGFloat = isIPad ? 130 : 100
        let topH      = geo.size.height - bottomH
        // Left column: 24 padding + ~64 for the Energy header and kWh; the gauge gets the rest.
        let gaugeSize = max(60, min(geo.size.width * 0.42,
                                    isIPad ? GaugeMetrics.socGaugeMaxIPad : GaugeMetrics.socGaugeMaxPhone,
                                    (topH - 88 - socGaugeExtra) * 2))
        // Right column: the Pack row plus Power header/padding come first; the bar gets what remains.
        let packBlockH: CGFloat = isIPad ? 110 : 75
        let barHeight = max(40, min(topH - packBlockH - 57, isIPad ? 460.0 : 120.0))
        let tempH     = min(topH * 0.82, isIPad ? 340.0 : 90.0)
        let tempW: CGFloat = isIPad ? 72.0 : 40.0

        VStack(spacing: 0) {

            // ── Top row ──
            HStack(alignment: .top, spacing: 0) {

                // Left half: SOC gauge + available energy
                VStack(spacing: 0) {
                    Text("Energy")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 4)
                    Text.valueUnit(String(format: "%.1f", manager.rawAvailableEnergyKwh), " kWh")
                        .font(.system(size: isIPad ? 26 : 24, weight: .bold, design: .monospaced))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 20)
                        .padding(.bottom, 8)
                    Spacer(minLength: 0)
                    socGauge(size: gaugeSize)
                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider()

                // Right half: Power (left) | Temperature (right)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 0) {
                        
                        // Power sub-section: bar + kW (top), Pack V / Current (bottom)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Power")
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .foregroundColor(.secondary)
                                .padding(.bottom, 8)
                            Spacer(minLength: 0)
                            HStack(alignment: .center, spacing: 12) {
                                PowerBarView(
                                    normalizedPower: normalizedPower,
                                    powerColor: powerColor,
                                    thresholds: scaleThresholds,
                                    barHeight: barHeight,
                                    barWidth: isIPad ? 22 : 16,
                                    labelFontSize: isIPad ? 16 : 12
                                )
                                Text.valueUnit(String(format: "%5.1f", abs(powerKW)), " kW", valueColor: powerColor)
                                    .font(.system(size: isIPad ? 28 : 32, design: .monospaced))
                                    .fontWeight(.black)
                                    .foregroundColor(powerColor)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.6)
                                    .contentTransition(.numericText())
                                    .animation(.easeInOut(duration: 0.3), value: powerKW)
                            }
                             Spacer(minLength: 0)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        Divider()

                        // Temperature sub-section
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Temp")
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .foregroundColor(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                            Spacer(minLength: 0)
                            TemperatureGaugeView(temp1: manager.rawMcuLowTemp, temp2: manager.rawMcuHighTemp)
                                .frame(width: tempW, height: tempH)
                                .frame(maxWidth: .infinity, alignment: .center)
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    Divider()
                        .padding(.vertical, 6)
                    
                    packLayout {
                        Text("Pack")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundColor(.secondary)

                        packReadout
                            .padding(.leading, isIPad ? 20 : 0)
                            .padding(.top, isIPad ? 4 : 0)
                            .padding(.bottom, isIPad ? 20 : 4)
                     
                        
                    }
                    .padding(.top, 4)
                    .padding(.leading, 12)
                    .padding(.bottom, 12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            // ── Bottom row (fixed height) ──
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Status")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundColor(.secondary)
                    Spacer(minLength: 0)
                // Left half: connection status + alert button
                    HStack(alignment: .center, spacing: 16) {
                        Text(manager.connectionStatus)
                            .font(.system(size: isIPad ? 28 : 24, weight: .semibold, design: .rounded))
                            .foregroundColor(
                                manager.isConnected ? Color("Primary Green") :
                                    manager.connectionStatus == String(localized: "Bluetooth Off") ? .red : .orange
                            )
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.leading, 20)
                        
                        Spacer()

                        if manager.hasReceivedStatus {
                            Button {
                                showingHealth = true
                            } label: {
                                Image(systemName: anyAlert ? "exclamationmark.triangle.fill" : "checkmark.shield.fill")
                                    .font(.system(size: isIPad ? 36 : 24, weight: .semibold))
                                    .foregroundColor(anyAlert ? .red : Color("Primary Green"))
                            }
                            .buttonStyle(.plain)
                        }
                        if manager.scanTimedOut {
                            Button {
                                manager.retryScanning()
                            } label: {
                                Text("Retry")
                                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                                    .foregroundColor(.orange)
                            }
                            .buttonStyle(.plain)
                        }
                        infoButton
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                Divider()

                // Right half: cell voltage range
                VStack(alignment: .leading, spacing: 4) {
                    Text("Cells")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundColor(.secondary)
                    Spacer(minLength: 0)
                    CellVoltageRangeGaugeView(
                        cellMin:    manager.rawCellMin,
                        cellMax:    manager.rawCellMax,
                        lowCutoff:  manager.rawMcuLowVoltageCutoff,
                        highCutoff: manager.rawMcuHighVoltageCutoff
                    )
                    .frame(height: isIPad ? GaugeMetrics.cellGaugeHeightIPad : GaugeMetrics.cellGaugeHeight)
                    .padding(.horizontal, 20)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(.bottom, isIPad ? 20 : 10)
            .frame(height: bottomH)
        }
    }

    // MARK: - Portrait
    @ViewBuilder
    private func portraitLayout(
        geo: GeometryProxy,
        powerKW: Double,
        isCharging: Bool,
        powerColor: Color,
        normalizedPower: Double
    ) -> some View {
        // barHeight drives Power/Temp row height; gaugeSize fills whatever Energy space remains
        let barHeight: CGFloat = min(geo.size.height * 0.15, isIPad ? 200.0 : 110.0)
        let tempW: CGFloat = isIPad ? 72.0 : 46.0
        let maxGauge: CGFloat = isIPad ? GaugeMetrics.socGaugeMaxIPad : GaugeMetrics.socGaugeMaxPhone
        // Cap by available height so fixed sections (Power, Cells, Status) stay visible on small screens.
        // ~440 (iPad ~635) is the estimated height of everything except the gauge arc and value text.
        let stackedGaugeSize = (geo.size.height - (isIPad ? 635 : 440) - socGaugeExtra) * 2
        // Short phones (iPhone SE) can't fit the gauge under the Energy text, so put them side by side;
        // that frees the ~60 pt the Energy header and kWh row would otherwise take.
        let sideBySide = !isIPad && stackedGaugeSize < 150
        let gaugeSize = sideBySide
            ? max(60, min(geo.size.width * 0.5, maxGauge, (geo.size.height - 380 - socGaugeExtra) * 2))
            : max(60, min(geo.size.width * 0.80, maxGauge, stackedGaugeSize))

        VStack(spacing: isIPad ? 10 : 6) {

            // ── SOC gauge (prominent, centered) ──
            if sideBySide {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Energy")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundColor(.secondary)
                        Text.valueUnit(String(format: "%.1f", manager.rawAvailableEnergyKwh), " kWh")
                            .font(.system(size: 24, weight: .bold, design: .monospaced))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    socGauge(size: gaugeSize)
                        .padding(.trailing, 8)   // room for the "100%" limit label that overhangs the arc end
                }
                .frame(maxWidth: .infinity)
                .frame(maxHeight: .infinity)
                .padding(.horizontal, 12)
            } else {
                VStack(spacing: 6) {
                    Text("Energy")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text.valueUnit(String(format: "%.1f", manager.rawAvailableEnergyKwh), " kWh")
                        .font(.system(size: isIPad ? 26 : 24, weight: .bold, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 10)
                    if isIPad { Spacer(minLength: 0) }
                    socGauge(size: gaugeSize)
                    if isIPad { Spacer(minLength: 0) }
                }
                .frame(maxWidth: .infinity)
                .frame(maxHeight: .infinity)
                .padding(.horizontal, 12)
            }

            Divider()

            // ── Power | Temp  (top)  /  Pack  (bottom) ──
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 0) {

                    // Power column
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Power")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundColor(.secondary)
                        Spacer(minLength: 0)
                        HStack(alignment: .center, spacing: 8) {
                            PowerBarView(
                                normalizedPower: normalizedPower,
                                powerColor: powerColor,
                                thresholds: [0, 10, 100, 500],
                                barHeight: barHeight,
                                barWidth: isIPad ? 20 : 14,
                                labelFontSize: isIPad ? 16 : 12
                            )
                            Text.valueUnit(String(format: "%5.1f", abs(powerKW)), " kW", valueColor: powerColor)
                                .font(.system(size: isIPad ? 28 : 32, design: .monospaced))
                                .fontWeight(.black)
                                .foregroundColor(powerColor)
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                                .contentTransition(.numericText())
                                .animation(.easeInOut(duration: 0.3), value: powerKW)
                        }
                        .frame(maxWidth: .infinity, alignment: isIPad ? .center : .leading)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    Divider()

                    // Temp column
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Temp")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundColor(.secondary)
                        Spacer(minLength: 0)
                        TemperatureGaugeView(temp1: manager.rawMcuLowTemp, temp2: manager.rawMcuHighTemp)
                            .frame(width: tempW, height: barHeight)
                            .frame(maxWidth: .infinity, alignment: .center)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(height: isIPad ? max(geo.size.height * 0.25, barHeight + 80) : nil)

                Divider()
                    .padding(.vertical, 6)

                // Pack row
                packLayout {
                    Text("Pack")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundColor(.secondary)
                    packReadout
                        .padding(.leading, isIPad ? 8 : 0)
                }
                .padding(.bottom, 8)
            }
            .padding(.horizontal, 12)

            Divider()

            // ── Cell voltage range ──
            VStack(alignment: .leading, spacing: 6) {
                Text("Cells")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundColor(.secondary)
                CellVoltageRangeGaugeView(
                    cellMin:    manager.rawCellMin,
                    cellMax:    manager.rawCellMax,
                    lowCutoff:  manager.rawMcuLowVoltageCutoff,
                    highCutoff: manager.rawMcuHighVoltageCutoff
                )
                .frame(height: isIPad ? GaugeMetrics.cellGaugeHeightIPad : GaugeMetrics.cellGaugeHeight)
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)

            Divider()

            // ── Status ──
            VStack(alignment: .leading, spacing: 4) {
                Text("Status")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundColor(.secondary)
                HStack(alignment: .center, spacing: 16) {
                    Text(manager.connectionStatus)
                        .font(.system(size: isIPad ? 28 : 24, weight: .semibold, design: .rounded))
                        .foregroundColor(
                            manager.isConnected ? Color("Primary Green") :
                            manager.connectionStatus == String(localized: "Bluetooth Off") ? .red : .orange
                        )
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.leading, 8)
                    Spacer()
                    if manager.hasReceivedStatus {
                        Button {
                            showingHealth = true
                        } label: {
                            Image(systemName: anyAlert ? "exclamationmark.triangle.fill" : "checkmark.shield.fill")
                                .font(.system(size: isIPad ? 36 : 24, weight: .semibold))
                                .foregroundColor(anyAlert ? .red : Color("Primary Green"))
                        }
                        .buttonStyle(.plain)
                    }
                    if manager.scanTimedOut {
                        Button {
                            manager.retryScanning()
                        } label: {
                            Text("Retry")
                                .font(.system(size: 16, weight: .semibold, design: .rounded))
                                .foregroundColor(.orange)
                        }
                        .buttonStyle(.plain)
                    }
                    infoButton
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    private func calculateLogProgress(for value: Double) -> Double {
        guard value > scaleThresholds[0] else { return 0.0 }
        guard value < scaleThresholds.last! else { return 1.0 }
        let segmentWeight = 1.0 / Double(scaleThresholds.count - 1)
        for i in 0..<scaleThresholds.count - 1 {
            let lo = scaleThresholds[i], hi = scaleThresholds[i + 1]
            if value >= lo && value <= hi {
                let local = lo == 0
                    ? (value - lo) / (hi - lo)
                    : (log(value) - log(lo)) / (log(hi) - log(lo))
                return (Double(i) + local) * segmentWeight
            }
        }
        return 0.0
    }
}

// MARK: - Shared sub-views

private struct PowerBarView: View {
    let normalizedPower: Double
    let powerColor: Color
    let thresholds: [Double]
    let barHeight: CGFloat
    var barWidth: CGFloat = 26
    var labelFontSize: CGFloat = 12

    var body: some View {
        HStack(spacing: 5) {
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    Capsule()
                        .fill(Color.primary.opacity(0.06))
                        .frame(width: barWidth)
                    Capsule()
                        .fill(powerColor)
                        .frame(width: barWidth, height: geo.size.height * normalizedPower)
                        .shadow(color: powerColor.opacity(0.15), radius: 4)
                        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: normalizedPower)
                }
                .frame(maxWidth: barWidth)
            }
            .frame(width: barWidth, height: barHeight)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(thresholds.reversed(), id: \.self) { threshold in
                    Text("\(Int(threshold))")
                        .font(.system(size: labelFontSize, weight: .bold, design: .monospaced))
                        .foregroundColor(.secondary)
                        .frame(maxHeight: .infinity,
                               alignment: threshold == thresholds.last  ? .top
                                        : threshold == thresholds.first ? .bottom
                                        : .center)
                }
            }
            .frame(height: barHeight)
        }
    }
}

// MARK: - App Info Sheet

private struct AppInfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    let manager: OBD2ConnectionManager

    private var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
        return "\(v) (Build \(b))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("EvDisplay")
                .font(.title2.bold())
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 8)

            Divider()

            Group {
                infoRow(label: "App Version", value: appVersion)
                infoRow(label: "MCU Firmware", value: manager.mcuVersion == "--.--" ? "—" : manager.mcuVersion)
                infoRow(label: "Recommended Minimum", value: MCUConstants.minimumFirmwareString)
            }

            if manager.isDemoModeActive {
                Divider()
                Button {
                    manager.deactivateDemoMode()
                    dismiss()
                } label: {
                    Text("Exit Demo Mode")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.orange)
            }

            Spacer()
        }
        .padding()
        .preferredColorScheme(.dark)
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.system(.body, design: .monospaced))
        }
    }
}

// MARK: - Previews

#Preview("Landscape – iPad") {
    MCUDashboardCardView()
        .environment(OBD2ConnectionManager(isPreviewMock: true))
        .frame(width: 1000, height: 720)
        .padding()
        .background(Color("Shadow Background"))
}

#Preview("Portrait – iPad") {
    MCUDashboardCardView()
        .environment(OBD2ConnectionManager(isPreviewMock: true))
        .environment(\.horizontalSizeClass, .regular)
        .environment(\.verticalSizeClass, .regular)
        .frame(width: 800, height: 1100)
        .padding()
        .background(Color("Shadow Background"))
}

#Preview("Portrait – iPhone") {
    MCUDashboardCardView()
        .environment(OBD2ConnectionManager(isPreviewMock: true))
        .frame(width: 390, height: 660)
        .padding()
        .background(Color("Shadow Background"))
}

#Preview("Portrait – iPhone SE") {
    MCUDashboardCardView()
        .environment(OBD2ConnectionManager(isPreviewMock: true))
        .environment(\.horizontalSizeClass, .compact)
        .environment(\.verticalSizeClass, .regular)
        .frame(width: 343, height: 531)
        .padding()
        .background(Color("Shadow Background"))
}

// Card sizes as hosted by ContentView on physical devices.
#Preview("Portrait – iPhone 17 Pro") {
    MCUDashboardCardView()
        .environment(OBD2ConnectionManager(isPreviewMock: true))
        .environment(\.horizontalSizeClass, .compact)
        .environment(\.verticalSizeClass, .regular)
        .frame(width: 370, height: 625)
        .background(Color("Shadow Background"))
}

#Preview("Landscape – iPhone 17 Pro") {
    MCUDashboardCardView()
        .environment(OBD2ConnectionManager(isPreviewMock: true))
        .environment(\.horizontalSizeClass, .compact)
        .environment(\.verticalSizeClass, .compact)
        .frame(width: 726, height: 357)
        .background(Color("Shadow Background"))
}

#Preview("Landscape – iPad 8th gen") {
    MCUDashboardCardView()
        .environment(OBD2ConnectionManager(isPreviewMock: true))
        .environment(\.horizontalSizeClass, .regular)
        .environment(\.verticalSizeClass, .regular)
        .frame(width: 1056, height: 742)
        .background(Color("Shadow Background"))
}

#Preview("Portrait – iPad 8th gen") {
    MCUDashboardCardView()
        .environment(OBD2ConnectionManager(isPreviewMock: true))
        .environment(\.horizontalSizeClass, .regular)
        .environment(\.verticalSizeClass, .regular)
        .frame(width: 786, height: 1012)
        .background(Color("Shadow Background"))
}

#Preview("Landscape – iPhone SE") {
    MCUDashboardCardView()
        .environment(OBD2ConnectionManager(isPreviewMock: true))
        .environment(\.horizontalSizeClass, .compact)
        .environment(\.verticalSizeClass, .compact)
        .frame(width: 643, height: 351)
        .padding()
        .background(Color("Shadow Background"))
}
