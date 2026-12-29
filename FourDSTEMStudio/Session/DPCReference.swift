//
//  DPCReference.swift
//  Role: what a DPC run measured the shifts of the beam about, as the run records it and a replay reads it back (#626).
//

import Foundation

package enum DPCReference: Equatable, Sendable {
    /// The origin fitted at every scan position.
    case fittedOrigins
    /// One point for all positions, in detector pixels of the run's view: another point shifts every value by a constant. Runs of
    /// 5.6.0 and older say only that it was one point.
    case point(Point)

    package struct Point: Equatable, Sendable {
        package let x: Float, y: Float

        // Explicit so the memberwise initializer is `package` (synthesized ones are internal).
        package init(x: Float, y: Float) {
            self.x = x
            self.y = y
        }
    }

    // The words of the record; 5.6.0 and older read these two alone.
    static let fittedOriginsName = "calibrated origins", pointName = "global center"
    package static let pointKeys: Set<String> = ["origin_x_px", "origin_y_px"]

    package var point: Point? {
        if case .point(let point) = self { point } else { nil }
    }

    package var replayParameters: [String: String] {
        switch self {
        case .fittedOrigins: ["origin_reference": Self.fittedOriginsName]
        case .point(let point):
            ["origin_reference": Self.pointName, "origin_x_px": String(point.x), "origin_y_px": String(point.y)]
        }
    }

    /// What a picture of the map keeps of it; nothing with fitted origins, which its calibration keys name.
    package var productProvenance: [String: String] {
        guard let point else { return [:] }
        return ["dpc_origin_x_px": String(point.x), "dpc_origin_y_px": String(point.y)]
    }

    /// For a sentence.
    package var phrase: String {
        switch self {
        case .fittedOrigins: "measured about the fitted origins"
        case .point(let point): "measured about the point x \(Self.text(point.x)), y \(Self.text(point.y)) px"
        }
    }

    private static func text(_ value: Float) -> String { Double(value).formatted(.number.precision(.fractionLength(1))) }
}
