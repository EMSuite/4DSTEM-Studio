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
                           "The origin could not be fitted: no scan position in the ROI has a measured origin.")
        }
        XCTAssertThrowsError(try OriginCalibration.fitOriginTrimmedOrRefuse(
            measuredX: nan, measuredY: nan, width: 3, height: 2, fitFunction: .plane, region: [true]))
    }

    /// Regions that do not fix the surface are refused with the count and what to do; before, the kit's mean of them passed for a plane.
    /// Two disks beside each other, a cross, two columns, one row and one point.
    func testARegionThatDoesNotFixTheSurfaceIsRefused() throws {
        func fit(_ function: OriginFitFunction, _ inside: (_ column: Int, _ row: Int) -> Bool) throws -> OriginRegionFit? {
            let region = (0..<Self.count).map { inside($0 % Self.width, $0 / Self.width) }
            return try OriginCalibration.fitOriginTrimmedOrRefuse(
                measuredX: (0..<Self.count).map { Self.beam($0).x }, measuredY: (0..<Self.count).map { Self.beam($0).y },
                width: Self.width, height: Self.height, fitFunction: function, region: region).regionFit
        }
        let cross: (Int, Int) -> Bool = { abs($0 - 5) + abs($1 - 5) <= 1 }
        XCTAssertEqual(try fit(.plane) { $0 < 4 && $1 < 4 }?.positions, 16)
        XCTAssertThrowsError(try fit(.parabola, cross)) {
            XCTAssertEqual($0.localizedDescription, "The origin could not be fitted: the ROI's 5 usable positions do not fix a parabola. "
                + "Make the ROI larger.")
        }
        XCTAssertNotNil(try fit(.plane) { column, row in column < 2 && row < 9 })
        XCTAssertThrowsError(try fit(.parabola) { column, row in column < 2 && row < 9 }, "two columns fix no curvature across them")
        XCTAssertThrowsError(try fit(.plane) { _, row in row == 4 }, "one row fixes no slope across it")
        XCTAssertNotNil(try fit(.constant) { _, row in row == 4 })
        XCTAssertThrowsError(try fit(.constant) { $0 == 3 && $1 == 3 }) {
            XCTAssertEqual($0.localizedDescription, "The origin could not be fitted: the ROI's one usable position does not fix "
                + "a constant origin. Make the ROI larger.")
        }
        XCTAssertThrowsError(try OriginCalibration.fitOriginTrimmedOrRefuse(
            measuredX: [8], measuredY: [8], width: 1, height: 1, fitFunction: .plane, region: [true])) {
            XCTAssertTrue($0.localizedDescription.hasSuffix("The scan has one position: set Fit over to Whole scan."), $0.localizedDescription)
        }
        // On a line scan no region is large enough.
        XCTAssertThrowsError(try OriginCalibration.fitOriginTrimmedOrRefuse(
            measuredX: (0..<20).map(Float.init), measuredY: [Float](repeating: 8, count: 20), width: 20, height: 1, fitFunction: .plane,
            region: (0..<20).map { $0 < 12 })) {
            XCTAssertTrue($0.localizedDescription.hasSuffix("do not fix a plane. The scan is only one position across: set Origin fit to Constant."),
                          $0.localizedDescription)
        }
    }

    /// The error of the extended surface against its closed form for a plane over an n × n square with a known scatter,
    /// σ²(1/n² + u²/Σu² + v²/Σv²), at the far corner; and it falls when the region grows. Mutation: read inside the region only - red.
    func testTheErrorFarFromTheRegionIsThePredictionsStandardError() throws {
        func fit(side: Int) throws -> (fit: OriginRegionFit, expected: Double) {
            // A checkerboard scatter of ±0.2 px: no plane follows it on an even side.
            func scatter(_ k: Int) -> Float { (k % Self.width + k / Self.width) % 2 == 0 ? 0.2 : -0.2 }
            let region = (0..<Self.count).map { $0 % Self.width < side && $0 / Self.width < side }
            let result = try OriginCalibration.fitOriginTrimmedOrRefuse(
                measuredX: (0..<Self.count).map { Self.beam($0).x + scatter($0) }, measuredY: (0..<Self.count).map { Self.beam($0).y },
                width: Self.width, height: Self.height, fitFunction: .plane, region: region)
            let n = Double(side), centre = (n - 1) / 2
            let offsets: [Double] = (0..<side).map { Double($0) - centre }
            let squares: Double = n * offsets.reduce(0) { $0 + $1 * $1 }
            let far = (x: Double(Self.width - 1) - centre, y: Double(Self.height - 1) - centre)
            let fit = try XCTUnwrap(result.regionFit)
            let count = n * n, rms = Double(fit.rmsResidual)
            let variance = rms * rms * count / (count - 3), distance = far.x * far.x + far.y * far.y
            let share = 1 / count + distance / squares
            return (fit, (variance * share).squareRoot())
        }
        let small = try fit(side: 4), large = try fit(side: 12)
        XCTAssertEqual(small.fit.rmsResidual, 0.2, accuracy: 0.03)
        XCTAssertEqual(Double(small.fit.largestError), small.expected, accuracy: 1e-4)
        XCTAssertEqual(Double(large.fit.largestError), large.expected, accuracy: 1e-4)
        XCTAssertGreaterThan(small.fit.largestError, 1)
        XCTAssertLessThan(large.fit.largestError, 0.2)
    }

    /// The residual judges the fit on the positions it was asked to describe, and how far it reaches is judged by the probe radius too.
    /// Mutation: counted over the whole scan, 2.9 px here.
    func testTheResidualReadsTheRegionOnly() throws {
        var calibration = try fitted()
        XCTAssertEqual(try XCTUnwrap(calibration.origin?.rmsResidual), 0, accuracy: 1e-4)
        XCTAssertEqual(calibration.origin?.regionFit?.positions, 135)
        XCTAssertTrue(calibration.originFitIsSane)
        func detail() throws -> String {
            try XCTUnwrap(CalibrationReadinessReport.make(calibration: calibration, provenance: CalibrationProvenance(), locale: Locale(identifier: "en_US"))
                .items.first { $0.kind == .originProbe }).detail
        }
        var text = try detail()
        XCTAssertTrue(text.contains("over the ROI's 135 positions"), text)

        calibration.origin?.regionFit = OriginRegionFit(positions: 5, rmsResidual: 0.1, largestError: 2.5)
        XCTAssertFalse(calibration.originFitIsSane, "2.5 px uncertain at the far corner against a 2 px probe")
        text = try detail()
        XCTAssertTrue(text.contains("make the ROI larger"), text)
        XCTAssertTrue(try XCTUnwrap(calibration.originFitRefusal).contains("its standard error reaches 2.5 px, more than the 2 px allowed"))
        XCTAssertFalse(try XCTUnwrap(calibration.originFitRefusal).contains("simpler"), "a constant fitted to a corner passes and is off by the whole descan")

        // A Friedel run's origin is judged by its own 1 px, not by a probe radius that means little under a beam stop.
        calibration.origin?.regionFit = OriginRegionFit(positions: 5, rmsResidual: 0.1, largestError: 1.5)
        XCTAssertTrue(calibration.originFitIsSane)
        text = try detail()
        XCTAssertTrue(text.contains("Standard error up to\u{00A0}1.5\u{00A0}px over the scan, if the chosen Origin fit holds outside the ROI"), text)
        calibration.origin?.measuredByFriedel = true
        XCTAssertFalse(calibration.originFitIsSane)
        XCTAssertTrue(try XCTUnwrap(calibration.originFitRefusal).contains("more than the 1 px allowed"))
        calibration.probeRadius = nil
        XCTAssertFalse(calibration.originFitIsSane, "the 1 px holds without a probe radius")

        calibration.origin?.regionFit = nil
        XCTAssertGreaterThan(try XCTUnwrap(calibration.origin?.rmsResidual), 2)
        XCTAssertFalse(calibration.originFitIsSane, "the same maps judged over the whole scan")
    }

    /// The saved text reads back as it was; anything else reads as no region.
    func testTheRegionFitsTextRoundTrips() {
        let fit = OriginRegionFit(positions: 135, rmsResidual: 0.0123, largestError: 1.5e-5)
        XCTAssertEqual(OriginRegionFit(text: fit.text), fit)
        for text in ["", "135", "135 0.1", "0 0.1 0.1", "135 -0.1 0.1", "135 nan 0.1", "135 0.1 inf", "135 0.1 0.1 0.1"] {
            XCTAssertNil(OriginRegionFit(text: text), text)
        }
    }

    private func fitted() throws -> Calibration {
        let fit = try OriginCalibration.fitOriginTrimmedOrRefuse(
            measuredX: Self.measured.x, measuredY: Self.measured.y, width: Self.width, height: Self.height, fitFunction: .plane,
            region: Self.region)
        var calibration = Calibration()
        calibration.origin = OriginMaps(width: Self.width, height: Self.height, measuredX: Self.measured.x, measuredY: Self.measured.y,
                                        fittedX: fit.fittedX, fittedY: fit.fittedY, regionFit: fit.regionFit)
        calibration.originProvenance = .fitted
        calibration.probeRadius = 2
        return calibration
    }

    /// A load cropped to the particle keeps what the fit over the vacuum beside it rests on, and a binned one its lengths in its own
    /// pixels. Red before the fit's own numbers were carried: the crop was judged on the particle's origins, 4.5 px off, and refused.
    func testACropToTheParticleKeepsTheVacuumsFit() throws {
        var calibration = try fitted()
        let source = DatasetDescriptor(filePath: "/tmp/x.h5", datasetPath: "/d", shape: [Self.height, Self.width, 128, 128],
                                       dtypeDescription: "float32", chunkShape: nil)
        func reopened(_ specification: LoadSpecification) throws -> Calibration {
            let view = try LoadView(source: source, specification: specification)
            return CalibrationReReference.apply(view, to: calibration, provenance: CalibrationProvenance(), apertureCenter: nil).calibration
        }
        let particle = try reopened(LoadSpecification(scanCrop: AxisCrop(yOffset: 0, xOffset: 16, height: 4, width: 6)))
        XCTAssertEqual(particle.origin?.regionFit, calibration.origin?.regionFit)
        XCTAssertTrue(particle.originFitIsSane)

        calibration.origin?.regionFit = OriginRegionFit(positions: 135, rmsResidual: 0.5, largestError: 1)
        XCTAssertEqual(try reopened(LoadSpecification(detectorBin: 2)).origin?.regionFit,
                       OriginRegionFit(positions: 135, rmsResidual: 0.25, largestError: 0.5))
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
        XCTAssertNil(whole.regionFit)
        XCTAssertGreaterThan(try XCTUnwrap(whole.fittedX.map { abs($0 - 33) }.max()), 1, "fixture: the particle pulls the surface")

        state.calibrationSession.originFitScope = .selectedRegion
        state.realSpaceShape = .rectangle
        state.realSpaceRadius = 1
        state.selectedScan = ScanPos(x: 1, y: 3)
        await state.calibrateOrigin()
        let origin = try XCTUnwrap(state.calibrationSession.calibration.origin, state.statusText)
        XCTAssertEqual(origin.regionFit?.positions, 9, "columns 0 to 2, rows 2 to 4")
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
