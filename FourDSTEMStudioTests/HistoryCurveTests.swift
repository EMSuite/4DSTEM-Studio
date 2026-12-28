import DSTEMCore
import ShellControls
import XCTest
@testable import FourDSTEMStudio

/// The small plots of the inspector, before anything is drawn: what their axes span and say, and which samples they draw.
final class HistoryCurveTests: XCTestCase {
    private func curve(_ values: [Float], _ scale: ScientificSeriesScale) -> HistoryCurve { HistoryCurve(values: values, scale: scale) }

    /// A loss that falls over decades is drawn over whole decades; its samples keep their values, and zero is a gap there.
    /// Mutation: the axis linear - red.
    func testALossOverDecadesHasALogarithmicAxis() {
        let loss = curve([1, 0.1, 0, 0.02, 0.004], .logarithmic), axis = loss.y("Gradient descent error")
        XCTAssertTrue(axis.isLog)
        XCTAssertEqual(axis.domain.lowerBound, 0.001, accuracy: 1e-9)
        XCTAssertEqual(axis.domain.upperBound, 1, accuracy: 1e-9)
        XCTAssertEqual(axis.name, "Gradient descent error")
        XCTAssertEqual(loss.lines.map { $0.samples.map(\.index) }, [[0, 1], [3, 4]], "zero has no place on it")
        XCTAssertEqual(loss.geometry.points.last?.value ?? 0, 0.004, accuracy: 1e-7)
    }

    /// Over one decade a mismatch from 0.084 to 0.061 is a flat line, so it gets an axis close around its values.
    /// Mutation: always the scale that was asked for - red.
    func testALossThatHardlyFallsHasAnAxisCloseAroundIt() {
        let axis = curve([0.084, 0.07, 0.061], .logarithmic).y("Alignment mismatch")
        XCTAssertFalse(axis.isLog)
        XCTAssertGreaterThan(axis.domain.lowerBound, 0.05)
        XCTAssertLessThan(axis.domain.upperBound, 0.1)
        XCTAssertFalse(curve([1, 100], .linear).y("Score").isLog, "a score that nobody asked a logarithm for")
    }

    /// Mutation: the numbers of a short history from the axis's own steps - red (0, 0.5, 1 …).
    func testTheHorizontalAxisCountsWholeSamples() {
        for count in [1, 2, 3, 4, 5, 12, 37, 400] {
            let axis = curve([Float](repeating: 1, count: count), .linear).x("Iteration")
            XCTAssertTrue(axis.ticks.allSatisfy { $0.value == $0.value.rounded() }, "\(count) samples: \(axis.ticks.map(\.value))")
            XCTAssertEqual(axis.domain, 0...Double(max(count - 1, 1)))
            XCTAssertTrue((2...7).contains(axis.ticks.count), "\(count) samples: \(axis.ticks.count) numbers")
        }
    }

    func testAClickPicksTheNearestSampleThatHasAValue() {
        let history = curve([3, .nan, .infinity, 5, 7], .linear)
        XCTAssertEqual(history.nearest(to: 1.2), 0)
        XCTAssertEqual(history.nearest(to: 2.4), 3)
        XCTAssertEqual(history.nearest(to: 99), 4)
        XCTAssertNil(curve([.nan], .linear).nearest(to: 0))
    }

    // MARK: The rotation curve

    /// The angles on the axis have the sign of every rotation on screen (py4DSTEM's, ADR 040), as the mark has: until 5.5.0 the curve ran
    /// in the app's own sign, the other way round. Mutation: the app's angles on the axis - red.
    func testTheRotationCurveAndItsMarkHaveTheSignOnScreen() throws {
        let angles: [Float] = [-90, -45, 0, 45, 90]
        let result = RotationCalibration.Result(rotationRad: 45 * .pi / 180, transpose: false, objective: 1, anglesDeg: angles,
                                                objectiveCurve: [5, 4, 3, 1, 2], objectiveCurveTransposed: [5, 5, .nan, 5, 5])
        let curve = RotationCurve(result), chosen = try XCTUnwrap(curve.chosen)
        XCTAssertEqual(chosen.degrees, -45, accuracy: 1e-4)
        XCTAssertEqual(curve.asIs.first { abs($0.degrees - chosen.degrees) < 1e-4 }?.value, chosen.value, "the mark stands on its curve")
        XCTAssertEqual(curve.transposed.count, 4, "an angle without a value is left out")
        XCTAssertEqual(curve.x.domain, -90...90)
        XCTAssertEqual(curve.x.name, "Rotation (°)")
        XCTAssertTrue(curve.chosenText.hasSuffix("°"))
    }

    func testAFitWithoutAMinimumHasNoMark() {
        let nans = [Float](repeating: .nan, count: 3)
        let curve = RotationCurve(RotationCalibration.Result(rotationRad: 0, transpose: false, objective: .nan, anglesDeg: [-1, 0, 1],
                                                             objectiveCurve: nans, objectiveCurveTransposed: nans))
        XCTAssertNil(curve.chosen)
        XCTAssertTrue(curve.asIs.isEmpty && curve.transposed.isEmpty)
    }
}
