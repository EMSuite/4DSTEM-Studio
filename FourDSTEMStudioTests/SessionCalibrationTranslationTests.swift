import XCTest
import DSTEMCore
import DSTEMSession
import DiffractoOrientation
@testable import FourDSTEMStudio

/// P2 wiring pins. The unit gate stayed green across a known-flawed
/// intermediate of `applySessionCalibration`, so the translation carries its
/// own tests: the owner's exact stale-frame case, and the refuter's
/// identity-restore regression case.
final class SessionCalibrationTranslationTests: XCTestCase {

    /// The owner's 2026-09-01 case: sidecar recorded on the whole
    /// 125×125-detector view, cube opened binned 2× (124→62 px). Raw adoption
    /// put the centre at 62.9 on a 62 px detector (the corner BF preset) and
    /// left qSize at half the binned-frame truth.
    func testFullExtentSessionOntoBinnedViewMapsTheOwnersNumbers() throws {
        let source = DatasetDescriptor(
            filePath: "/tmp/au.h5", datasetPath: "/data",
            shape: [100, 84, 125, 125], dtypeDescription: "float32", chunkShape: nil
        )
        let spec = LoadSpecification(detectorBin: 2)
        let view = try LoadView(source: source, specification: spec)
        var saved = PixelCalibration()
        saved.qSize = 0.0199
        saved.qx0Mean = 63.1
        saved.qy0Mean = 62.9
        saved.probeSemiangle = 10

        let out = try XCTUnwrap(SessionCalibrationTranslation.translate(
            saved: saved,
            policy: .decide(session: .fullExtent, loaded: spec),
            view: view, descriptor: view.descriptor
        ))
        let center = try XCTUnwrap(out.center)
        // Half-pixel bin convention: (c − (b−1)/2) / b.
        XCTAssertEqual(center.x, 31.2, accuracy: 0.01, "app x carries qy0")
        XCTAssertEqual(center.y, 31.3, accuracy: 0.01, "app y carries qx0")
        XCTAssertEqual(try XCTUnwrap(out.calibration.qPixelSize), 0.0398,
                       accuracy: 1e-9, "a binned reciprocal pixel is 2× coarser")
        XCTAssertEqual(try XCTUnwrap(out.calibration.probeRadius), 5.0,
                       accuracy: 1e-4, "the probe radius is in detector px")
        XCTAssertEqual(out.calibration.recordedOriginX ?? -1, center.x,
                       accuracy: 0.01,
                       "the recorded origin and the aperture centre must agree")
    }

    /// Refuter correction (2026-09-01): the sidecar WRITER records origin
    /// maps in the LIVE VIEW's frame, so an identity restore of a
    /// scan-cropped session must size the maps against the loaded
    /// descriptor — sizing them against the source silently downgrades
    /// fitted maps to the mean, exactly the quiet-drop class this repo
    /// forbids.
    func testIdentityRestoreOfAScanCroppedSessionKeepsItsFittedMaps() throws {
        let source = DatasetDescriptor(
            filePath: "/tmp/source.h5", datasetPath: "/data",
            shape: [4, 3, 10, 8], dtypeDescription: "float32", chunkShape: nil
        )
        let spec = LoadSpecification(
            scanCrop: AxisCrop(yOffset: 1, xOffset: 1, height: 2, width: 2)
        )
        let view = try LoadView(source: source, specification: spec)
        var saved = PixelCalibration()
        // Maps recorded on the 2×2 CROPPED scan (py4DSTEM shape [R_Nx, R_Ny]).
        saved.originMaps = PixelOriginMaps(
            shape: [2, 2],
            fittedQX: [5.0, 5.1, 5.2, 5.3],
            fittedQY: [4.0, 4.1, 4.2, 4.3]
        )

        let out = try XCTUnwrap(SessionCalibrationTranslation.translate(
            saved: saved,
            policy: .decide(session: spec, loaded: spec),
            view: view, descriptor: view.descriptor
        ))
        XCTAssertTrue(out.restoredMaps,
                      "fitted maps recorded on this very view must survive an identity restore")
        XCTAssertNotNil(out.calibration.origin)
    }
}

// MARK: - v2.5 step 3 negative controls (docs/v2.5-plan.md §9e), written 2026-09-03

@MainActor
final class ProductStatusNegativeControlTests: XCTestCase {
    func testAnUnknownResultKindIsNotReportedQuantitative() {
        let app = AppState()
        XCTAssertNotEqual(app.quantitativeStatus(for: "some_future_kind", units: "nm"), .quantitative,
                          "A kind this build has never heard of must not inherit the strongest claim")
        // #414: with no run in hand nothing says what these were calibrated with.
        XCTAssertEqual(app.quantitativeStatus(for: "strain_exx", units: "1"), .exploratory)
        XCTAssertEqual(app.quantitativeStatus(for: "dpc_magnitude_mrad", units: "mrad"), .exploratory)
        XCTAssertEqual(app.quantitativeStatus(for: "virtual_detector", units: "intensity"), .relative)
        XCTAssertEqual(app.quantitativeStatus(for: "dpc_color", units: ""), .categorical)
    }

    func testAFreshPublishNeverInheritsARestoredBadge() async throws {
        // Control 1: a stale restore triple left behind (the missed-clear
        // case) must not relabel a freshly computed result.
        let app = AppState()
        await app.openDemoFixture(calibrated: true)
        app.navigation.analysisMode = .virtualDetector
        app.publishRestoredProduct(
            kind: "acom_ipf_z", displayName: "Restored IPF (stale)", valueUnits: "categorical",
            payload: .scalar(FloatImage(width: 1, height: 1, pixels: [0])),
            pixelSizeRow: nil, pixelSizeColumn: nil, pixelUnits: nil, provenance: [:])
        _ = await app.runVirtualDetector(quiet: true)
        let product = try XCTUnwrap(app.displayedProduct)
        XCTAssertTrue(product.kind.hasPrefix("virtual_"), product.kind)
        XCTAssertFalse(product.displayName.contains("Restored"), product.displayName)
        XCTAssertEqual(product.quantitativeStatus, .relative)
        XCTAssertEqual(product.valueUnits, "intensity")
        // And a write through the legacy field drops the published product.
        app.resultPresentation.replaceProduct(nil)
        XCTAssertNil(app.resultPresentation.product)
    }

    func testDPCDisplayModesPublishTheirOwnProduct() async throws {
        let app = AppState()
        await app.openDemoFixture(calibrated: true)
        app.navigation.analysisMode = .dpc
        _ = await app.runDPC()
        guard app.resultPresentation.resultImage != nil
                || app.resultPresentation.resultRGBA != nil else {
            throw XCTSkip("DPC produced no result on the demo fixture")
        }
        let first = try XCTUnwrap(app.resultPresentation.product)
        XCTAssertTrue(first.kind.hasPrefix("dpc") || first.kind.hasPrefix("idpc"), first.kind)
        app.dpc.dpcDisplay = .angle
        let angle = try XCTUnwrap(app.resultPresentation.product)
        XCTAssertEqual(angle.kind, "dpc_angle")
        XCTAssertEqual(angle.valueUnits, "rad")
        XCTAssertEqual(angle.quantitativeStatus, .quantitative)
        app.dpc.dpcDisplay = .colorWheel
        let wheel = try XCTUnwrap(app.resultPresentation.product)
        XCTAssertEqual(wheel.quantitativeStatus, .categorical)
        if case .rgba = wheel.payload {} else { XCTFail("colour wheel is an RGBA product") }
    }

    // MARK: - The badge asks the run (#414, #539)

    /// The demo's one-lattice corner with its disks detected, in the Strain room.
    private func readyForStrain() async throws -> AppState {
        let app = AppState()
        var spec = LoadSpecification()
        spec.scanCrop = AxisCrop(yOffset: 0, xOffset: 0, height: 4, width: 4)
        await app.openDemoFixture(calibrated: true, specification: spec)
        app.navigation.analysisMode = .disks
        await app.runDiskDetection()
        XCTAssertNotNil(app.resultPresentation.braggVectors, app.statusText)
        XCTAssertEqual(app.completedDiskSummary?.warnings, [], "fixture: a clean detection")
        app.navigation.analysisMode = .strain
        return app
    }

    /// A fitted origin whose centre of mass scattered by `scatter` px; the fit itself stays on the beam.
    private func installOrigin(scatter: Float, on app: AppState) throws {
        let d = try XCTUnwrap(app.descriptor)
        let count = d.rx * d.ry
        let x = [Float](repeating: Float(d.qx) / 2, count: count)
        let y = [Float](repeating: Float(d.qy) / 2, count: count)
        app.calibrationSession.calibration.probeRadius = 4.5
        app.calibrationSession.calibration.originProvenance = .fitted
        app.calibrationSession.calibration.origin = OriginMaps(
            width: d.rx, height: d.ry,
            measuredX: x.indices.map { x[$0] + ($0 % 2 == 0 ? scatter : -scatter) }, measuredY: y,
            fittedX: x, fittedY: y)
        app.calibrationSession.provenance.suggestsOriginFromBraggPeaks = true
    }

    private func doorResult(_ app: AppState) throws -> [String: Any] {
        try XCTUnwrap(app.agentSnapshot()["result"] as? [String: Any])
    }

    func testStrainOnACalibratedOriginIsQuantitative() async throws {
        let app = try await readyForStrain()
        let outcome = await app.runStrainMapping()
        XCTAssertEqual(outcome, .published, app.statusText)
        let product = try XCTUnwrap(app.displayedProduct)
        XCTAssertEqual(product.quantitativeStatus, .quantitative)
        XCTAssertNil(product.provenance[ProductQuantitativeVerdict.reasonKey])
        // What is saved says that the badge was checked, so a later version need not ask for the run again (#570).
        let rule = ProductQuantitativeVerdict.ruleKey
        XCTAssertEqual(product.provenance[rule], ProductQuantitativeVerdict.checkedRule)
        XCTAssertEqual(app.currentResultPersistenceMetadata.provenance[rule], ProductQuantitativeVerdict.checkedRule)
        XCTAssertEqual(app.scientificBundleMaps()?.first?.provenance[rule], ProductQuantitativeVerdict.checkedRule)
        XCTAssertTrue(ProvenanceKeyLabel.hiddenKeys.contains(rule), "the badge says it; the key is for the file")
        let older = product.removingProvenance([rule])
        XCTAssertTrue(ProductComparison.provenanceDifferences(product, older).isEmpty, "nor is it a difference between two results")
    }

    /// Red before: strain was Quantitative from its kind alone.
    func testStrainWithoutACalibratedOriginSaysWhyItIsNotQuantitative() async throws {
        let app = try await readyForStrain()
        // Building the kernel may calibrate an origin by itself, so the origin is taken away after the detection.
        var bare = Calibration()
        bare.probeRadius = app.calibrationSession.calibration.probeRadius
        app.calibrationSession.calibration = bare
        let outcome = await app.runStrainMapping()
        XCTAssertEqual(outcome, .published, app.statusText)
        let product = try XCTUnwrap(app.displayedProduct)
        XCTAssertEqual(product.quantitativeStatus, .exploratory)
        let reason = try XCTUnwrap(product.provenance[ProductQuantitativeVerdict.reasonKey])
        XCTAssertTrue(reason.contains("origin was not calibrated"), reason)

        let door = try doorResult(app)
        XCTAssertEqual(door["quantitative_status"] as? String, "exploratory")
        XCTAssertEqual(door["quantitative_status_reason"] as? String, app.displayedStatusNote, "the door says what the badge says")
        XCTAssertTrue(app.displayedStatusNote?.contains(reason) == true)
        let bundle = try XCTUnwrap(app.scientificBundleMaps()?.first)
        XCTAssertEqual(bundle.provenance["quantitative_status"], "exploratory")
        XCTAssertNil(bundle.provenance[ProductQuantitativeVerdict.ruleKey])
        XCTAssertNil(product.provenance[ProductQuantitativeVerdict.ruleKey], "only a quantitative needs the mark")
    }

    /// The readiness row reads "Flagged" and the map on that origin wore the green badge. The verdict is the run's: a better
    /// origin afterwards does not promote the old map.
    func testStrainOnAFlaggedOriginIsNotQuantitativeUntilItRunsAgain() async throws {
        let app = try await readyForStrain()
        try installOrigin(scatter: 2, on: app)
        XCTAssertNil(app.calibrationSession.calibration.originFitJudgement, "precondition: flagged, not refused")
        _ = await app.runStrainMapping()
        XCTAssertEqual(app.displayedProduct?.quantitativeStatus, .exploratory)
        XCTAssertTrue(app.displayedStatusNote?.contains("origin is flagged") == true, app.displayedStatusNote ?? "nil")

        try installOrigin(scatter: 0.1, on: app)
        app.applyStrainDisplay()
        XCTAssertEqual(app.displayedProduct?.quantitativeStatus, .exploratory, "the map still stands on the flagged origin")
        _ = await app.runStrainMapping()
        XCTAssertEqual(app.displayedProduct?.quantitativeStatus, .quantitative)
    }

    /// An origin fit over the probe radius gives the app's own judgement as the reason.
    func testARefusedOriginFitIsQuotedAsTheReason() throws {
        let app = AppState()
        var calibration = Calibration()
        calibration.probeRadius = 4.5
        calibration.origin = OriginMaps(width: 2, height: 1, measuredX: [22, 42], measuredY: [32, 32],
                                        fittedX: [32, 32], fittedY: [32, 32])
        let judgement = try XCTUnwrap(calibration.originFitJudgement)
        XCTAssertEqual(app.gates.originReasons(kind: .fittedMaps, calibration: calibration, provenance: CalibrationProvenance()),
                       [judgement])
        XCTAssertEqual(app.gates.originReasons(kind: .manualCentre, calibration: Calibration(),
                                               provenance: CalibrationProvenance()).count, 1, "a typed centre is not a measurement")
        XCTAssertEqual(app.gates.originReasons(kind: .recordedMean, calibration: Calibration(),
                                               provenance: CalibrationProvenance()), [])
    }

    /// The Bragg panel's own warning about the detection reaches the badge of the strain computed from it.
    func testStrainFromAWarnedDetectionIsNotQuantitative() async throws {
        let app = try await readyForStrain()
        let vectors = try XCTUnwrap(app.resultPresentation.braggVectors)
        app.completedDiskSummary = DiskDetectionScanSummary(vectors: vectors, maximumPeaks: 1)
        _ = await app.runStrainMapping()
        XCTAssertEqual(app.displayedProduct?.quantitativeStatus, .exploratory)
        XCTAssertTrue(app.displayedStatusNote?.contains("Disk detection: ") == true, app.displayedStatusNote ?? "nil")
    }

    /// Red before: the angle was Quantitative with no origin and no rotation.
    func testDPCAngleNeedsTheFittedOriginAndTheRotation() async throws {
        let app = AppState()
        await app.openDemoFixture(calibrated: false)
        app.navigation.analysisMode = .dpc
        app.dpc.dpcDisplay = .angle
        _ = await app.runDPC()
        let bare = try XCTUnwrap(app.displayedProduct, app.statusText)
        XCTAssertEqual(bare.kind, "dpc_angle")
        XCTAssertEqual(bare.quantitativeStatus, .exploratory)
        XCTAssertTrue(app.displayedStatusNote?.contains("No fitted origin") == true, app.displayedStatusNote ?? "nil")

        let calibrated = AppState()
        await calibrated.openDemoFixture(calibrated: true)
        calibrated.navigation.analysisMode = .dpc
        calibrated.dpc.dpcDisplay = .angle
        _ = await calibrated.runDPC()
        XCTAssertEqual(calibrated.displayedProduct?.quantitativeStatus, .quantitative)
        calibrated.calibrationSession.calibration.rotationRad = nil
        XCTAssertNil(calibrated.applyDPCDisplay())
        XCTAssertEqual(calibrated.displayedProduct?.quantitativeStatus, .exploratory)
        XCTAssertTrue(calibrated.displayedStatusNote?.contains("rotation is not calibrated") == true)
    }

    /// iDPC in rad passes its own gate on a flagged origin; the badge still says so.
    func testPhysicalIDPCOverAFlaggedOriginIsNotQuantitative() {
        let app = AppState()
        app.comField = [0, 0]
        app.dpc.originReasons = []
        XCTAssertEqual(app.quantitativeStatus(for: "idpc_phase", units: "rad"), .quantitative)
        app.dpc.originReasons = ["The origin is flagged."]
        XCTAssertEqual(app.quantitativeStatus(for: "idpc_phase", units: "rad"), .exploratory)
        let qualitative = app.quantitativeVerdict(for: "idpc_qualitative", units: "detector_px_scan_px")
        XCTAssertEqual(qualitative.status, .relative)
        XCTAssertFalse(qualitative.reasons.isEmpty)
    }

    /// #539: the room's note says how far off the angles are, and that no other phase was measured; the badge of every phase's
    /// angle map quotes the same source. Red before: Quantitative from the Q scale alone.
    func testAnACOMAngleMapIsNotQuantitativeWhileItsAccuracyIsNotKnown() throws {
        let reason = try XCTUnwrap(ACOMAccuracy.angleReason)
        for figure in ["13.6° off on ⟨122⟩", "ot measured for other phases"] {
            XCTAssertTrue(ACOMAccuracy.note.contains(figure))
            XCTAssertTrue(reason.contains(figure))
        }
        for phase in ["au_fcc", "al_fcc"] {
            let app = AppState()
            app.acomSession.lastRunSemantics = ACOMRunSemantics(
                materialModelID: phase, materialDescription: phase,
                scale: ACOMScaleSemantics(invAngstromPerPixel: 0.02, provenance: .measuredInApp),
                qualityReasons: ["The origin is flagged."])
            app.acomSession.orientationMap = OrientationMap(width: 2, height: 2)
            app.acomSession.display = .phi1
            app.changeMode(.acom)
            app.applyACOMDisplay()
            let product = try XCTUnwrap(app.displayedProduct)
            XCTAssertTrue(product.kind.hasSuffix("phi1"), product.kind)
            XCTAssertEqual(product.quantitativeStatus, .exploratory, phase)
            XCTAssertEqual(app.displayedStatusNote, "The origin is flagged. " + reason)
            XCTAssertEqual(try doorResult(app)["quantitative_status_reason"] as? String, app.displayedStatusNote)
        }
    }

    func testAMissingQUnitNeverBecomesAGuessedUnit() {
        var calibration = Calibration()
        calibration.qPixelSize = 0.0146
        calibration.qPixelUnits = nil
        XCTAssertEqual(calibration.diffractionScaleBar.unitLabel, "px",
                       "A known size with an unknown unit is not a calibrated bar")
        XCTAssertEqual(calibration.diffractionScaleBar.perPixel, 1)
        calibration.qPixelUnits = "A^-1"
        XCTAssertEqual(calibration.diffractionScaleBar.unitLabel, "A^-1")
        XCTAssertEqual(calibration.diffractionScaleBar.perPixel, 0.0146)
        calibration.qPixelSize = nil
        XCTAssertEqual(calibration.diffractionScaleBar.unitLabel, "px")
    }
}

// MARK: - v2.5 step 5b: one owner of the operation lifecycle

@MainActor
final class OperationCenterTests: XCTestCase {
    func testAResetOnDatasetChangeClearsTheBusyState() {
        // Plan §10c: two dataset-lifecycle sites reset the controller directly
        // and used to leave `isBusy` true. Now every end goes through the centre.
        let state = AppState()
        let token = state.beginCancellableOperation("Probe", status: "Running…", totalUnits: 10)
        XCTAssertTrue(state.isBusy)
        XCTAssertTrue(state.updateCancellableOperation(token, progress: 0.5, status: "half") == ())
        XCTAssertEqual(state.progress, 0.5)
        state.operationCenter.reset()
        XCTAssertFalse(state.isBusy)
        XCTAssertNil(state.progress)
        XCTAssertFalse(state.isCurrentOperation(token))
    }

    func testOnlyTheCurrentOperationMayReportProgress() {
        let state = AppState()
        let stale = state.beginCancellableOperation("First", status: "…")
        let current = state.beginCancellableOperation("Second", status: "…")
        XCTAssertFalse(state.operationCenter.update(stale, progress: 0.9))
        XCTAssertTrue(state.operationCenter.update(current, progress: 0.25))
        XCTAssertEqual(state.progress, 0.25)
        state.finishCancellableOperation(current)
        XCTAssertFalse(state.isBusy)
    }
}

// MARK: - v2.5 step 6: the IPF map's confidence gate (plan §3 item 2)

final class ReliabilityGateTests: XCTestCase {
    private func map(reliabilities: [Float]) -> OrientationMap {
        let results = reliabilities.map { r -> OrientationResult in
            var result = OrientationResult.empty
            result.templateIndex = 0
            result.score = 1
            result.secondScore = 1 - r
            return result
        }
        var map = OrientationMap(width: results.count, height: 1, symmetry: .cubic)
        map.results = results
        return map
    }

    func testPercentileThresholdAndKeptFraction() {
        let m = map(reliabilities: [0.0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1.0])
        XCTAssertEqual(m.reliabilityThreshold(percentile: 0.1)!, 0.1, accuracy: 1e-6)
        XCTAssertEqual(m.reliabilityThreshold(percentile: 0.5)!, 0.5, accuracy: 1e-6)
        XCTAssertEqual(m.fractionOfMatchedPositions(withReliabilityAtLeast: 0.5)!, 6.0 / 11.0, accuracy: 1e-6)
        XCTAssertNil(map(reliabilities: []).reliabilityThreshold(percentile: 0.1))
    }

    func testMaskedPositionsAreGreyAndUnmaskedKeepTheirColour() {
        let m = map(reliabilities: [0.05, 0.95])
        let open = m.ipfZImage(maskingReliabilityBelow: nil).rgba
        let gated = m.ipfZImage(maskingReliabilityBelow: 0.5).rgba
        XCTAssertEqual(Array(gated[0..<3]), [97, 97, 97], "below the gate: neutral grey")
        XCTAssertEqual(Array(gated[4..<8]), Array(open[4..<8]), "above the gate: unchanged")
        XCTAssertEqual(open.count, 8)
    }
}

// MARK: - v2.5 step 6a: ACOMSession owns the ACOM state

@MainActor
final class ACOMSessionForwardingTests: XCTestCase {
    func testForwardersReadAndWriteTheSession() {
        let state = AppState()
        state.acomSession.quality = .fast
        state.acomSession.customZ = 6
        state.acomSession.reliabilityThreshold = 0.25
        XCTAssertEqual(state.acomSession.quality, .fast)
        XCTAssertEqual(state.acomSession.customZ, 6)
        XCTAssertEqual(state.acomSession.reliabilityThreshold, 0.25)
        state.acomSession.scope = .fullScan
        XCTAssertEqual(state.acomSession.scope, .fullScan)
    }
}
