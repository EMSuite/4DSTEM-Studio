//
//  OriginFitRegionTests.swift
//  The origin fitted over a chosen region of the scan (#452): py4DSTEM's `fit_origin(mask=)`, for a scan that holds something the
//  origin cannot be measured on, such as a particle on vacuum.
//

import XCTest
import DSTEMCore
import DSTEMSession
@testable import FourDSTEMStudio

/// The surface, the residual, the record and what a cropped load keeps of the region, on plain arrays.
final class OriginFitRegionTests: XCTestCase {
    private static let width = 24, height = 20
    private static let count = width * height

    /// The descan plane every position should have.
    private static func beam(_ k: Int) -> (x: Float, y: Float) {
        let column = Float(k % width), row = Float(k / width)
        return (64 + 0.10 * column - 0.05 * row, 62 + 0.04 * column + 0.08 * row)
    }

    /// The right ten columns measure an origin 4 px off: a contiguous area, which the robust trim keeps.
    private static let measured: (x: [Float], y: [Float]) = {
        let wrong: (Int) -> Bool = { $0 % width >= width - 10 }
        return ((0..<count).map { beam($0).x + (wrong($0) ? 4 : 0) }, (0..<count).map { beam($0).y - (wrong($0) ? 2 : 0) })
    }()

    /// A rectangle of 9 columns by 15 rows on the good side.
    private static let region = (0..<count).map { $0 % width < 9 && (2..<17).contains($0 / width) }

    private func largestError(_ x: [Float], _ y: [Float]) -> Float {
        (0..<Self.count).map { hypot(x[$0] - Self.beam($0).x, y[$0] - Self.beam($0).y) }.max() ?? .nan
    }

    /// Red before: there was no region, and the whole-scan fit is off by more than the disk moved.
    func testAContiguousWrongAreaMovesTheWholeScanFitAndNotTheRegions() throws {
        for function in [OriginFitFunction.plane, .parabola] {
            let whole = try OriginCalibration.fitOriginTrimmedOrRefuse(
                measuredX: Self.measured.x, measuredY: Self.measured.y, width: Self.width, height: Self.height, fitFunction: function)
            XCTAssertGreaterThan(largestError(whole.fittedX, whole.fittedY), 3, "fixture: the trim does not find a contiguous area")

            let fit = try OriginCalibration.fitOriginTrimmedOrRefuse(
                measuredX: Self.measured.x, measuredY: Self.measured.y, width: Self.width, height: Self.height, fitFunction: function,
                region: Self.region)
            XCTAssertLessThan(largestError(fit.fittedX, fit.fittedY), 1e-2, "\(function): the surface is extended over the whole scan")
            XCTAssertTrue(zip(fit.kept, Self.region).allSatisfy { !$0 || $1 }, "nothing outside the region is kept")
        }
    }

    func testARegionThatHoldsNoOriginOrBelongsToAnotherScanIsRefused() {
        let nan = [Float](repeating: .nan, count: 6), region = [true, true, false, false, false, false]
        XCTAssertThrowsError(try OriginCalibration.fitOriginTrimmedOrRefuse(
            measuredX: nan, measuredY: nan, width: 3, height: 2, fitFunction: .plane, region: region)) { error in
            XCTAssertEqual(error.localizedDescription,
                           "The origin could not be fitted: no scan position in the region has a measured origin.")
        }
        XCTAssertThrowsError(try OriginCalibration.fitOriginTrimmedOrRefuse(
            measuredX: nan, measuredY: nan, width: 3, height: 2, fitFunction: .plane, region: [true]))
    }

    /// The residual judges the fit on the positions it was asked to describe. Mutation: counted over the whole scan, 2.9 px here.
    func testTheResidualReadsTheRegionOnly() throws {
        var calibration = Calibration()
        calibration.origin = OriginMaps(
            width: Self.width, height: Self.height, measuredX: Self.measured.x, measuredY: Self.measured.y,
            fittedX: (0..<Self.count).map { Self.beam($0).x }, fittedY: (0..<Self.count).map { Self.beam($0).y }, fitRegion: Self.region)
        calibration.originProvenance = .fitted
        calibration.probeRadius = 2
        XCTAssertEqual(try XCTUnwrap(calibration.origin?.rmsResidual), 0, accuracy: 1e-5)
        XCTAssertEqual(calibration.origin?.fitRegionCount, 135)
        XCTAssertTrue(calibration.originFitIsSane)
        let row = try XCTUnwrap(CalibrationReadinessReport.make(calibration: calibration, provenance: CalibrationProvenance())
            .items.first { $0.kind == .originProbe })
        XCTAssertTrue(row.detail.contains("over the 135 positions of the chosen region"), row.detail)

        calibration.origin?.fitRegion = nil
        XCTAssertGreaterThan(try XCTUnwrap(calibration.origin?.rmsResidual), 2)
        XCTAssertFalse(calibration.originFitIsSane, "the same maps judged over the whole scan")
    }

    /// The saved text: run lengths, the positions outside first. Anything else reads as no region.
    func testTheRegionsTextRoundTrips() {
        for mask in [Self.region, [true, true, false], [false, false], [true], (0..<Self.count).map { $0 % 2 == 0 }] {
            XCTAssertEqual(PixelOriginMaps.mask(runs: PixelOriginMaps.runs(mask), count: mask.count), mask)
        }
        XCTAssertEqual(PixelOriginMaps.runs([false, true, true, false]), "1 2 1")
        for text in ["", "1 2", "1 2 9", "1 -1 4", "one", "4 1"] {
            XCTAssertNil(PixelOriginMaps.mask(runs: text, count: 4), text)
        }
    }

    /// A cropped load keeps the region's part of the crop, a binned one the whole region. A crop with none of it left is judged on all
    /// its positions, as before the region existed: the stricter reading.
    func testACroppedLoadKeepsTheRegionsPart() throws {
        var calibration = Calibration()
        calibration.origin = OriginMaps(
            width: Self.width, height: Self.height, measuredX: Self.measured.x, measuredY: Self.measured.y,
            fittedX: (0..<Self.count).map { Self.beam($0).x }, fittedY: (0..<Self.count).map { Self.beam($0).y }, fitRegion: Self.region)
        calibration.originProvenance = .fitted
        calibration.probeRadius = 2
        let source = DatasetDescriptor(filePath: "/tmp/x.h5", datasetPath: "/d", shape: [Self.height, Self.width, 128, 128],
                                       dtypeDescription: "float32", chunkShape: nil)
        func origin(_ specification: LoadSpecification) throws -> OriginMaps {
            let view = try LoadView(source: source, specification: specification)
            return try XCTUnwrap(CalibrationReReference.apply(view, to: calibration, provenance: CalibrationProvenance(), apertureCenter: nil)
                .calibration.origin)
        }
        let cropped = try origin(LoadSpecification(scanCrop: AxisCrop(yOffset: 0, xOffset: 6, height: 4, width: 6)))
        XCTAssertEqual(cropped.fitRegion, (0..<24).map { $0 % 6 < 3 && $0 / 6 >= 2 })
        XCTAssertEqual(try origin(LoadSpecification(detectorBin: 2)).fitRegion, Self.region)

        let outside = try origin(LoadSpecification(scanCrop: AxisCrop(yOffset: 0, xOffset: 16, height: 4, width: 6)))
        XCTAssertNil(outside.fitRegion)
        XCTAssertGreaterThan(try XCTUnwrap(outside.rmsResidual), 4)
    }
}

/// An 8 × 8 scan of a 66 × 66 detector with one disk of radius 4: at (33, 33) on the left half, moved by 4 px on the right half, as a
/// thick particle's edge moves it.
private actor ParticleScanSource: FourDDataSource {
    static let descriptor = DatasetDescriptor(filePath: "/synthetic/particle.h5", datasetPath: "/data",
                                              shape: [8, 8, 66, 66], dtypeDescription: "float32", chunkShape: nil)
    private let cube: [Float] = {
        var values = [Float]()
        for _ in 0..<8 {
            for rx in 0..<8 {
                var dp = [Float](repeating: 0, count: 66 * 66)
                ProbeRadiusSeveralDisksTests.drawDisk(into: &dp, width: 66, cx: rx < 4 ? 33 : 37, cy: 33, radius: 4, value: 200)
                values += dp
            }
        }
        return values
    }()

    func discoverPrimaryDataset() throws -> DatasetDescriptor { Self.descriptor }
    nonisolated func loadPushdown(for view: LoadView) -> LoadPushdown { .none }
    func readPattern(_ view: LoadView, ry: Int, rx: Int) throws -> [Float] { view.pattern(fromFullCube: cube, ry: ry, rx: rx) }
    func readScanRow(_ view: LoadView, ry: Int) throws -> [Float] { view.scanRow(fromFullCube: cube, ry: ry) }
    func readScanTile(_ view: LoadView, yRange: Range<Int>) throws -> FourDScanTile { view.scanTile(fromFullCube: cube, yRange: yRange) }
    func readDoubleAttribute(_ name: String, onObjectPath path: String) -> Double? { nil }
    func pixelCalibration() -> PixelCalibration? { nil }
}

/// The same through Prepare: the region is the ROI on the scan image, read when Calibrate Origin starts.
@MainActor
final class OriginFitOverTheROITests: XCTestCase {
    private func opened() async throws -> AppState {
        let source = ParticleScanSource(), state = AppState()
        await state.activate(descriptor: try await source.discoverPrimaryDataset(), reader: source, runInitialAnalysis: false)
        return state
    }

    func testCalibrateOriginFitsOverTheROI() async throws {
        let state = try await opened()
        await state.calibrateOrigin()
        let whole = try XCTUnwrap(state.calibrationSession.calibration.origin, state.statusText)
        XCTAssertNil(whole.fitRegion)
        XCTAssertGreaterThan(try XCTUnwrap(whole.fittedX.map { abs($0 - 33) }.max()), 1, "fixture: the particle pulls the surface")

        state.calibrationSession.originFitScope = .selectedRegion
        state.realSpaceShape = .rectangle
        state.realSpaceRadius = 1
        state.selectedScan = ScanPos(x: 1, y: 3)
        await state.calibrateOrigin()
        let origin = try XCTUnwrap(state.calibrationSession.calibration.origin, state.statusText)
        XCTAssertEqual(origin.fitRegion, (0..<64).map { $0 % 8 < 3 && (2...4).contains($0 / 8) })
        XCTAssertLessThan(try XCTUnwrap(origin.fittedX.map { abs($0 - 33) }.max()), 0.05, "extended over the particle")
        XCTAssertLessThan(try XCTUnwrap(origin.rmsResidual), 0.05)
        XCTAssertNil(origin.originValidity, "a position outside the region is not an outlier")
        XCTAssertEqual(state.originFitProvenance["origin_fit_region_positions"], "9")
    }

    /// The record says which region it was. Mutation: the parameter is not recorded - red.
    func testTheRunRecordsTheRegion() async throws {
        let state = try await opened()
        state.calibrationSession.originFitScope = .selectedRegion
        state.realSpaceShape = .circle
        state.realSpaceRadius = 2
        state.selectedScan = ScanPos(x: 1, y: 3)
        await state.calibrateOrigin()
        let run = try XCTUnwrap(state.replay.lineage.nodes.last { $0.kind == "calibration_origin" }, state.statusText)
        XCTAssertEqual(run.parameters["fit_region"], "circle x 1 y 3 r 2")
    }

    /// A point is what the scan shows before a region is chosen. Mutation: it is fitted as a region of one position - red.
    func testAPointIsRefusedAndTheOriginStays() async throws {
        let state = try await opened()
        await state.calibrateOrigin()
        let before = try XCTUnwrap(state.calibrationSession.calibration.origin?.fittedX)
        state.calibrationSession.originFitScope = .selectedRegion
        state.realSpaceShape = .point
        await state.calibrateOrigin()
        XCTAssertTrue(state.statusText.contains("single point"), state.statusText)
        XCTAssertEqual(state.calibrationSession.calibration.origin?.fittedX, before)

        // From the Bragg peaks it is refused before the disk detection, not after it.
        guard case .failed(let reason)? = await state.originFromBraggPeaksInOneStep() else { return XCTFail(state.statusText) }
        XCTAssertTrue(reason.contains("single point"), reason)
        XCTAssertNil(state.resultPresentation.braggVectors, "no detection was started")
    }
}
