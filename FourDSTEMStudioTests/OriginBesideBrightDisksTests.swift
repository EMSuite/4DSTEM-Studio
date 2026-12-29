import XCTest
import DSTEMCore
import DSTEMSession
@testable import FourDSTEMStudio

/// #608: the beam is the brightest disk of every pattern, so the measured origin is the beam, whichever pixels it covers.
@MainActor
final class OriginBesideBrightDisksTests: XCTestCase {
    /// The built-in demo in nine squares of 4 × 4 positions. The beam is planted at x = 32 + 0.025 (column − row), y = 32 −
    /// 0.015 (column − row), beside Bragg disks 17 px away at 57 % of its height. Mutation: the search started at the
    /// brightest square of a fixed grid, which splits the beam between four squares and takes a Bragg disk whole - red
    /// (19.98, 19.98 for the first).
    func testTheOriginOfEveryCornerOfTheDemoIsTheBeam() async throws {
        for row in [0, 4, 8] {
            for column in [0, 4, 8] {
                let state = AppState()
                var square = LoadSpecification()
                square.scanCrop = AxisCrop(yOffset: row, xOffset: column, height: 4, width: 4)
                await state.openDemoFixture(calibrated: false, specification: square)
                await state.calibrateOrigin()
                let origin = try XCTUnwrap(state.calibrationSession.calibration.meanOrigin, state.statusText)
                let phase = Double(column - row)
                XCTAssertEqual(Double(origin.x), 32 + 0.025 * phase, accuracy: 0.05, "row \(row), column \(column): \(state.statusText)")
                XCTAssertEqual(Double(origin.y), 32 - 0.015 * phase, accuracy: 0.05, "row \(row), column \(column): \(state.statusText)")
            }
        }
    }
}
