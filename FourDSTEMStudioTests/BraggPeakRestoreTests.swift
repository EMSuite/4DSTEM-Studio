//
//  BraggPeakRestoreTests.swift
//  Restoring the detected Bragg disks from a session sidecar on open.
//  Three layers,
//  each broken on purpose before it was trusted:
//    - the file round trip (the read half `writePeakGrid` never had),
//    - the adoption checks, driven through a REAL `AppState.activate` — the
//      wiring, not just the pure decision — one refusal per test, each set up
//      so that ONLY the check under test can refuse,
//    - the staleness hole: with no probe kernel `currentReplaySignature(.disks)`
//      was nil and nil reads `.current`, so restored peaks looked valid merely
//      because nothing could compare them.
//

import ShellLayout
import XCTest
import DSTEMCore
import DSTEMSession
@testable import FourDSTEMStudio

// MARK: - Shared fixtures

private enum PeakRestoreFixture {
    static let classical = DetectorClass.classical.provenanceID

    /// Peaks with x ≠ y everywhere (so a dropped axis swap cannot pass),
    /// non-decimal Float values (so a precision loss cannot pass) and empty
    /// positions (so a mis-indexed empty cell cannot pass).
    static func vectors(
        scanWidth: Int, scanHeight: Int, provenance: [String: String]
    ) -> BraggVectors {
        var peaks = [[BraggPeak]](repeating: [], count: scanWidth * scanHeight)
        for y in 0..<scanHeight {
            for x in 0..<scanWidth {
                let index = y * scanWidth + x
                if (x + y) % 3 == 0 { continue }          // empty position
                peaks[index] = (0..<((x + y) % 4 + 1)).map { k in
                    BraggPeak(
                        x: 3.1 + Float(x) * 0.37 + Float(k) * 1.9,
                        y: 7.7 + Float(y) * 0.53 + Float(k) * 0.1,
                        intensity: 0.1 + Float(index) * 0.013 + Float(k)
                    )
                }
            }
        }
        return BraggVectors(scanWidth: scanWidth, scanHeight: scanHeight,
                            peaks: peaks, detectionProvenance: provenance)
    }

    static func params() -> DiskDetectionParams { DiskDetectionParams() }

    /// Every control the step records, moved off its default (and off the
    /// detector-adapted default a fresh open seeds), so a seed that copies
    /// one field wrong, or nothing, cannot pass.
    static func nonDefaultParams() -> DiskDetectionParams {
        var p = DiskDetectionParams()
        p.corrPower = 0.65
        p.sigmaDP = 0.7
        p.sigmaCC = 1.3
        p.subpixel = .poly   // off the default, which is multicorr since 5.3.0
        p.upsampleFactor = 32
        p.minAbsoluteIntensity = 0.021
        p.minRelativeIntensity = 0.0042
        p.relativeToPeak = 2
        p.relativeReferenceMinimumRadiusPx = 9.5
        p.minPeakSpacing = 7.25
        p.edgeBoundary = 3
        p.maxNumPeaks = 41
        return p
    }

    static func kernel(qy: Int, qx: Int) throws -> ProbeKernel {
        try XCTUnwrap(ProbeKernel.synthetic(radius: 4, qy: qy, qx: qx))
    }

    static func provenance(
        qy: Int, qx: Int, params: DiskDetectionParams = params(), detector: [String: String] = [:]
    ) throws -> [String: String] {
        params.provenance(kernel: try kernel(qy: qy, qx: qx), qy: qy, qx: qx)
            .merging(detector) { _, new in new }
    }

    /// What a real `runDiskDetection` records for the same run.
    static func stepParameters(
        qy: Int, qx: Int, params: DiskDetectionParams = params(), detector: [String: String] = [:]
    ) throws -> [String: String] {
        var parameters = params.replayParameters(kernel: try kernel(qy: qy, qx: qx))
        parameters["detector_class"] = classical
        return parameters.merging(detector) { _, new in new }
    }

    static func record(_ parameters: [String: String]?) -> SessionReplayRecord {
        var record = SessionReplayRecord()
        record.record(kind: "virtual_detector",
                      parameters: ["shape": "Circle", "center_x": "16", "center_y": "16",
                                   "inner": "0", "outer": "6"],
                      at: Date(timeIntervalSince1970: 1))
        if let parameters {
            record.record(kind: "disk_detection", parameters: parameters,
                          at: Date(timeIntervalSince1970: 1_790_000_000))
        }
        return record
    }
}

// MARK: - The file round trip

final class BraggPeakGridRoundTripTests: XCTestCase {

    private func temporaryURL() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BraggPeakGrid-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("grid.mac4dstem.h5")
    }

    func testEveryPositionComesBackBitForBitWithEmptiesAndTheAxisSwapUndone() throws {
        let provenance = try PeakRestoreFixture.provenance(qy: 24, qx: 40)
        let written = PeakRestoreFixture.vectors(scanWidth: 7, scanHeight: 5, provenance: provenance)
        XCTAssertTrue(written.peaks.contains { $0.isEmpty }, "The fixture must include empty positions")
        let url = try temporaryURL()
        try BraggVectorEMDWriter.write(
            vectors: written, qWidth: 40, qHeight: 24, calibration: PixelCalibration(), to: url
        )

        let grid = try XCTUnwrap(try BraggVectorEMDWriter.loadPeakGrid(from: url))
        XCTAssertEqual(grid.vectors.scanWidth, 7)
        XCTAssertEqual(grid.vectors.scanHeight, 5)
        XCTAssertEqual(grid.detectorWidth, 40)
        XCTAssertEqual(grid.detectorHeight, 24)
        XCTAssertEqual(grid.vectors.detectionProvenance, provenance)
        XCTAssertEqual(grid.vectors.peaks.count, written.peaks.count)
        for index in written.peaks.indices {
            let want = written.peaks[index], got = grid.vectors.peaks[index]
            XCTAssertEqual(got.count, want.count, "position \(index)")
            for (a, b) in zip(want, got) {
                // Bit patterns, not tolerances: the claim is exact.
                XCTAssertEqual(a.x.bitPattern, b.x.bitPattern, "x at position \(index)")
                XCTAssertEqual(a.y.bitPattern, b.y.bitPattern, "y at position \(index)")
                XCTAssertEqual(a.intensity.bitPattern, b.intensity.bitPattern,
                               "intensity at position \(index)")
            }
        }
    }

    func testASidecarWithoutPeaksReadsAsNoGrid() throws {
        let url = try temporaryURL()
        try BraggVectorEMDWriter.mergeCalibration(
            PixelCalibration(), qWidth: 16, qHeight: 16, to: url
        )
        XCTAssertNil(try BraggVectorEMDWriter.loadPeakGrid(from: url))
        XCTAssertNil(try BraggVectorEMDWriter.loadPeakGrid(
            from: url.deletingLastPathComponent().appendingPathComponent("absent.h5")))
    }

    func testAPeakGridSurvivesACalibrationRewriteOfTheSidecar() throws {
        // The app saves calibration long after it saved peaks; the writer
        // copies the braggvectors object across. The restore must read what
        // that copy carries.
        let provenance = try PeakRestoreFixture.provenance(qy: 24, qx: 24)
        let written = PeakRestoreFixture.vectors(scanWidth: 4, scanHeight: 4, provenance: provenance)
        let url = try temporaryURL()
        try BraggVectorEMDWriter.write(
            vectors: written, qWidth: 24, qHeight: 24, calibration: PixelCalibration(), to: url
        )
        try BraggVectorEMDWriter.mergeCalibration(
            PixelCalibration(), qWidth: 24, qHeight: 24, to: url,
            replayRecord: PeakRestoreFixture.record(nil)
        )
        let grid = try XCTUnwrap(try BraggVectorEMDWriter.loadPeakGrid(from: url))
        XCTAssertEqual(grid.vectors.totalPeakCount, written.totalPeakCount)
        XCTAssertEqual(grid.vectors.detectionProvenance, provenance)
    }

    /// #569: how many positions the detection failed at travels with the disks, also through a save that carries them along; a file that
    /// does not say reads as none, and a count that cannot be true (more than the positions without disks) is not repeated.
    /// Mutations: the count not written, not read, dropped on the carry, or taken as it is.
    func testTheFailedPositionsTravelWithTheDisks() throws {
        let some = PeakRestoreFixture.vectors(scanWidth: 4, scanHeight: 4, provenance: [:])
        let empty = some.peaks.filter(\.isEmpty).count
        XCTAssertGreaterThan(empty, 2, "precondition")
        func vectors(failed: Int) -> BraggVectors {
            BraggVectors(scanWidth: 4, scanHeight: 4, peaks: some.peaks, detectionProvenance: [:], failedPatternCount: failed)
        }
        func read(_ url: URL) throws -> Int? { try BraggVectorEMDWriter.loadPeakGrid(from: url)?.vectors.failedPatternCount }
        for (failed, expected) in [(0, 0), (2, 2), (empty, empty), (empty + 1, 0)] {
            let url = try temporaryURL()
            try BraggVectorEMDWriter.write(vectors: vectors(failed: failed), qWidth: 24, qHeight: 24, calibration: PixelCalibration(), to: url)
            XCTAssertEqual(try read(url), expected, "\(failed) failed")
            try BraggVectorEMDWriter.mergeCalibration(PixelCalibration(), qWidth: 24, qHeight: 24, to: url)
            XCTAssertEqual(try read(url), expected, "\(failed) failed, carried")
        }
    }

    private let cropA = LoadSpecification(scanCrop: AxisCrop(yOffset: 0, xOffset: 0, height: 4, width: 4))
    private let cropB = LoadSpecification(scanCrop: AxisCrop(yOffset: 2, xOffset: 2, height: 4, width: 4))

    /// Vectors saved from a view carry it, and keep it through a save from
    /// another view. Mutation it catches: the stamp dropped on the copy, or
    /// rewritten to the new save's view.
    func testAGridKeepsTheViewItWasDetectedOnThroughASaveFromAnother() throws {
        let written = PeakRestoreFixture.vectors(scanWidth: 4, scanHeight: 4, provenance: [:])
        let url = try temporaryURL()
        try BraggVectorEMDWriter.write(
            vectors: written, qWidth: 24, qHeight: 24, calibration: PixelCalibration(), to: url,
            loadSpecification: cropA)
        XCTAssertEqual(try BraggVectorEMDWriter.loadPeakGrid(from: url)?.view, cropA)
        try BraggVectorEMDWriter.mergeCalibration(
            PixelCalibration(), qWidth: 24, qHeight: 24, to: url, loadSpecification: cropB)
        XCTAssertEqual(try BraggVectorEMDWriter.loadPeakGrid(from: url)?.view, cropA)
        XCTAssertEqual(try BraggVectorEMDWriter.loadSession(from: url).viewRecord, .recorded(cropB))
    }

    /// A grid written before the stamp takes, on its first carry, the view
    /// the file it came from records; a schema-5 file that records none is
    /// the whole file (the restore reads it so). Mutation it catches: an
    /// unstamped grid stamped with the NEW save's view (the relabel this
    /// exists to stop).
    func testAnUnstampedGridTakesTheViewOfTheFileItIsCarriedFrom() throws {
        let written = PeakRestoreFixture.vectors(scanWidth: 4, scanHeight: 4, provenance: [:])
        let url = try temporaryURL()
        try BraggVectorEMDWriter.write(
            vectors: written, qWidth: 24, qHeight: 24, calibration: PixelCalibration(), to: url)
        try BraggVectorEMDWriter.mergeCalibration(
            PixelCalibration(), qWidth: 24, qHeight: 24, to: url, loadSpecification: cropA)
        try BraggVectorEMDWriter.mergeCalibration(
            PixelCalibration(), qWidth: 24, qHeight: 24, to: url, loadSpecification: cropB)
        // write() recorded no view, so the file said "whole file" (schema 7) at the first carry.
        XCTAssertEqual(try BraggVectorEMDWriter.loadPeakGrid(from: url)?.view, .fullExtent)

        let legacy = try temporaryURL()
        try BraggVectorEMDWriter.write(
            vectors: written, qWidth: 24, qHeight: 24, calibration: PixelCalibration(), to: legacy)
        try SidecarPatcher.write(.variableString("5"), named: SessionSidecarFormat.schemaAttribute, into: legacy)
        try BraggVectorEMDWriter.mergeCalibration(
            PixelCalibration(), qWidth: 24, qHeight: 24, to: legacy, loadSpecification: cropB)
        XCTAssertEqual(try BraggVectorEMDWriter.loadPeakGrid(from: legacy)?.view, .fullExtent)
    }
}

// MARK: - Provenance ↔ recorded step

final class DiskDetectionRecordMatchTests: XCTestCase {

    func testTheProvenanceOfARunMatchesTheStepThatRunRecords() throws {
        let provenance = try PeakRestoreFixture.provenance(qy: 32, qx: 32)
        let step = try PeakRestoreFixture.stepParameters(qy: 32, qx: 32)
        XCTAssertEqual(DiskDetectionRecordMatch.mismatches(
            provenance: provenance, stepParameters: step), [],
            "Both vocabularies come from the same DiskDetectionParams; the table must map every key")
    }

    func testAChangedSettingIsNamedAndAnEmptyProvenanceMatchesNothing() throws {
        let provenance = try PeakRestoreFixture.provenance(qy: 32, qx: 32)
        var step = try PeakRestoreFixture.stepParameters(qy: 32, qx: 32)
        step["edge_boundary"] = "21"
        XCTAssertEqual(DiskDetectionRecordMatch.mismatches(
            provenance: provenance, stepParameters: step), ["edge_boundary"])
        XCTAssertFalse(DiskDetectionRecordMatch.mismatches(
            provenance: [:],
            stepParameters: try PeakRestoreFixture.stepParameters(qy: 32, qx: 32)).isEmpty)
    }
}

// MARK: - Recorded step → detection controls

final class DiskDetectionControlsFromStepTests: XCTestCase {

    func testEveryNonDefaultControlSurvivesParamsToStepToParams() throws {
        let params = PeakRestoreFixture.nonDefaultParams()
        // The fixture is only worth something if every field really moved.
        let defaults = DiskDetectionParams()
        XCTAssertNotEqual(params.corrPower, defaults.corrPower)
        XCTAssertNotEqual(params.sigmaDP, defaults.sigmaDP)
        XCTAssertNotEqual(params.sigmaCC, defaults.sigmaCC)
        XCTAssertNotEqual(params.subpixel, defaults.subpixel)
        XCTAssertNotEqual(params.upsampleFactor, defaults.upsampleFactor)
        XCTAssertNotEqual(params.minAbsoluteIntensity, defaults.minAbsoluteIntensity)
        XCTAssertNotEqual(params.minRelativeIntensity, defaults.minRelativeIntensity)
        XCTAssertNotEqual(params.relativeToPeak, defaults.relativeToPeak)
        XCTAssertNotEqual(params.relativeReferenceMinimumRadiusPx, defaults.relativeReferenceMinimumRadiusPx)
        XCTAssertNotEqual(params.minPeakSpacing, defaults.minPeakSpacing)
        XCTAssertNotEqual(params.edgeBoundary, defaults.edgeBoundary)
        XCTAssertNotEqual(params.maxNumPeaks, defaults.maxNumPeaks)

        let step = try PeakRestoreFixture.stepParameters(qy: 32, qx: 32, params: params)
        let controls = try XCTUnwrap(DiskDetectionRecordMatch.controls(fromStepParameters: step))
        XCTAssertEqual(controls.params, params)
        XCTAssertEqual(controls.detectorClass, .classical)
        XCTAssertNil(controls.learnedThreshold)
    }

    func testEverySubpixelModeRoundTrips() throws {
        for mode in SubpixelMode.allCases {
            var params = PeakRestoreFixture.nonDefaultParams()
            params.subpixel = mode
            let step = try PeakRestoreFixture.stepParameters(qy: 32, qx: 32, params: params)
            XCTAssertEqual(DiskDetectionRecordMatch.controls(fromStepParameters: step)?.params.subpixel, mode)
        }
    }

    func testALearnedStepSeedsTheClassAndItsThreshold() throws {
        let step = try PeakRestoreFixture.stepParameters(
            qy: 32, qx: 32, params: PeakRestoreFixture.nonDefaultParams(),
            detector: ["detector_class": "learned", "learned_threshold": "0.37",
                       "learned_model_sha256": "abc"])
        let controls = try XCTUnwrap(DiskDetectionRecordMatch.controls(fromStepParameters: step))
        XCTAssertEqual(controls.detectorClass, .learned)
        XCTAssertEqual(controls.learnedThreshold, 0.37)
        XCTAssertEqual(controls.params, PeakRestoreFixture.nonDefaultParams())
    }

    func testAStepWithAMissingOrMalformedControlSeedsNothing() throws {
        let step = try PeakRestoreFixture.stepParameters(
            qy: 32, qx: 32, params: PeakRestoreFixture.nonDefaultParams())
        for key in ["corr_power", "sigma_dp", "sigma_cc", "subpixel", "upsample_factor",
                    "min_absolute_intensity", "min_relative_intensity", "relative_to_peak",
                    "relative_reference_minimum_radius_px", "min_peak_spacing",
                    "edge_boundary", "max_peaks"] {
            var missing = step
            missing.removeValue(forKey: key)
            XCTAssertNil(DiskDetectionRecordMatch.controls(fromStepParameters: missing), "missing \(key)")
            var malformed = step
            malformed[key] = "not-a-number"
            XCTAssertNil(DiskDetectionRecordMatch.controls(fromStepParameters: malformed), "malformed \(key)")
        }
        var unknownClass = step
        unknownClass["detector_class"] = "oracle"
        XCTAssertNil(DiskDetectionRecordMatch.controls(fromStepParameters: unknownClass))
    }
}

// MARK: - Adoption on open (real AppState.activate)

@MainActor
final class BraggPeakRestoreOnOpenTests: XCTestCase {

    /// A scan crop that fits the demo cube; two of the same size at different
    /// offsets are how the load-specification check is isolated.
    private let cropA = LoadSpecification(scanCrop: AxisCrop(yOffset: 0, xOffset: 0, height: 6, width: 6))
    private let cropB = LoadSpecification(scanCrop: AxisCrop(yOffset: 2, xOffset: 3, height: 6, width: 6))

    private struct Opened {
        var state: AppState
        var record: SessionReplayRecord
        var written: BraggVectors?
    }

    /// Write a sidecar, open the demo cube through the real `activate`.
    /// `loaded` is the view opened; `recorded` the specification the sidecar
    /// was written under; the peak grid is `gridScan` (default: the loaded
    /// view's scan) on a `gridDetector` detector.
    private func open(
        loaded: LoadSpecification = .fullExtent,
        recorded: LoadSpecification = .fullExtent,
        gridScan: (width: Int, height: Int)? = nil,
        gridDetectorDelta: Int = 0,
        stepParameters: [String: String]?? = nil,
        provenance: [String: String]? = nil,
        runParams: DiskDetectionParams = PeakRestoreFixture.params(),
        detector: [String: String] = [:],
        relabelledAs: LoadSpecification? = nil
    ) async throws -> Opened {
        let suite = "mac4dstem.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let locator = SessionSidecarLocator(defaults: defaults)
        let source = DemoFourDDataSource()
        let sourceDescriptor = try await source.discoverPrimaryDataset()
        let view = try LoadView(source: sourceDescriptor, specification: loaded)
        let d = view.descriptor

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BraggPeakRestore-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let sidecar = directory.appendingPathComponent("demo.mac4dstem.h5")
        locator.adopt(sidecar, for: sourceDescriptor)

        let scan = gridScan ?? (width: d.rx, height: d.ry)
        let recordedProvenance = try provenance
            ?? PeakRestoreFixture.provenance(qy: d.qy, qx: d.qx, params: runParams, detector: detector)
        var vectors: BraggVectors?
        if scan.width > 0 {
            vectors = PeakRestoreFixture.vectors(
                scanWidth: scan.width, scanHeight: scan.height, provenance: recordedProvenance
            )
            try BraggVectorEMDWriter.write(
                vectors: try XCTUnwrap(vectors), qWidth: d.qx + gridDetectorDelta, qHeight: d.qy,
                calibration: PixelCalibration(), to: sidecar, loadSpecification: recorded
            )
        }
        let step: [String: String]?
        switch stepParameters {
        case .none:
            step = try PeakRestoreFixture.stepParameters(
                qy: d.qy, qx: d.qx, params: runParams, detector: detector)
        case .some(let explicit): step = explicit
        }
        let record = PeakRestoreFixture.record(step)
        try BraggVectorEMDWriter.mergeCalibration(
            PixelCalibration(), qWidth: d.qx, qHeight: d.qy, to: sidecar,
            loadSpecification: recorded, replayRecord: record
        )
        if let relabelledAs {
            // A later save from another view that carries no vectors (Save
            // Calibration): the sidecar now records that view, the grid rides along.
            try BraggVectorEMDWriter.mergeCalibration(
                PixelCalibration(), qWidth: d.qx, qHeight: d.qy, to: sidecar,
                loadSpecification: relabelledAs, replayRecord: record
            )
        }

        let state = AppState(sessionSidecar: locator)
        let load = state.beginDatasetLoading("Reopening source…")
        await state.activate(descriptor: sourceDescriptor, reader: source,
                             specification: loaded, runInitialAnalysis: false)
        state.finishDatasetLoading(owner: load)
        return Opened(state: state, record: record, written: vectors)
    }

    func testEveryCheckPassingAdoptsTheStoredPeaksBitForBitAndSaysSo() async throws {
        let opened = try await open()
        let state = opened.state
        let restored = try XCTUnwrap(state.resultPresentation.braggVectors,
                                     "Every check passes: the peaks must be adopted")
        let written = try XCTUnwrap(opened.written)
        XCTAssertEqual(restored.totalPeakCount, written.totalPeakCount)
        XCTAssertEqual(state.resultPresentation.braggPeakCount, written.totalPeakCount)
        for index in written.peaks.indices {
            XCTAssertEqual(restored.peaks[index].map(\.x.bitPattern), written.peaks[index].map(\.x.bitPattern))
            XCTAssertEqual(restored.peaks[index].map(\.y.bitPattern), written.peaks[index].map(\.y.bitPattern))
        }
        XCTAssertTrue(state.statusText.hasPrefix("Disks restored from the session — \(SystemMonitor.count(written.totalPeakCount)) peaks (detected "),
                      "Status was: \(state.statusText)")
        XCTAssertTrue(state.hasCurrentBraggVectors,
                      "Restored peaks that the recorded step vouches for are current")
    }

    /// #568: the Bragg panel's warning about a detection stands with its disks after a reopen, so a strain map made from them does
    /// not turn Quantitative. Mutation: the warnings read from this session's summary alone - red.
    func testTheDetectionsWarningsComeBackWithItsDisks() async throws {
        var limited = PeakRestoreFixture.params()
        limited.maxNumPeaks = 1
        let state = try await open(runParams: limited).state
        XCTAssertNotNil(state.resultPresentation.braggVectors, state.statusText)
        XCTAssertNil(state.completedDiskSummary, "no detection ran in this session")
        XCTAssertTrue(state.braggQualityReasons(originKind: .recordedMean).contains { $0.contains("maximum-peak limit") })
    }

    func testRestoringLeavesTheReplayRecordAndTheLearnedDetectorRecordAlone() async throws {
        let opened = try await open()
        let state = opened.state
        XCTAssertNotNil(state.resultPresentation.braggVectors)
        XCTAssertEqual(state.replay.record, opened.record,
                       "Restoring a product must not record or rewrite a recipe step")
        XCTAssertNil(state.learnedDetection.lastClassical,
                     "The learned-detector record is for a completed run, not a restore")
        XCTAssertNil(state.learnedDetection.lastLearned)
        XCTAssertFalse(state.learnedDetection.canCompare)
    }

    func testAScanShapeMismatchLeavesThePeaksNil() async throws {
        let full = try await DemoFourDDataSource().discoverPrimaryDataset()
        let opened = try await open(gridScan: (width: full.rx - 1, height: full.ry))
        XCTAssertNil(opened.state.resultPresentation.braggVectors)
        XCTAssertNil(opened.state.resultPresentation.braggPeakCount)
        XCTAssertTrue(opened.state.statusText.contains("Stored disks not used — they cover a"),
                      "Status was: \(opened.state.statusText)")
    }

    func testADetectorShapeMismatchLeavesThePeaksNil() async throws {
        let opened = try await open(gridDetectorDelta: 2)
        XCTAssertNil(opened.state.resultPresentation.braggVectors)
        XCTAssertTrue(opened.state.statusText.contains("detector, not"),
                      "Status was: \(opened.state.statusText)")
    }

    func testADifferentLoadSpecificationLeavesThePeaksNil() async throws {
        // Same scan and detector shape on both views, so only the
        // specification check can refuse.
        let opened = try await open(loaded: cropA, recorded: cropB)
        XCTAssertNil(opened.state.resultPresentation.braggVectors)
        XCTAssertTrue(opened.state.statusText.contains("different view"),
                      "Status was: \(opened.state.statusText)")
    }

    /// Disks detected on crop A, the sidecar then saved from a same-size crop
    /// B without new disks: the file records B, the grid is still A's. Reopened
    /// at B, every shape matches. Mutation it catches: the grid judged by the
    /// sidecar's view alone (A's disks drawn at B's positions).
    func testDisksCarriedThroughASaveFromASameSizeCropAreNotRestoredThere() async throws {
        let opened = try await open(loaded: cropB, recorded: cropA, relabelledAs: cropB)
        XCTAssertNil(opened.state.resultPresentation.braggVectors, "Status was: \(opened.state.statusText)")
        XCTAssertTrue(opened.state.statusText.contains("different view"),
                      "Status was: \(opened.state.statusText)")
    }

    /// A stamped grid carried through a re-save from its own view still
    /// restores there. Mutation it catches: a carried grid refused everywhere.
    func testAStampedGridCarriedThroughASaveFromItsOwnViewStillRestores() async throws {
        let opened = try await open(loaded: cropA, recorded: cropA, relabelledAs: cropA)
        XCTAssertNotNil(opened.state.resultPresentation.braggVectors, "Status was: \(opened.state.statusText)")
    }

    /// The limit, written down: grid A in a file now recording B, reopened at
    /// A, is still refused by the sidecar view before the grid is read (as it
    /// was before the stamp). Reading it back there would need the recipe to
    /// vouch for A as well.
    func testAGridCarriedThroughASaveFromAnotherViewIsNotRestoredOnItsOwnEither() async throws {
        let opened = try await open(loaded: cropA, recorded: cropA, relabelledAs: cropB)
        XCTAssertNil(opened.state.resultPresentation.braggVectors)
        XCTAssertTrue(opened.state.statusText.contains("different view"), "Status was: \(opened.state.statusText)")
    }

    func testAMissingDiskDetectionStepLeavesThePeaksNil() async throws {
        let opened = try await open(stepParameters: .some(nil))
        XCTAssertNil(opened.state.resultPresentation.braggVectors)
        XCTAssertTrue(opened.state.statusText.contains("no disk-detection step"),
                      "Status was: \(opened.state.statusText)")
    }

    func testProvenanceThatDisagreesWithTheStepLeavesThePeaksNil() async throws {
        let full = try await DemoFourDDataSource().discoverPrimaryDataset()
        var step = try PeakRestoreFixture.stepParameters(qy: full.qy, qx: full.qx)
        step["edge_boundary"] = "21"
        let opened = try await open(stepParameters: .some(step))
        XCTAssertNil(opened.state.resultPresentation.braggVectors)
        XCTAssertTrue(opened.state.statusText.contains("edge_boundary"),
                      "Status was: \(opened.state.statusText)")
    }

    func testPeaksWithoutProvenanceAreNotAdopted() async throws {
        // A grid with no provenance cannot be vouched for by any step.
        let opened = try await open(provenance: [:])
        XCTAssertNil(opened.state.resultPresentation.braggVectors)
    }

    // MARK: - The staleness hole

    func testRestoredPeaksAreJudgedAgainstTheRecordedStepWhileNoKernelExists() async throws {
        let opened = try await open()
        let state = opened.state
        XCTAssertNil(state.probeKernel, "A fresh open has no kernel — the case that read `.current`")
        XCTAssertNotNil(state.resultPresentation.braggVectors)
        XCTAssertFalse(state.diskDetectionSettingsAreStale)

        // The recorded step moves on (another detection would do this): the
        // restored peaks are no longer what the recipe says produced them.
        var moved = try PeakRestoreFixture.stepParameters(qy: state.descriptor!.qy, qx: state.descriptor!.qx)
        moved["min_peak_spacing"] = "61.0"
        state.replay.adopt(PeakRestoreFixture.record(moved),
                           recordedOn: ReplayParameterFrame.of(nil))
        XCTAssertTrue(state.diskDetectionSettingsAreStale,
                      "With no kernel the verdict must still compare — it used to be `.current`")
        XCTAssertFalse(state.hasCurrentBraggVectors)

        // The step is gone entirely.
        state.replay.adopt(PeakRestoreFixture.record(nil), recordedOn: ReplayParameterFrame.of(nil))
        XCTAssertTrue(state.diskDetectionSettingsAreStale)
    }

    func testAKernelBuiltWithOtherSettingsMarksRestoredPeaksStale() async throws {
        let opened = try await open()
        let state = opened.state
        let d = try XCTUnwrap(state.descriptor)
        XCTAssertFalse(state.diskDetectionSettingsAreStale)

        // The same settings and kernel class: still current. The controls
        // were seeded from the recorded step on adoption, so nothing has to
        // be set back by hand (`BraggPeakSeedsControlsOnOpenTests`).
        state.probeKernel = try PeakRestoreFixture.kernel(qy: d.qy, qx: d.qx)
        XCTAssertFalse(state.diskDetectionSettingsAreStale)

        // Other settings: the existing rule marks them stale.
        state.diskDetection.diskParams.edgeBoundary += 1
        XCTAssertTrue(state.diskDetectionSettingsAreStale)
    }

    /// Phase mapping refuses stale peaks as strain and ACOM do, with the same
    /// sentence, and Find Matrix Zone Axis is disabled with that reason
    /// (mac4DSTEM#69). Mutation: either run guard removed (the run fails for
    /// another reason, or runs); the button predicate ignoring staleness (nil
    /// once a physical Q scale is set).
    func testPhaseMappingRefusesStalePeaksLikeStrain() async throws {
        let opened = try await open()
        let state = opened.state
        let d = try XCTUnwrap(state.descriptor)
        state.setManualQPixelSize(0.25)
        state.probeKernel = try PeakRestoreFixture.kernel(qy: d.qy, qx: d.qx)
        XCTAssertFalse(state.diskDetectionSettingsAreStale)
        XCTAssertNil(state.matrixZoneAxisRefusal, "current peaks and a physical Q scale: the fit may run")

        state.diskDetection.diskParams.edgeBoundary += 1
        XCTAssertTrue(state.diskDetectionSettingsAreStale)

        let sentence = "Detection settings changed — run Detect All Disks again before"
        let refusal = try XCTUnwrap(state.matrixZoneAxisRefusal, "the button must be disabled on stale peaks")
        XCTAssertTrue(refusal.hasPrefix(sentence), refusal)

        let run = await state.runPhaseMapping()
        guard case .failed(let why) = run else { return XCTFail("phase mapping ran on stale peaks: \(run)") }
        XCTAssertTrue(why.hasPrefix(sentence), why)

        let fit = await state.findMatrixZoneAxis()
        guard case .failed(let fitWhy) = fit else { return XCTFail("the zone-axis fit ran on stale peaks: \(fit)") }
        XCTAssertEqual(fitWhy, refusal, "the run refuses with the reason the button shows")
    }

    func testTheNoKernelSignatureIsWhatThePeaksRecordAndNothingWithoutPeaks() throws {
        let d = (qy: 32, qx: 32)
        let provenance = try PeakRestoreFixture.provenance(qy: d.qy, qx: d.qx)
        let step = try PeakRestoreFixture.stepParameters(qy: d.qy, qx: d.qx)
        func signature(_ provenance: [String: String]?) -> [String: String]? {
            ProductWorkflow.currentReplaySignature(
                for: .disks, virtualDetectorShape: "annulus",
                aperture: Aperture(centerX: 0, centerY: 0, inner: 0, outer: 1),
                dpcOriginReference: "global center",
                diskKernel: nil, diskParams: DiskDetectionParams(),
                learnedDetectorParameters: [:], strainSignature: [:], acomSignature: nil,
                diskPeaksProvenance: provenance)
        }
        let recorded = SessionReplayRecord.Step(kind: "disk_detection", parameters: step, recorded: Date())
        XCTAssertEqual(ProductWorkflow.stalenessVerdict(
            recordedStep: recorded, currentSignature: signature(provenance), hasProduct: true),
            .current)
        var other = provenance
        other[DiskDetectionParameterID.edgeBoundary.rawValue] = "99"
        XCTAssertEqual(ProductWorkflow.stalenessVerdict(
            recordedStep: recorded, currentSignature: signature(other), hasProduct: true),
            .stale(changedKeys: ["edge_boundary"]))
        XCTAssertEqual(ProductWorkflow.stalenessVerdict(
            recordedStep: nil, currentSignature: signature(provenance), hasProduct: true),
            .stale(changedKeys: []))
        // Peaks that cannot say what made them (no provenance, or a key
        // missing) must read as changed — never as matching by silence.
        var partial = provenance
        partial.removeValue(forKey: "kernel_mode")
        XCTAssertEqual(ProductWorkflow.stalenessVerdict(
            recordedStep: recorded, currentSignature: signature(partial), hasProduct: true),
            .stale(changedKeys: ["kernel_mode"]))
        guard case .stale(let unverifiable) = ProductWorkflow.stalenessVerdict(
            recordedStep: recorded, currentSignature: signature([:]), hasProduct: true) else {
            return XCTFail("Peaks with no provenance must not read as current")
        }
        XCTAssertEqual(unverifiable.count, DiskDetectionRecordMatch.requiredKeys.count)
        XCTAssertNil(signature(nil), "No peaks and no kernel: nothing to compare, as before")
    }
}

// MARK: - The controls after a restore (real AppState.activate)

@MainActor
final class BraggPeakSeedsControlsOnOpenTests: XCTestCase {

    /// Same harness shape as `BraggPeakRestoreOnOpenTests.open`, reduced to
    /// what these tests vary.
    private func open(
        loaded: LoadSpecification = .fullExtent,
        recorded: LoadSpecification = .fullExtent,
        runParams: DiskDetectionParams = PeakRestoreFixture.nonDefaultParams(),
        detector: [String: String] = [:],
        step: [String: String]? = nil
    ) async throws -> AppState {
        let suite = "mac4dstem.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let locator = SessionSidecarLocator(defaults: defaults)
        let source = DemoFourDDataSource()
        let sourceDescriptor = try await source.discoverPrimaryDataset()
        let view = try LoadView(source: sourceDescriptor, specification: loaded)
        let d = view.descriptor
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BraggPeakSeeds-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let sidecar = directory.appendingPathComponent("demo.mac4dstem.h5")
        locator.adopt(sidecar, for: sourceDescriptor)
        try BraggVectorEMDWriter.write(
            vectors: PeakRestoreFixture.vectors(
                scanWidth: d.rx, scanHeight: d.ry,
                provenance: try PeakRestoreFixture.provenance(
                    qy: d.qy, qx: d.qx, params: runParams, detector: detector)),
            qWidth: d.qx, qHeight: d.qy, calibration: PixelCalibration(), to: sidecar,
            loadSpecification: recorded
        )
        let stepParameters = try step ?? PeakRestoreFixture.stepParameters(
            qy: d.qy, qx: d.qx, params: runParams, detector: detector)
        try BraggVectorEMDWriter.mergeCalibration(
            PixelCalibration(), qWidth: d.qx, qHeight: d.qy, to: sidecar,
            loadSpecification: recorded, replayRecord: PeakRestoreFixture.record(stepParameters)
        )
        let state = AppState(sessionSidecar: locator)
        let load = state.beginDatasetLoading("Reopening source…")
        await state.activate(descriptor: sourceDescriptor, reader: source,
                             specification: loaded, runInitialAnalysis: false)
        state.finishDatasetLoading(owner: load)
        return state
    }

    func testAdoptionSeedsTheControlsWithTheSettingsTheDisksWereDetectedWith() async throws {
        let state = try await open()
        XCTAssertNotNil(state.resultPresentation.braggVectors)
        XCTAssertEqual(state.diskDetection.diskParams, PeakRestoreFixture.nonDefaultParams())
        XCTAssertEqual(state.learnedDetection.detectorClass, .classical)
    }

    func testTheSeededControlsKeepTheDisksCurrentOnceAKernelIsBuiltUntilAControlChanges() async throws {
        let state = try await open()
        let d = try XCTUnwrap(state.descriptor)
        XCTAssertNotNil(state.resultPresentation.braggVectors)
        XCTAssertNil(state.probeKernel)
        XCTAssertFalse(state.diskDetectionSettingsAreStale)

        // A kernel of the recorded class, built after the restore: the
        // signature is now rebuilt from the CONTROLS, not from the peaks.
        state.probeKernel = try PeakRestoreFixture.kernel(qy: d.qy, qx: d.qx)
        XCTAssertEqual(ProductWorkflow.stalenessVerdict(
            recordedStep: state.recordedReplayStep(for: .disks),
            currentSignature: state.currentReplaySignature(for: .disks), hasProduct: true),
            .current, "Nothing was changed by the user: the disks must not read as stale")
        XCTAssertFalse(state.diskDetectionSettingsAreStale)
        XCTAssertTrue(state.hasCurrentBraggVectors)

        // The user changes a control: now, and only now, stale.
        state.diskDetection.diskParams.edgeBoundary += 1
        XCTAssertEqual(ProductWorkflow.stalenessVerdict(
            recordedStep: state.recordedReplayStep(for: .disks),
            currentSignature: state.currentReplaySignature(for: .disks), hasProduct: true),
            .stale(changedKeys: ["edge_boundary"]))
    }

    func testALearnedStepSeedsTheDetectorPickerAndThreshold() async throws {
        let state = try await open(detector: [
            "detector_class": "learned", "learned_threshold": "0.37", "learned_model_sha256": "abc"])
        XCTAssertNotNil(state.resultPresentation.braggVectors)
        XCTAssertEqual(state.diskDetection.diskParams, PeakRestoreFixture.nonDefaultParams())
        XCTAssertEqual(state.learnedDetection.detectorClass, .learned)
        XCTAssertEqual(state.learnedDetection.threshold, 0.37)
        // The model hash is a property of the loaded asset, not a control:
        // it is the one key that stays until the model is prepared.
        let d = try XCTUnwrap(state.descriptor)
        state.probeKernel = try PeakRestoreFixture.kernel(qy: d.qy, qx: d.qx)
        XCTAssertEqual(ProductWorkflow.stalenessVerdict(
            recordedStep: state.recordedReplayStep(for: .disks),
            currentSignature: state.currentReplaySignature(for: .disks), hasProduct: true),
            .stale(changedKeys: ["learned_model_sha256"]))
    }

    // MARK: - A refusal leaves the controls alone

    private func expectedUntouchedControls(_ state: AppState) throws -> DiskDetectionParams {
        let d = try XCTUnwrap(state.descriptor)
        return .detectorAdapted(qy: d.qy, qx: d.qx, probeRadius: state.fittedProbeRadius)
    }

    func testARefusalAfterReadingLeavesTheControlsAtTheDetectorDefaults() async throws {
        let full = try await DemoFourDDataSource().discoverPrimaryDataset()
        var step = try PeakRestoreFixture.stepParameters(
            qy: full.qy, qx: full.qx, params: PeakRestoreFixture.nonDefaultParams(),
            detector: ["detector_class": "learned", "learned_threshold": "0.37"])
        step["edge_boundary"] = "21"      // provenance disagrees: refused after the read
        let state = try await open(step: step)
        XCTAssertNil(state.resultPresentation.braggVectors)
        XCTAssertTrue(state.statusText.contains("Stored disks not used"), "Status was: \(state.statusText)")
        XCTAssertEqual(state.diskDetection.diskParams, try expectedUntouchedControls(state))
        XCTAssertNotEqual(state.diskDetection.diskParams, PeakRestoreFixture.nonDefaultParams())
        XCTAssertEqual(state.learnedDetection.detectorClass, .classical)
        XCTAssertEqual(state.learnedDetection.threshold, LearnedDiskDetector.defaultThreshold)
    }

    func testARefusalBeforeReadingLeavesTheControlsAtTheDetectorDefaults() async throws {
        let cropA = LoadSpecification(scanCrop: AxisCrop(yOffset: 0, xOffset: 0, height: 6, width: 6))
        let cropB = LoadSpecification(scanCrop: AxisCrop(yOffset: 2, xOffset: 3, height: 6, width: 6))
        let state = try await open(loaded: cropA, recorded: cropB)
        XCTAssertNil(state.resultPresentation.braggVectors)
        XCTAssertTrue(state.statusText.contains("different view"), "Status was: \(state.statusText)")
        XCTAssertEqual(state.diskDetection.diskParams, try expectedUntouchedControls(state))
    }
}
