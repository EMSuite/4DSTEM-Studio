//
//  RotationCurveView.swift
//  The rotation calibration's objective over the angle. A flat curve, or one with several minima, is a calibration not to trust, and this
//  is where it shows.
//

import Charts
import ShellControls
import ShellLayout
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
#endif

struct RotationCurveView: View {
    let result: RotationCalibration.Result
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let curve = RotationCurve(result)
        if !curve.asIs.isEmpty || !curve.transposed.isEmpty {
            // One builder for each kind of mark: Xcode's compiler gives up on all of them in one expression.
            Chart {
                line(curve.transposed, name: "Transposed", ink: .background)
                line(curve.asIs, name: "As is", ink: .measured)
                minimum(curve)
            }
                .plotAxes(x: curve.x, y: curve.y, key: [PlotKeyEntry("As is", ink: .measured), PlotKeyEntry("Transposed", ink: .background)])
                .frame(height: LayoutPolicy.diagnosticPlotHeight)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Rotation calibration objective")
                .accessibilityValue("chosen angle \(curve.chosenText), \(result.transpose ? "transposed" : "untransposed") detector axes")
        }
    }

    @ChartContentBuilder
    private func line(_ points: [RotationCurve.Point], name: String, ink: PlotInk) -> some ChartContent {
        let strong = contrast == .increased
        ForEach(points, id: \.degrees) { point in
            LineMark(x: angle(point), y: objective(point), series: .value("Detector", name)).plotInk(ink, increasedContrast: strong)
        }
    }

    /// The angle the fit chose, with its number inside the plot, on the side with more room.
    @ChartContentBuilder
    private func minimum(_ curve: RotationCurve) -> some ChartContent {
        let strong = contrast == .increased
        if let chosen = curve.chosen {
            let side: AnnotationPosition = chosen.degrees > curve.middle ? .leading : .trailing
            RuleMark(x: angle(chosen))
                .plotInk(.model, increasedContrast: strong)
                .annotation(position: side, alignment: .top, spacing: 4) { number(curve.chosenText) }
            PointMark(x: angle(chosen), y: objective(chosen)).plotInk(.model).symbolSize(36)
        }
    }

    private func number(_ text: String) -> some View { Text(text).font(PlotLook.numberFont).foregroundStyle(.primary) }

    private func angle(_ point: RotationCurve.Point) -> PlottableValue<Double> { .value("Rotation", point.degrees) }
    private func objective(_ point: RotationCurve.Point) -> PlottableValue<Double> { .value("Mean |curl|", point.value) }
}

/// What the plot draws. Angles are degrees in py4DSTEM's sign, as every rotation on screen (ADR 040); an angle without a finite value is
/// left out.
nonisolated struct RotationCurve {
    struct Point: Equatable {
        let degrees: Double
        let value: Double
    }

    let asIs: [Point]
    let transposed: [Point]
    /// The minimum the fit found, on the curve it was found on.
    let chosen: Point?
    let chosenText: String
    let x: PlotAxis
    let y: PlotAxis

    init(_ result: RotationCalibration.Result) {
        func points(_ values: [Float]) -> [Point] {
            zip(result.anglesDeg, values).compactMap { angle, value in
                value.isFinite ? Point(degrees: RQRotationConvention.py4DSTEM(fromApp: Double(angle)), value: Double(value)) : nil
            }
        }
        asIs = points(result.objectiveCurve)
        transposed = points(result.objectiveCurveTransposed)
        chosen = result.objective.isFinite
            ? Point(degrees: RQRotationConvention.displayDegrees(fromApp: result.rotationRad), value: Double(result.objective)) : nil
        chosenText = RQRotationConvention.displayText(fromApp: result.rotationRad, decimals: 2)
        x = .spanning("Rotation (°)", (asIs + transposed).map(\.degrees))
        y = .fitting("Mean |curl|", (asIs + transposed).map(\.value), includesZero: false, about: 4)
    }

    var middle: Double { (x.domain.lowerBound + x.domain.upperBound) / 2 }
}
