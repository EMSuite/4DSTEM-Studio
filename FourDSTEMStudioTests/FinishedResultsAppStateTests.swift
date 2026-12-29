//
//  FinishedResultsAppStateTests.swift
//  The list of finished results from a real window's state: what counts as held, what opening one shows, and the agent door's
//  tools. The rules themselves are in FinishedResultTests. Each test names the mutation it catches.
//

import XCTest
import DiffractoOrientation
import DSTEMCore
import DSTEMSession
import ShellMetal
@testable import FourDSTEMStudio

@MainActor
final class FinishedResultsAppStateTests: XCTestCase {

    private func strainMap() -> StrainMap {
        let zero = [Float](repeating: 0, count: 4)
        let diagnostics = StrainFitDiagnostics(
            automaticBasis: false, referenceMaskApplied: false, basisObservationCount: 0, basisSupportCount: 0,
            basisSupportFraction: 0, basisResidualPixels: 0, basisConditionNumber: 1, indexingTolerancePixels: 1,
            localResidualMedianPixels: 0, referenceCandidateCount: 0, referenceRejectedCount: 0)
        return StrainMap(width: 2, height: 2, exx: [0.01, -0.01, 0.02, 0], eyy: zero, exy: zero, theta: zero,
                         mask: [true, true, true, true], localG1x: zero, localG1y: zero, localG2x: zero, localG2y: zero,
                         localResidualPixels: zero, refG1: (x: 1, y: 0), refG2: (x: 0, y: 1),
                         referencePositionCount: 1, indexedFraction: 1, diagnostics: diagnostics)
    }

    private func virtualImage(step: String?) -> DisplayedProduct {
        DisplayedProduct(
            kind: "virtual_annulus", displayName: "Virtual detector", payload: .scalar(FloatImage(width: 2, height: 2, pixels: [1, 2, 3, 4])),
            domain: .scan, sampling: ProductSampling(row: nil, column: nil, units: nil), valueUnits: "intensity",
            quantitativeStatus: .relative, provenance: step.map { ["lineage_step": $0] } ?? [:])
    }

    private func run(_ kind: String, _ parameters: [String: String] = [:], in state: AppState) -> String {
        state.replay.record(kind: kind, parameters: parameters, under: .detectorIdentity)
    }

    /// An origin, disks and strain, with the settings the controls hold now.
    private func windowWithStrain() -> AppState {
        let state = AppState()
        _ = run("calibration_origin", ["method": "fit"], in: state)
        _ = run("disk_detection", in: state)
        _ = run("strain", state.strain.currentReplaySignature, in: state)
        state.strain.publish(strainMap())
        return state
    }

    func testAnEmptyWindowHasNoResults() {
        XCTAssertEqual(AppState().finishedResults, [])
    }

    /// Mutation: the strain map listed without its run, or its own settings read as changed - red.
    func testTheStrainMapIsACurrentResultUntilItsCalibrationChanges() {
        let state = windowWithStrain()
        XCTAssertEqual(state.finishedResults.map(\.mode), [.strain])
        XCTAssertEqual(state.finishedResults[0].changes, [])
        XCTAssertEqual(state.finishedResults[0].isRecorded, true)
        _ = run("calibration_origin", ["method": "manual"], in: state)
        XCTAssertEqual(state.finishedResults[0].changes, [.replaced(.origin)])
        XCTAssertNotNil(state.taskProductState(for: .strain).staleReason, "the sidebar's row agrees")
    }

    /// Without an origin DPC is measured about the detector's centre. Mutation: the point told as a changed origin or as changed
    /// settings, or compared for a run that names no point - red.
    func testADPCMapChangesWithThePointItWasMeasuredAbout() async throws {
        let state = AppState()
        await state.openDemoFixture(calibrated: false)
        state.navigation.analysisMode = .dpc
        let point = state.aperture
        let outcome = await state.runDPC()
        XCTAssertEqual(outcome, .published, state.statusText)
        func changes() throws -> [FinishedResult.Change] {
            try XCTUnwrap(state.finishedResults.first { $0.mode == .dpc }).changes
        }
        XCTAssertEqual(try changes(), [])
        state.aperture.centerX += 4
        XCTAssertEqual(try changes(), [.dpcPoint])
        XCTAssertEqual(FinishedResult.stateSentence(changes: [.dpcPoint], untold: nil), state.taskProductState(for: .dpc).staleReason,
                       "the sidebar's row says the same")
        state.aperture = point
        XCTAssertEqual(try changes(), [])
        // A run of 5.6.0 says nothing about its point, and that is no sign of a change.
        state.dpc.reference = nil
        state.aperture.centerX += 4
        XCTAssertEqual(try changes(), [])
    }

    /// The image a file opens with is made by nobody. Mutation: every held virtual image listed - red.
    func testOnlyAVirtualImageThatWasRunIsAResult() {
        let state = AppState()
        func hold(_ step: String?) {
            state.resultPresentation.holdVirtualImage(.init(product: virtualImage(step: step), epoch: state.datasetSession.epoch,
                                                            aperture: state.aperture, shape: state.resultPresentation.virtualShape))
        }
        hold(nil)
        XCTAssertEqual(state.finishedResults, [])
        hold(run("virtual_detector", in: state))
        XCTAssertEqual(state.finishedResults.map(\.title), ["Virtual image"])
    }

    /// After a reopen the opening pass makes the recipe's image again and records nothing. Mutation: that image listed as one
    /// nobody knows the run of, or not at all - red.
    func testTheRecipesOwnImageMadeAgainOnOpeningIsItsRun() async throws {
        let state = AppState()
        let shape = state.resultPresentation.virtualShape
        let step = run("virtual_detector", Aperture.replayParameters(shape: shape.rawValue, aperture: state.aperture), in: state)
        state.sessionLoadSpecification = state.loadedView.specification
        state.resultPresentation.holdVirtualImage(.init(product: virtualImage(step: nil), epoch: state.datasetSession.epoch,
                                                        aperture: state.aperture, shape: shape))
        let result = try XCTUnwrap(state.finishedResults.first)
        XCTAssertEqual(result.step, step)
        XCTAssertEqual(result.changes, [])
        let picture = try await state.finishedResultPicture(result)
        XCTAssertNotNil(picture)
        await state.openFinishedResult(result)
        XCTAssertEqual(state.resultPresentation.resultImage?.pixels, [1, 2, 3, 4])
    }

    /// A detector crop from the corner keeps every pixel's number, so its image and the full one's have the same recipe. Mutation:
    /// the full view's image credited to the run on the crop - red.
    func testAnImageOfTheFullDetectorIsNotTheRunOnACropOfIt() throws {
        let state = AppState()
        let shape = state.resultPresentation.virtualShape
        let crop = ReplayParameterFrame.detectorReduced(bin: 1, crop: AxisCrop(yOffset: 0, xOffset: 0, height: 48, width: 48))
        let parameters = Aperture.replayParameters(shape: shape.rawValue, aperture: state.aperture)
        _ = state.replay.record(kind: "virtual_detector", parameters: parameters, under: crop)
        state.replay.forgetProducedStep(kind: "virtual_detector")   // as after a reopen: no run of this window made it
        state.sessionLoadSpecification = state.loadedView.specification
        state.resultPresentation.holdVirtualImage(.init(product: virtualImage(step: nil), epoch: state.datasetSession.epoch,
                                                        aperture: state.aperture, shape: shape))
        let result = try XCTUnwrap(state.finishedResults.first { $0.mode == .virtualDetector })
        XCTAssertNil(result.step, "the run on record is the crop's")
    }

    /// Mutation: a saved strain picture on screen kept when the map in memory is opened - red.
    func testOpeningTheHeldMapShowsItsNumbersOverASavedPicture() async throws {
        let state = windowWithStrain()
        state.navigation.analysisMode = .strain
        state.publishRestoredProduct(kind: "strain_exx", displayName: "saved", valueUnits: "strain",
                                     payload: .scalar(FloatImage(width: 2, height: 2, pixels: [9, 9, 9, 9])),
                                     pixelSizeRow: nil, pixelSizeColumn: nil, pixelUnits: nil, provenance: [:])
        await state.openFinishedResult(try XCTUnwrap(state.finishedResults.first))
        XCTAssertEqual(state.navigation.workspaceArea, .map)
        XCTAssertEqual(state.navigation.analysisMode, .strain)
        XCTAssertEqual(state.resultPresentation.product?.origin, .computed)
        XCTAssertEqual(state.resultPresentation.resultImage?.pixels, [0.01, -0.01, 0.02, 0])
    }

    /// Imaging runs the detector again when the image does not fit the controls. Mutation: the room entered first - the image
    /// is gone, red.
    func testOpeningAVirtualImageShowsItAlthoughTheDetectorMoved() async throws {
        let state = windowWithStrain()
        let step = run("virtual_detector", in: state)
        state.resultPresentation.holdVirtualImage(.init(product: virtualImage(step: step), epoch: state.datasetSession.epoch,
                                                        aperture: state.aperture, shape: state.resultPresentation.virtualShape))
        state.aperture.outer += 5
        await state.openFinishedResult(try XCTUnwrap(state.finishedResults.first { $0.mode == .virtualDetector }))
        XCTAssertEqual(state.resultPresentation.resultImage?.pixels, [1, 2, 3, 4])
        XCTAssertNil(state.resultPresentation.imagingEntryRun)
    }

    /// The image is the detector's as it stood. Mutation: the moved detector not said, or the scan step the image landed with
    /// shown as the one in force - red.
    func testAVirtualImageSaysTheDetectorMovedAndOpensAtTheScanStepInForce() async throws {
        let state = AppState()
        let shape = state.resultPresentation.virtualShape
        let step = run("virtual_detector", Aperture.replayParameters(shape: shape.rawValue, aperture: state.aperture), in: state)
        state.resultPresentation.holdVirtualImage(.init(product: virtualImage(step: step), epoch: state.datasetSession.epoch,
                                                        aperture: state.aperture, shape: shape))
        XCTAssertEqual(state.finishedResults[0].changes, [])
        state.aperture.centerX += 3
        XCTAssertEqual(state.finishedResults[0].changes, [.settings])
        state.calibrationSession.calibration.rPixelSize = 2
        state.calibrationSession.calibration.rPixelUnits = "nm"
        await state.openFinishedResult(state.finishedResults[0])
        XCTAssertEqual(state.resultPresentation.product?.sampling, ProductSampling(row: 2, column: 2, units: "nm"))
    }

    /// A preview moves the scope control on to the full scan by itself. Mutation: the scope compared as a setting - red.
    func testAnOrientationPreviewIsATrialAndNotOutdated() throws {
        let state = AppState()
        state.acomSession.modelSelection = .library("au_fcc")
        state.acomSession.scope = .preview
        _ = run("acom", try XCTUnwrap(state.settingsReplaySignature(for: .acom), "a resolved model has a signature"), in: state)
        state.acomSession.orientationMap = OrientationMap(width: 2, height: 2)
        state.acomSession.hasOrientationMap = true
        state.acomSession.lastRunScope = .preview
        state.acomSession.scope = .fullScan
        let preview = try XCTUnwrap(state.finishedResults.first)
        XCTAssertEqual(preview.extent, .preview)
        XCTAssertEqual(preview.changes, [])
    }

    /// Ids repeat from one dataset to the next. Mutation: the held map drawn or opened for an entry of another one - red.
    func testAnEntryOfAnotherDatasetDrawsAndOpensNothing() async throws {
        let state = windowWithStrain()
        let entry = try XCTUnwrap(state.finishedResults.first)
        await state.openDemoFixture(calibrated: true)
        XCTAssertNotEqual(state.datasetSession.epoch, entry.dataset, "precondition")
        _ = run("strain", state.strain.currentReplaySignature, in: state)
        state.strain.publish(strainMap())
        let mode = state.navigation.analysisMode
        let picture = try await state.finishedResultPicture(entry)
        XCTAssertNil(picture)
        await state.openFinishedResult(entry)
        XCTAssertEqual(state.navigation.analysisMode, mode)
    }

    /// Mutation: the view the session file records not asked - red.
    func testASessionOfAnotherViewIsSaid() {
        let state = AppState()
        let picture = SessionResultDescriptor(
            id: "result_strain_exx", kind: "strain_exx", displayName: "ε_xx", valueUnits: "", width: 2, height: 2,
            storage: .scalarFloat32, pixelSizeRow: nil, pixelSizeColumn: nil, pixelUnits: nil,
            provenance: ["lineage_step": run("strain", in: state)])
        state.sessionInventory = SessionSidecarInventory(
            hasSidecar: true, hasBraggVectors: false, hasCalibration: false, results: [picture], currentResultID: nil)
        XCTAssertNil(state.finishedResults.first?.untold)
        state.sessionLoadSpecification = LoadSpecification(scanCrop: AxisCrop(yOffset: 0, xOffset: 0, height: 2, width: 2))
        XCTAssertEqual(state.finishedResults.first?.untold, FinishedResultList.otherView)
        XCTAssertEqual(state.finishedResults.first?.extent, .region)
    }

    /// The recipe keeps the numbers of the binned view it was made on. Mutation: the replayed image not found, or a map just
    /// made at full extent called older than its settings - red.
    func testAReplayAtFullExtentIsComparedWithTheRecipeCarriedOver() throws {
        let state = AppState()
        let binned = ReplayParameterFrame.detectorReduced(bin: 2, crop: nil)
        let shape = state.resultPresentation.virtualShape
        let step = SessionReplayRecord.Step(
            kind: "virtual_detector", parameters: Aperture.replayParameters(shape: shape.rawValue, aperture: state.aperture),
            recorded: Date())
        _ = state.replay.record(kind: step.kind, parameters: step.parameters, under: binned)
        let transform = try XCTUnwrap(binned.sourceTransform)
        guard case .success(let carried) = ReplayRecordFrameMap.map(step, through: transform),
              case .success(.virtualDetector(_, let full)) = ReplayPlanner.parse(carried) else { return XCTFail("carried over") }
        state.aperture = full
        state.replay.forgetProducedStep(kind: step.kind)
        state.resultPresentation.holdVirtualImage(.init(product: virtualImage(step: nil), epoch: state.datasetSession.epoch,
                                                        aperture: full, shape: shape))
        XCTAssertEqual(state.finishedResults.map(\.mode), [.virtualDetector])
        XCTAssertEqual(state.finishedResults.first?.changes, [])
        XCTAssertNil(state.finishedResults.first?.step, "the run on record is the smaller view's")
        _ = state.replay.record(kind: "dpc", parameters: ["origin_reference": "global center"], under: .detectorIdentity)
        XCTAssertEqual(state.replay.parameterFrame, .mixed, "precondition")
        XCTAssertEqual(state.finishedResults.map(\.mode), [.virtualDetector], "a later run on this view does not take it away")
    }

    /// Mutation: the quality field left on, so the residual shows under the strain map's name - red.
    func testOpeningAResultShowsTheMapNotItsQualityField() async throws {
        let state = windowWithStrain()
        state.resultPresentation.inspectQualityField = true
        await state.openFinishedResult(state.finishedResults[0])
        XCTAssertFalse(state.resultPresentation.inspectQualityField)
    }

    /// Another voltage is said, a cleared rotation too; with a missing voltage (a session file does not keep a typed one) the
    /// rest is compared and the voltage is said to be unknown. A stage that is gone, as
    /// after fitting the aberrations again, is neither named nor opened. Mutation: an incomplete calibration read as
    /// no change, or the remembered stage trusted - red.
    func testAParallaxRunIsJudgedByItsImagingConditionsAndShowsAStageItHolds() async throws {
        let state = AppState()
        await state.openDemoFixture(calibrated: true)
        if state.calibrationSession.acceleratingVoltage == nil { state.calibrationSession.acceleratingVoltage = 80 }
        if state.calibrationSession.calibration.rotationRad == nil { state.calibrationSession.calibration.rotationRad = 0 }
        state.changeMode(.ptychography)
        let outcome = await state.prepareParallaxPreview()
        XCTAssertEqual(outcome, .published, state.statusText)
        func parallax() throws -> FinishedResult { try XCTUnwrap(state.finishedResults.first { $0.mode == .ptychography }) }
        XCTAssertEqual(try parallax().changes, [])

        let voltage = try XCTUnwrap(state.calibrationSession.acceleratingVoltage)
        state.calibrationSession.acceleratingVoltage = voltage + 20
        XCTAssertEqual(try parallax().changes, [.imagingConditions])
        state.calibrationSession.acceleratingVoltage = nil
        XCTAssertEqual(try parallax().changes, [])
        XCTAssertFalse(try parallax().isRecorded)
        XCTAssertEqual(try parallax().stateSentence, "No voltage is set, so whether it changed since this was made cannot be told.")
        let rotation = state.calibrationSession.calibration.rotationRad
        state.calibrationSession.calibration.rotationRad = 0.5
        XCTAssertEqual(try parallax().changes, [.imagingConditions], "the other values are compared without a voltage")
        state.calibrationSession.calibration.rotationRad = nil
        state.calibrationSession.acceleratingVoltage = voltage
        XCTAssertEqual(try parallax().changes, [.imagingConditions], "a cleared rotation is another one")
        state.calibrationSession.calibration.rotationRad = rotation
        XCTAssertNil(try parallax().stateSentence)

        state.phaseContrast.parallaxResultProduct = .correctedPhase
        XCTAssertEqual(try parallax().caption, ParallaxResultProduct.preprocess.rawValue)
        let picture = try await state.finishedResultPicture(try parallax())
        XCTAssertNotNil(picture)
        await state.openFinishedResult(try parallax())
        XCTAssertEqual(state.resultPresentation.product?.kind, "parallax_preprocess")
    }

    /// Mutation: the picture drawn from another map, or on the sequential colours - red.
    func testTheHeldMapDrawsItsPicture() async throws {
        let state = windowWithStrain()
        let picture = try await state.finishedResultPicture(try XCTUnwrap(state.finishedResults.first))
        let expected = FinishedResultPicture.picture(of: .scalar(FloatImage(width: 2, height: 2, pixels: [0.01, -0.01, 0.02, 0]), .rdbu))
        XCTAssertEqual(picture?.rgba, expected?.rgba)
        XCTAssertNotNil(picture)
    }

    /// Mutation: a value the door cannot write as JSON, or a tool not registered - red.
    func testTheDoorListsTheResults() throws {
        let entries = windowWithStrain().finishedResults.map(\.agentEntry)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(["results": entries]))
        XCTAssertEqual(entries.first?["title"] as? String, "Strain")
        XCTAssertEqual(entries.first?["current"] as? Bool, true)
        let names = Set(Mac4DSTEMAgentDoor.allTools.map(\.name))
        XCTAssertTrue(names.isSuperset(of: ["list_results", "get_result_thumbnail", "open_result"]))
    }
}
