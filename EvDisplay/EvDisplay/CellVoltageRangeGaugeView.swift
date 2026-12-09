//
//  CellVoltageRangeGaugeView.swift
//  EvDisplay
//
//  Created by Sylvia Wake-Hood on 8/6/26.
//

import SwiftUI

/// Horizontal linear gauge showing cell voltage spread within the MCU cutoff range.
///
/// Gradient: red (low cutoff) → orange → yellow → green → blue → cyan → white (high cutoff).
/// A white outlined rectangle spans from cellMin to cellMax, marking the current spread.
struct CellVoltageRangeGaugeView: View {
    var cellMin: Double
    var cellMax: Double
    var lowCutoff: Double
    var highCutoff: Double

    @Environment(\.horizontalSizeClass) private var hSizeClass
    @Environment(\.verticalSizeClass) private var vSizeClass
    private var isIPad: Bool { hSizeClass == .regular && vSizeClass == .regular }

    private var minMaxSize: CGFloat { isIPad ? 18 : 13 }
    private var cutoffSize: CGFloat { isIPad ? 16 : 12 }
    private var minMaxUnitFont: Font {
        .system(size: minMaxSize * GaugeMetrics.unitScale, weight: .bold, design: .monospaced)
    }
    private var cutoffUnitFont: Font {
        .system(size: cutoffSize * GaugeMetrics.unitScale, design: .monospaced)
    }

    private func xFraction(_ voltage: Double) -> CGFloat {
        guard highCutoff > lowCutoff else { return 0 }
        let clamped = min(max(voltage, lowCutoff), highCutoff)
        return CGFloat((clamped - lowCutoff) / (highCutoff - lowCutoff))
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width

            let labelH: CGFloat  = isIPad ? 22 : 16
            let spacer: CGFloat  = isIPad ? 6 : 4
            let cutoffH: CGFloat = isIPad ? 20 : 15
            let barH: CGFloat    = GaugeMetrics.gaugeStrokeWidth
            let barTop = labelH + spacer
            let needleInset: CGFloat = 3

            let minX = xFraction(cellMin) * w
            let maxX = xFraction(cellMax) * w

                // ── Min/max voltage label positions (collision-aware) ──
                // Computed before the ZStack to avoid mutations inside a @ViewBuilder closure.
                let edgeGuard: CGFloat = isIPad ? 36 : 22
                let labelSepX: CGFloat = isIPad ? 84 : 58
                let (adjMinLX, adjMaxLX): (CGFloat, CGFloat) = {
                    var aMin = min(max(minX, edgeGuard), w - edgeGuard)
                    var aMax = min(max(maxX, edgeGuard), w - edgeGuard)
                    if aMax - aMin < labelSepX {
                        let mid = (aMin + aMax) / 2
                        aMin = mid - labelSepX / 2
                        aMax = mid + labelSepX / 2
                        if aMin < edgeGuard {
                            aMax += edgeGuard - aMin
                            aMin  = edgeGuard
                        }
                        if aMax > w - edgeGuard {
                            aMin -= aMax - (w - edgeGuard)
                            aMax  = w - edgeGuard
                            aMin  = max(aMin, edgeGuard)
                        }
                    }
                    return (aMin, aMax)
                }()

            ZStack(alignment: .topLeading) {

                // ── Gradient bar ──

                LinearGradient(
                    colors: [.red, .orange, .yellow, .green, .blue, .cyan, .white],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: w, height: barH)
                .clipShape(RoundedRectangle(cornerRadius: barH / 2))
                .position(x: w / 2, y: barTop + barH / 2)

                // ── White outlined rectangle from cellMin to cellMax ──
                Rectangle()
                    .fill(Color.white.opacity(0.70))
                    .overlay(Rectangle().stroke(Color.white, lineWidth: 2))
                    .frame(width: max(maxX - minX, 4), height: barH + needleInset * 2)
                    .position(x: (minX + maxX) / 2, y: barTop + barH / 2)

                Text.valueUnit(String(format: "%.2f", cellMin), "V", valueColor: .white,
                               thinSpace: true, unitFont: minMaxUnitFont)
                    .font(.system(size: minMaxSize, weight: .bold, design: .monospaced))
                    .position(x: adjMinLX, y: labelH / 2)

                Text.valueUnit(String(format: "%.2f", cellMax), "V", valueColor: .white,
                               thinSpace: true, unitFont: minMaxUnitFont)
                    .font(.system(size: minMaxSize, weight: .bold, design: .monospaced))
                    .position(x: adjMaxLX, y: labelH / 2)

                // ── Cutoff labels below bar (all gray) ──
                Text.valueUnit(String(format: "%.2f", lowCutoff), "V", valueColor: .secondary,
                               thinSpace: true, unitFont: cutoffUnitFont)
                    .font(.system(size: cutoffSize, design: .monospaced))
                    .position(x: edgeGuard, y: barTop + barH + spacer + cutoffH / 2)

                Text.valueUnit(String(format: "%.2f", highCutoff), "V", valueColor: .secondary,
                               thinSpace: true, unitFont: cutoffUnitFont)
                    .font(.system(size: cutoffSize, design: .monospaced))
                    .position(x: w - edgeGuard, y: barTop + barH + spacer + cutoffH / 2)
            }
            .animation(.easeInOut(duration: 0.5), value: cellMin)
            .animation(.easeInOut(duration: 0.5), value: cellMax)
        }
    }
}

#Preview {
    ZStack {
        Color(white: 0.10)
        VStack(spacing: 24) {
            VStack(spacing: 4) {
                Text("Normal").font(.caption2).foregroundStyle(.white)
                CellVoltageRangeGaugeView(
                    cellMin: 3.10, cellMax: 3.25,
                    lowCutoff: 2.40, highCutoff: 3.40
                )
                .frame(height: 60)
            }
            VStack(spacing: 4) {
                Text("Low").font(.caption2).foregroundStyle(.white)
                CellVoltageRangeGaugeView(
                    cellMin: 2.50, cellMax: 2.70,
                    lowCutoff: 2.40, highCutoff: 3.40
                )
                .frame(height: 60)
            }
            VStack(spacing: 4) {
                Text("High (near cutoff)").font(.caption2).foregroundStyle(.white)
                CellVoltageRangeGaugeView(
                    cellMin: 3.20, cellMax: 3.38,
                    lowCutoff: 2.40, highCutoff: 3.40
                )
                .frame(height: 60)
            }
        }
        .padding(24)
    }
}
