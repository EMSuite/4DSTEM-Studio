import XCTest
import DSTEMCore
@testable import FourDSTEMStudio

/// mac4DSTEM#138: the origin from the Bragg peaks when a reflection is brighter than the direct beam (the Si/SiGe case),
/// where the brightest peak is the reflection and the centre of mass sits between the two. Planted peaks: a direct beam
/// on a small descan plane, a square lattice of reflections about it, the (1, 0) reflection three times as bright.
final class BraggPeakOriginTests: XCTestCase {
    private static let qy = 96, qx = 96, rows = 6, columns = 9

    private static func beam(_ r: Int, _ c: Int) -> (x: Float, y: Float) {
        (x: 47 + 0.10 * Float(c) - 0.05 * Float(r), y: 45 + 0.08 * Float(r) + 0.04 * Float(c))
    }

    private static func vectors(emptyAt empty: Int? = nil, movedFromColumn moved: Int = .max) -> BraggVectors {
        var peaks: [[BraggPeak]] = []
        for r in 0..<rows {
            for c in 0..<columns {
                let k = r * columns + c
                guard k != empty else { peaks.append([]); continue }
                var o = beam(r, c)
                if c >= moved { o.x += 3 }   // a particle moves the whole pattern there
                var list: [BraggPeak] = []
                for i in -2...2 {
                    for j in -2...2 {
                        let x = o.x + 14 * Float(i) + 1.5 * Float(j), y = o.y - 1.5 * Float(i) + 14 * Float(j)
                        let intensity: Float = (i, j) == (0, 0) ? 100 : (i, j) == (1, 0) ? 300 : 40 / Float(abs(i) + abs(j))
                        list.append(BraggPeak(x: x, y: y, intensity: intensity))
                    }
                }
                peaks.append(list.reversed())   // the beam neither first nor brightest
            }
        }
        return BraggVectors(scanWidth: columns, scanHeight: rows, peaks: peaks)
    }

    func testOriginFollowsTheDirectBeamUnderABrighterReflection() throws {
        let maps = try OriginCalibration.fromBraggPeaks(Self.vectors(), qy: Self.qy, qx: Self.qx, fitFunction: .plane)
        XCTAssertEqual(maps.width, Self.columns)
        XCTAssertEqual(maps.height, Self.rows)
        for r in 0..<Self.rows {
            for c in 0..<Self.columns {
                let k = r * Self.columns + c, want = Self.beam(r, c)
                XCTAssertEqual(maps.measuredX?[k] ?? .nan, want.x, accuracy: 1e-4)
                XCTAssertEqual(maps.measuredY?[k] ?? .nan, want.y, accuracy: 1e-4)
                XCTAssertEqual(maps.fittedX[k], want.x, accuracy: 1e-3)   // the beam walks a plane exactly
                XCTAssertEqual(maps.fittedY[k], want.y, accuracy: 1e-3)
            }
        }
        XCTAssertLessThan(maps.rmsResidual ?? .infinity, 1e-3)
        XCTAssertEqual(maps.measuredByFriedel, false)
    }

    func testAPositionWithoutPeaksStaysOutOfTheFit() throws {
        let maps = try OriginCalibration.fromBraggPeaks(Self.vectors(emptyAt: 20), qy: Self.qy, qx: Self.qx)
        let want = Self.beam(20 / Self.columns, 20 % Self.columns)
        XCTAssertEqual(maps.fittedX[20], want.x, accuracy: 1e-3)
        XCTAssertEqual(maps.fittedY[20], want.y, accuracy: 1e-3)
    }

    /// #452: with the right third of the scan on a particle that moves the pattern by 3 px, the fit over the left columns gives the
    /// beam's plane everywhere. Red before: there was no region, and the plane over the whole scan is over 1 px off.
    func testARegionLeavesTheMovedPatternsOutOfTheFit() throws {
        let vectors = Self.vectors(movedFromColumn: 6)
        func largestError(_ maps: OriginMaps) -> Float {
            (0..<(Self.rows * Self.columns)).map { k in
                let want = Self.beam(k / Self.columns, k % Self.columns)
                return hypot(maps.fittedX[k] - want.x, maps.fittedY[k] - want.y)
            }.max() ?? .nan
        }
        let whole = try OriginCalibration.fromBraggPeaks(vectors, qy: Self.qy, qx: Self.qx)
        XCTAssertGreaterThan(largestError(whole), 1, "fixture")
        XCTAssertNil(whole.regionFit)

        let region = (0..<(Self.rows * Self.columns)).map { $0 % Self.columns < 6 }
        let maps = try OriginCalibration.fromBraggPeaks(vectors, qy: Self.qy, qx: Self.qx, region: region)
        XCTAssertLessThan(largestError(maps), 1e-3)
        XCTAssertEqual(maps.regionFit?.positions, 6 * Self.rows)
        XCTAssertLessThan(try XCTUnwrap(maps.rmsResidual), 1e-3)
        XCTAssertLessThan(try XCTUnwrap(maps.regionFit?.largestError), 1e-2)

        XCTAssertThrowsError(try OriginCalibration.fromBraggPeaks(vectors, qy: Self.qy, qx: Self.qx, region: region.map { _ in false }))
        XCTAssertThrowsError(try OriginCalibration.fromBraggPeaks(vectors, qy: Self.qy, qx: Self.qx, region: [true]))
        // One scan row fixes no plane: the fit would be one of many.
        XCTAssertThrowsError(try OriginCalibration.fromBraggPeaks(vectors, qy: Self.qy, qx: Self.qx, region: region.indices.map { $0 < 6 })) {
            XCTAssertTrue($0.localizedDescription.contains("do not fix a plane"), $0.localizedDescription)
        }
    }

    /// #575: the mean origin and the fit residual of a large scan are sums of a million numbers. Red before: summed in Float32,
    /// they drift with the scan's size.
    func testTheMeanOriginOfALargeScanKeepsItsDecimals() throws {
        let side = 1024, count = side * side
        var calibration = Calibration()
        calibration.origin = OriginMaps(width: side, height: side,
                                        measuredX: [Float](repeating: 127.4, count: count), measuredY: [Float](repeating: 126.7, count: count),
                                        fittedX: [Float](repeating: 127.3, count: count), fittedY: [Float](repeating: 126.7, count: count))
        let mean = try XCTUnwrap(calibration.meanOrigin)
        XCTAssertEqual(mean.x, 127.3, accuracy: 1e-4)
        XCTAssertEqual(mean.y, 126.7, accuracy: 1e-4)
        XCTAssertEqual(try XCTUnwrap(calibration.origin?.rmsResidual), 0.1, accuracy: 1e-4)
    }

    /// #575: the residual counts every position, the ones the robust fit left out too, and both texts say so.
    /// Red before: "over 73% of positions".
    func testTheResidualSaysItCoversAllPositions() throws {
        var calibration = Calibration()
        calibration.origin = OriginMaps(width: 2, height: 1, measuredX: [40, 48], measuredY: [32, 32], fittedX: [32, 32], fittedY: [32, 32],
                                        excludedFraction: 0.27)
        calibration.originProvenance = .fitted
        calibration.probeRadius = 4
        let judgement = try XCTUnwrap(calibration.originFitJudgement)
        XCTAssertTrue(judgement.contains("over all scan positions, 27% of them left out of the fit"), judgement)
        let report = CalibrationReadinessReport.make(calibration: calibration, provenance: CalibrationProvenance())
        let row = try XCTUnwrap(report.items.first { $0.kind == .originProbe })
        XCTAssertTrue(row.detail.contains("over all positions (27% of them left out of the fit as outliers)"), row.detail)
    }

    func testNoPeaksIsRefusedWithASentence() {
        let empty = BraggVectors(scanWidth: 2, scanHeight: 1, peaks: [[], []])
        XCTAssertThrowsError(try OriginCalibration.fromBraggPeaks(empty, qy: 32, qx: 32)) { error in
            XCTAssertEqual(error as? BraggPeakOriginError, .noPeaks)
            XCTAssertNotNil((error as? LocalizedError)?.errorDescription)
        }
    }
    /// mac4DSTEM#338, the hand-off: the vectors Phase mapping and Find Matrix Zone Axis receive
    /// (`BraggVectors.calibrated(with:referenceOrigin:)` on these maps, about their mean, as `calibratedBraggVectors` does)
    /// are the planted lattice about the reference origin at every position, as a perfect centre-of-mass origin gives.
    func testPhaseMappingReceivesThePlantedLatticeWithTheBraggPeakOrigin() throws {
        let raw = Self.vectors()
        var calibration = Calibration()
        calibration.origin = try OriginCalibration.fromBraggPeaks(raw, qy: Self.qy, qx: Self.qx)
        let reference = try XCTUnwrap(calibration.meanOrigin)
        let calibrated = raw.calibrated(with: calibration, referenceOrigin: reference)
        for r in 0..<Self.rows {
            for c in 0..<Self.columns {
                let k = r * Self.columns + c, beam = Self.beam(r, c)
                XCTAssertEqual(calibrated.peaks[k].count, raw.peaks[k].count)
                for (got, planted) in zip(calibrated.peaks[k], raw.peaks[k]) {
                    XCTAssertEqual(got.x - reference.x, planted.x - beam.x, accuracy: 2e-3, "position (\(r), \(c))")
                    XCTAssertEqual(got.y - reference.y, planted.y - beam.y, accuracy: 2e-3, "position (\(r), \(c))")
                }
            }
        }
    }
}
