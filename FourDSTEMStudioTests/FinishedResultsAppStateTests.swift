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
