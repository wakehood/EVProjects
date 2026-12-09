//
//  GaugeMetrics.swift
//  EvDisplay
//
//  Created by Sylvia Wake-Hood on 8/6/26.
//

import CoreGraphics
import SwiftUI

extension Text {
    /// Dashboard convention: the value in `valueColor` (white by default), its unit always in gray.
    /// `thinSpace` puts a thin space between value and unit (value-space-unit) where a full space is too wide.
    /// `unitFont` renders the unit (and its thin space) in its own, usually smaller, font.
    static func valueUnit(_ value: String, _ unit: String, valueColor: Color = .primary,
                          thinSpace: Bool = false, unitFont: Font? = nil) -> Text {
        var v = AttributedString(value)
        v.foregroundColor = valueColor
        var u = AttributedString(thinSpace ? "\u{2009}" + unit : unit)
        u.foregroundColor = Color.secondary
        if let unitFont { u.font = unitFont }
        return Text(v + u)
    }
}

/// Single source of truth for all dashboard gauge frame dimensions.
/// Change values here to resize consistently across the whole UI.
enum GaugeMetrics {

    /// V and A unit size relative to their value (0.80–0.90); keeps the unit and its thin space compact.
    static let unitScale: CGFloat = 0.85

    // MARK: - Stroke / bar thickness shared by all gauges
    /// Change this one value to scale arc width on SOC/motor gauges and bar height on the cell voltage gauge.
    static let gaugeStrokeWidth: CGFloat = 16
    /// Exact height needed for CellVoltageRangeGaugeView (label 16 + gap 4 + bar + gap 4 + cutoff 15).
    static let cellGaugeHeight: CGFloat = 16 + 4 + gaugeStrokeWidth + 4 + 15
    /// iPad variant — larger fonts need more vertical room (label 22 + gap 6 + bar + gap 6 + cutoff 20).
    static let cellGaugeHeightIPad: CGFloat = 22 + 6 + gaugeStrokeWidth + 6 + 20

    // MARK: - Accent / side gauges (thermometer, cell voltage bar)
    static let thermometerWidth:      CGFloat = 52
    static let thermometerHeight:     CGFloat = 72
    static let thermometerWidthIPad:  CGFloat = 72
    static let thermometerHeightIPad: CGFloat = 100

    // MARK: - SOC semicircle gauge (MCU card)
    static let socGaugeMaxPhone: CGFloat = 210
    static let socGaugeMaxIPad:  CGFloat = 460
}
