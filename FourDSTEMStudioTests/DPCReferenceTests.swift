//
//  DPCReferenceTests.swift
//  #626: without fitted origins DPC subtracts one point from every position, and another point shifts every value. The run, the
//  picture and a replay name the point; before, they said "global center" and a moved detector changed the map unnoticed.
//

import XCTest
import DSTEMCore
import DSTEMSession
@testable import FourDSTEMStudio

@MainActor
final class DPCReferenceTests: XCTestCase {
    private let first = Aperture(centerX: 30, centerY: 33, inner: 0, outer: 8), second = Aperture(centerX: 34, centerY: 31, inner: 0, outer: 8)

    /// A demo scan without any origin, DPC measured about `first`, or another detector's centre.
    private func measured(_ specification: LoadSpecification = .fullExtent, about aperture: Aperture? = nil) async throws -> AppState {
        let state = AppState()
        await state.openDemoFixture(calibrated: false, specification: specification)
        XCTAssertFalse(state.calibrationSession.calibration.hasFittedOrigin, "precondition")
        state.navigation.analysisMode = .dpc
        state.aperture = aperture ?? first
        let outcome = await state.runDPC()
        XCTAssertEqual(outcome, .published, state.statusText)
        return state
    }

    /// Mutation: record the reference's name alone, or drop the point from the product's provenance - red.
    func testTheRunThePictureAndTheStatusNameThePoint() async throws {
        let state = try await measured()
        let step = try XCTUnwrap(state.replay.record.steps.first { $0.kind == "dpc" })
        XCTAssertEqual(step.parameters, ["origin_reference": "global center", "origin_x_px": "30.0", "origin_y_px": "33.0"])
        for display in DPCDisplayMode.allCases {
            state.dpc.dpcDisplay = display
            let product = try XCTUnwrap(state.resultPresentation.product, "\(display)")
            XCTAssertEqual(product.provenance["dpc_origin_x_px"], "30.0", "\(display)")
            XCTAssertEqual(product.provenance["dpc_origin_y_px"], "33.0", "\(display)")
        }
        XCTAssertTrue(state.statusText.contains("measured about the point x"), state.statusText)
    }

    func testFittedOriginsNameNoPoint() async throws {
        let state = AppState()
        await state.openDemoFixture(calibrated: true)
        state.navigation.analysisMode = .dpc
        let outcome = await state.runDPC()
        XCTAssertEqual(outcome, .published, state.statusText)
        XCTAssertEqual(state.replay.record.steps.first { $0.kind == "dpc" }?.parameters, ["origin_reference": "calibrated origins"])
        XCTAssertNil(state.resultPresentation.product?.provenance["dpc_origin_x_px"])
        state.aperture = second
        XCTAssertEqual(state.taskProductState(for: .dpc), .current, "the detector plays no part once origins are fitted")
    }

    /// Mutation: compare the reference's name alone - the map reads current while a new run gives other values.
    func testAMovedDetectorMakesTheMapOutOfDateAndMovingBackDoesNot() async throws {
        let state = try await measured()
        XCTAssertEqual(state.taskProductState(for: .dpc), .current)
        state.aperture = second
        XCTAssertEqual(state.taskProductState(for: .dpc).staleReason,
                       "Measured about another point than a new run would use: the origin set in Prepare or, without one, the virtual "
                           + "detector's centre. Check that this point is on the direct beam, then run this task again.")
        state.aperture = first
        XCTAssertEqual(state.taskProductState(for: .dpc), .current)
        state.aperture.outer = 12
        XCTAssertEqual(state.taskProductState(for: .dpc), .current, "the radii take no part")
    }

    /// A run of 5.6.0 or older says nothing about its point: that is no sign of a change.
    func testARunThatNamesNoPointIsNotCalledOutOfDate() {
        let recorded = SessionReplayRecord.Step(kind: "dpc", parameters: ["origin_reference": "global center"], recorded: Date())
        let now = DPCReference.point(.init(x: 30, y: 33)).replayParameters
        XCTAssertEqual(ProductWorkflow.stalenessVerdict(recordedStep: recorded, currentSignature: now, hasProduct: true), .current)
        XCTAssertEqual(ProductWorkflow.stalenessVerdict(
            recordedStep: recorded, currentSignature: DPCReference.fittedOrigins.replayParameters, hasProduct: true),
            .stale(changedKeys: ["origin_reference"]))
    }

    /// The detector is a control of the run, so a rewind puts it back; its radii take no part and stay. Mutation: restore nothing for
    /// DPC - the next run is measured about the second point, not the one the rewind went back to.
    func testARewindPutsTheDetectorBackOnTheRunsPoint() async throws {
        let state = try await measured()
        let field = try XCTUnwrap(state.comField)
        let run = try XCTUnwrap(state.replay.producedStep["dpc"])
        state.recordExportRun(format: "png", fileName: "dpc.png", productKind: try XCTUnwrap(state.displayedProduct?.kind), productStep: run)
        state.aperture = Aperture(centerX: second.centerX, centerY: second.centerY, inner: 0, outer: 12)
        _ = await state.runDPC()
        XCTAssertNotEqual(state.replay.producedStep["dpc"], run, "precondition: the exported run is kept beside the new one")
        let refusal = await state.rewindLineage(to: run)
        XCTAssertNil(refusal)
        XCTAssertEqual(state.aperture, Aperture(centerX: first.centerX, centerY: first.centerY, inner: 0, outer: 12))
        XCTAssertEqual(state.taskProductState(for: .dpc).staleReason, ProductWorkflow.otherDPCPointReason, "the map is the second run's")
        let outcome = await state.runDPC()
        XCTAssertEqual(outcome, .published, state.statusText)
        XCTAssertEqual(state.comField, field)
    }

    /// iDPC refuses a field that is not finite, and the field of the run before is gone. Mutation: forget nothing before the display -
    /// the next picture or save names the run before.
    func testARunWithoutAPictureCreditsNoEarlierRun() async throws {
        let state = try await measured()
        XCTAssertNotNil(state.replay.producedStep["dpc"], "precondition")
        state.dpc.dpcDisplay = .idpc
        guard case .failed = await state.runDPC(about: .init(x: .nan, y: 33)) else { return XCTFail("iDPC drew a field that is not finite") }
        XCTAssertNil(state.resultPresentation.product)
        XCTAssertNil(state.replay.producedStep["dpc"])
    }

    /// The point of a binned recipe comes back through a mapping that rounds. Mutation: compare the texts - out of date after a replay.
    func testRoundingInTheLastDigitIsNoOtherPoint() {
        let now = DPCReference.point(.init(x: 28.5, y: 34.5)).replayParameters
        for (x, differs) in [("28.500002", false), ("28.51", true), ("no number", true)] {
            XCTAssertEqual(ReplayContract.differs("origin_x_px", recorded: ["origin_x_px": x], current: now), differs, x)
        }
    }

    /// Mutation: replay about the point in force (`runDPC(replaying:)` without `about:`) - the field differs by the detector's move.
    func testAReplayMeasuresAboutTheRecordedPoint() async throws {
        var crop = LoadSpecification()
        crop.scanCrop = AxisCrop(yOffset: 2, xOffset: 3, height: 6, width: 6)
        let state = try await measured(crop)
        state.aperture = second
        await state.promoteAndReplayRecipe()
        XCTAssertNil(state.replayRun.haltReason)
        guard case .succeeded = state.replayRun.steps.first?.outcome else {
            return XCTFail("\(String(describing: state.replayRun.steps.first?.outcome))")
        }
        let replayed = try XCTUnwrap(state.comField)

        let direct = try await measured()
        XCTAssertEqual(replayed, try XCTUnwrap(direct.comField), "the whole scan about the recorded point")
        direct.aperture = second
        _ = await direct.runDPC()
        XCTAssertNotEqual(replayed, try XCTUnwrap(direct.comField), "precondition: another point gives another field")
    }

    /// The recipe's point is in the pixels of the view it was made on, the field's in those of the view it was replayed on.
    /// Mutation: judge the row by the recorded point, or leave the detector where the reopen put it - out of date right after the run.
    func testAMapReplayedFromABinnedDetectorIsUpToDate() async throws {
        var binned = LoadSpecification()
        binned.detectorBin = 2
        let state = try await measured(binned, about: Aperture(centerX: 14, centerY: 17, inner: 0, outer: 4))
        XCTAssertEqual(state.taskProductState(for: .dpc), .current, "precondition")
        await state.promoteAndReplayRecipe()
        XCTAssertNil(state.replayRun.haltReason)
        XCTAssertEqual(state.dpc.reference, .point(.init(x: 28.5, y: 34.5)))
        XCTAssertEqual(state.aperture.centerX, 28.5)
        XCTAssertEqual(state.aperture.centerY, 34.5)
        XCTAssertEqual(state.taskProductState(for: .dpc), .current)
    }

    /// A reopened session holds no field and does not put the detector back: nothing says that the point changed.
    /// Mutation: compare the record's point with the detector as the open left it - every reopen reads out of date.
    func testAReopenedRecordIsNotJudgedByTheDetector() async {
        let state = AppState()
        await state.openDemoFixture(calibrated: false)
        var record = SessionReplayRecord()
        record.record(kind: "dpc", parameters: DPCReference.point(.init(x: 30, y: 33)).replayParameters, at: Date(timeIntervalSince1970: 0))
        state.replay.adopt(record, recordedOn: .detectorIdentity)
        XCTAssertNotEqual(state.aperture.centerX, 30, "precondition")
        XCTAssertNil(state.comField, "precondition")
        XCTAssertEqual(state.taskProductState(for: .dpc), .current)
    }
}
