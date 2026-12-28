//
//  PtychographyReplayTests.swift
//  Single-slice ptychography in the replay record: the run records a step from
//  what it ran with, the step parses back to the same plan (also through a
//  detector re-reference), the replay's calibration check refuses a session
//  whose calibration differs, and a replayed run records nothing.
//

import XCTest
import DSTEMCore
import DSTEMSession
@testable import FourDSTEMStudio

@MainActor
final class PtychographyReplayTests: XCTestCase {

    private typealias Plan = ReplayStepPlan.PtychographyReplayPlan

    private let settings = Plan.Settings(
        iterations: 3, stepSize: 0.25, normalizationMinimum: 0.5, fixProbe: false, constrainObjectAmplitude: true,
        purePhaseObject: false, fixProbeCenterOfMass: true, constrainProbeAmplitude: false,
        probeAmplitudeRadius: 0.4, probeAmplitudeWidth: 0.1, defocusAngstrom: -600, c12aAngstrom: 35, c12bAngstrom: -20)

    private func physical(reciprocal: Double = 0.0125, energyEV: Double = 80_000, originQX: Double = 30,
                          originQY: Double = 31.5, rotation: Double = 0.2, transpose: Bool = false)
        -> ParallaxPhysicalCalibration {
        ParallaxPhysicalCalibration(
            scanSamplingAngstrom: 0.5, reciprocalSamplingInvAngstrom: reciprocal, energyEV: energyEV,
            wavelengthAngstrom: 0.0418, originQX: originQX, originQY: originQY, rotationRad: rotation,
            transpose: transpose)
    }

    private func step(_ parameters: [String: String]) -> SessionReplayRecord.Step {
        SessionReplayRecord.Step(kind: "ptychography", parameters: parameters, recorded: Date(timeIntervalSince1970: 0))
    }

    private struct NotAPtychographyPlan: Error {}

    private func plan(from parameters: [String: String]) throws -> Plan {
        guard case .ptychography(let plan) = try ReplayPlanner.parse(step(parameters)).get() else {
            throw NotAPtychographyPlan()
        }
        return plan
    }

    func testTheRecordedStepParsesBackToWhatRan() throws {
        let recorded = Plan.recordedParameters(settings: settings, probeRadiusPixels: 9, calibration: physical())
        let parsed = try plan(from: recorded)
        XCTAssertEqual(parsed.settings, settings)
        XCTAssertEqual(parsed.probeRadiusPixels, 9)
        XCTAssertEqual(parsed.calibration, Plan.Calibration(physical()))
        XCTAssertNil(parsed.calibrationRefusal(against: physical()), "the calibration the run used agrees with itself")
    }

    /// A rehearsal on a ×2-binned, cropped detector: the probe radius and the
    /// origin move into the source frame, the Q sampling halves, the rest stays.
    func testADetectorReReferenceMovesThePixelNumbersAndKeepsTheRest() throws {
        let recorded = Plan.recordedParameters(settings: settings, probeRadiusPixels: 9, calibration: physical())
        let mapped = try ReplayRecordFrameMap.map(step(recorded), through: .viewToSource(bin: 2, xOffset: 3, yOffset: 5)).get()
        let parsed = try plan(from: mapped.parameters)
        let transform = ReplayFrameTransform.viewToSource(bin: 2, xOffset: 3, yOffset: 5)
        XCTAssertEqual(parsed.probeRadiusPixels, 18)
        XCTAssertEqual(parsed.calibration.reciprocalSamplingInvAngstrom, 0.0125 / 2)
        XCTAssertEqual(parsed.calibration.originQY, Double(transform.positionX(31.5)), "the column moves with the x offset")
        XCTAssertEqual(parsed.calibration.originQX, Double(transform.positionY(30)), "the row moves with the y offset")
        XCTAssertEqual(parsed.settings, settings)
        XCTAssertEqual(parsed.calibration.scanSamplingAngstrom, 0.5)
        XCTAssertEqual(parsed.calibration.energyEV, 80_000)
    }

    func testTheReplayRefusesASessionWhoseCalibrationDiffers() throws {
        let parsed = try plan(from: Plan.recordedParameters(settings: settings, probeRadiusPixels: 9,
                                                            calibration: physical()))
        XCTAssertNil(parsed.calibrationRefusal(against: physical(reciprocal: 0.0125 * (1 + 5e-5))),
                     "a Q sampling inside ACOM's derivation tolerance is the same calibration")
        let q = try XCTUnwrap(parsed.calibrationRefusal(against: physical(reciprocal: 0.0125 * 1.01)))
        XCTAssertTrue(q.contains("Q sampling"), q)
        let kv = try XCTUnwrap(parsed.calibrationRefusal(against: physical(energyEV: 300_000)))
        XCTAssertTrue(kv.contains("300 kV"), kv)
        let rotation = try XCTUnwrap(parsed.calibrationRefusal(against: physical(rotation: 0.2 + .pi)))
        XCTAssertTrue(rotation.contains("rotation"), rotation)
        XCTAssertNotNil(parsed.calibrationRefusal(against: physical(transpose: true)))
        let origin = try XCTUnwrap(parsed.calibrationRefusal(against: physical(originQY: 31.6)))
        XCTAssertTrue(origin.contains("origin"), origin)
        XCTAssertNil(parsed.calibrationRefusal(against: physical(originQY: 31.5 + 1e-4)))
    }

    func testTheSettingsRoundTripThroughTheControls() {
        let controls = PtychographySettings()
        controls.apply(settings)
        XCTAssertEqual(controls.replaySettings, settings)
    }

    /// Red before the record: the run published and recorded nothing, so a
    /// promote dropped the reconstruction silently. The step carries what ran,
    /// the run says `.published`, the staleness signature agrees with the step
    /// until a control moves, and a replayed run records nothing.
    func testTheRunRecordsItsStepAndAReplayedRunDoesNot() async throws {
        let state = AppState()
        await state.openDemoFixture(calibrated: true)
        if state.calibrationSession.acceleratingVoltage == nil { state.calibrationSession.acceleratingVoltage = 80 }
        if state.calibrationSession.calibration.rotationRad == nil { state.calibrationSession.calibration.rotationRad = 0 }
        state.changeMode(.singleslicePtychography)
        state.ptychography.iterations = 1
        state.ptychography.defocusAngstrom = -600

        let outcome = await state.runSingleslicePtychography()
        XCTAssertEqual(outcome, .published, state.statusText)
        let recorded = try XCTUnwrap(state.replay.record.steps.first { $0.kind == "ptychography" },
                                     "the run recorded no step")
        let parsed = try plan(from: recorded.parameters)
        XCTAssertEqual(parsed.settings, state.ptychography.replaySettings)
        XCTAssertEqual(parsed.probeRadiusPixels, state.calibrationSession.calibration.probeRadius, "the calibrated probe's")
        XCTAssertNotEqual(parsed.probeRadiusPixels, state.aperture.outer, "not the virtual detector's")
        XCTAssertNil(state.replayPtychographyCalibrationRefusal(parsed), "the session's own calibration agrees")

        XCTAssertEqual(ProductWorkflow.stalenessVerdict(
            recordedStep: state.recordedReplayStep(for: .singleslicePtychography),
            currentSignature: state.currentReplaySignature(for: .singleslicePtychography), hasProduct: true), .current)
        // #574: another virtual detector changes nothing here. Red before: its outer radius was the probe's.
        state.aperture.outer += 3
        XCTAssertEqual(ProductWorkflow.stalenessVerdict(
            recordedStep: state.recordedReplayStep(for: .singleslicePtychography),
            currentSignature: state.currentReplaySignature(for: .singleslicePtychography), hasProduct: true), .current)
        state.ptychography.typedProbeRadiusPixels = 6
        XCTAssertEqual(ProductWorkflow.stalenessVerdict(
            recordedStep: state.recordedReplayStep(for: .singleslicePtychography),
            currentSignature: state.currentReplaySignature(for: .singleslicePtychography), hasProduct: true),
            .stale(changedKeys: ["probe_radius_px"]))
        state.ptychography.typedProbeRadiusPixels = nil
        state.ptychography.iterations = 2
        XCTAssertEqual(ProductWorkflow.stalenessVerdict(
            recordedStep: state.recordedReplayStep(for: .singleslicePtychography),
            currentSignature: state.currentReplaySignature(for: .singleslicePtychography), hasProduct: true),
            .stale(changedKeys: ["iterations"]))

        let voltage = state.calibrationSession.acceleratingVoltage
        state.calibrationSession.acceleratingVoltage = (voltage ?? 80) + 100
        let refusal = try XCTUnwrap(state.replayPtychographyCalibrationRefusal(parsed))
        XCTAssertTrue(refusal.contains("accelerating voltage"), refusal)
        state.calibrationSession.acceleratingVoltage = voltage

        let before = state.replay.record
        let replayed = await state.runSingleslicePtychography(replaying: true)
        XCTAssertEqual(replayed, .published, state.statusText)
        XCTAssertEqual(state.replay.record, before, "a replayed run records nothing")
    }

    /// #574: without a radius the run says what is missing and starts nothing; one typed in the task is what the run takes, and
    /// the calibration stays without one. Mutation: the run falls back to the virtual detector's radius - red.
    func testTheRunNeedsAProbeRadiusAndTakesTheTypedOne() async throws {
        let state = AppState()
        await state.openDemoFixture(calibrated: true)
        if state.calibrationSession.acceleratingVoltage == nil { state.calibrationSession.acceleratingVoltage = 80 }
        if state.calibrationSession.calibration.rotationRad == nil { state.calibrationSession.calibration.rotationRad = 0 }
        state.changeMode(.singleslicePtychography)
        state.ptychography.iterations = 1
        state.calibrationSession.calibration.probeRadius = nil
        guard case .failed(let reason) = await state.runSingleslicePtychography() else { return XCTFail(state.statusText) }
        XCTAssertTrue(reason.contains("needs the probe radius"), reason)
        XCTAssertNil(state.phaseContrast.singleslicePtychography)
        XCTAssertFalse(ProductWorkflow.mayRun(.singleslicePtychography, readiness: state.productWorkflowReadiness, isBusy: false))

        state.ptychography.typedProbeRadiusPixels = 5
        XCTAssertTrue(ProductWorkflow.mayRun(.singleslicePtychography, readiness: state.productWorkflowReadiness, isBusy: false))
        let outcome = await state.runSingleslicePtychography()
        XCTAssertEqual(outcome, .published, state.statusText)
        let recorded = try XCTUnwrap(state.replay.record.steps.first { $0.kind == "ptychography" })
        XCTAssertEqual(recorded.parameters["probe_radius_px"], "5.0")
        XCTAssertNil(state.calibrationSession.calibration.probeRadius)
    }

    /// #587: a measured radius far from the one the convergence angle, voltage and Q scale give is named, and that one is offered
    /// for this task only. 200 kV, 1 mrad and 0.01 Å⁻¹/px give 3.99 px. Red before: the run took 2.6 px without a word.
    /// More than half the detector is said and not offered. Mutation: the comparison turned round (used and expected), or the offer
    /// made past the limit the run refuses - red.
    func testARadiusFarFromTheOpticsIsNamedAndTheirsOffered() throws {
        let state = AppState()
        let session = state.calibrationSession
        session.calibration.qPixelSize = 0.01
        session.calibration.qPixelUnits = "A^-1"
        session.calibration.probeRadius = 2.6
        XCTAssertNil(state.ptychographyExpectedRadiusOffer(), "without a convergence angle nothing is expected")
        session.acceleratingVoltage = 200
        session.convergenceSemiAngleMrad = 1

        let offer = try XCTUnwrap(state.ptychographyExpectedRadiusOffer(locale: Locale(identifier: "en_US_POSIX")))
        let optics = try XCTUnwrap(offer.radius)
        XCTAssertEqual(optics, 3.987, accuracy: 0.002)
        XCTAssertEqual(offer.note, "This radius is 35\u{00A0}% below the 3.99\u{00A0}px that the convergence angle, voltage and Q scale "
            + "give. A disk of uneven brightness can measure too small.")
        XCTAssertEqual(state.ptychographyProbeRadius, 2.6, "the measured radius stays until the person takes the other")
        session.provenance.probe = .manual
        XCTAssertFalse(try XCTUnwrap(state.ptychographyExpectedRadiusOffer()).note.contains("uneven"), "2.6 px typed in Prepare")
        session.provenance.probe = nil
        state.ptychography.typedProbeRadiusPixels = optics
        XCTAssertEqual(state.ptychographyProbeRadius, optics)
        XCTAssertEqual(session.calibration.probeRadius, 2.6, "the calibration is not touched")
        XCTAssertNil(state.ptychographyExpectedRadiusOffer())

        state.ptychography.typedProbeRadiusPixels = 6
        let above = try XCTUnwrap(state.ptychographyExpectedRadiusOffer()).note
        XCTAssertTrue(above.contains("50\u{00A0}% above"), above)
        XCTAssertFalse(above.contains("uneven"), above)
        state.ptychography.typedProbeRadiusPixels = nil
        session.calibration.probeRadius = 4.4
        XCTAssertNil(state.ptychographyExpectedRadiusOffer(), "10 % off is within the tolerance")
        session.calibration.probeRadius = nil
        XCTAssertEqual(try XCTUnwrap(state.ptychographyExpectedRadiusOffer()).radius, optics, "none measured")
        // 20 mrad here is 79.7 px, more than half of 128: the field and the run refuse it, so it is said and not offered.
        state.descriptor = DatasetDescriptor(filePath: "/synthetic/radius.h5", datasetPath: "/data", shape: [2, 2, 128, 128],
                                             dtypeDescription: "uint16", chunkShape: nil)
        session.convergenceSemiAngleMrad = 20
        let tooLarge = try XCTUnwrap(state.ptychographyExpectedRadiusOffer())
        XCTAssertNil(tooLarge.radius)
        XCTAssertTrue(tooLarge.note.contains("more than half the detector"), tooLarge.note)
    }

    /// A rewind to an earlier ptychography run puts its controls and its probe
    /// radius back, as a rewind does for detection, strain and ACOM; the later
    /// run's product then reads stale. Red before: `preparedRestore` returned no write for
    /// a ptychography node, so the controls stayed the later run's. Mutation it catches: dropping the restore.
    func testARewindPutsTheRecordedPtychographyControlsBack() async throws {
        let state = AppState()
        await state.openDemoFixture()
        var later = settings
        later.iterations = 7; later.stepSize = 0.5; later.defocusAngstrom = -200; later.fixProbe = true
        XCTAssertNotEqual(later, settings, "precondition")
        let p1 = state.replay.record(
            kind: "ptychography",
            parameters: Plan.recordedParameters(settings: settings, probeRadiusPixels: 9, calibration: physical()),
            under: .detectorIdentity)
        // A run that published keeps its node; without a product the next run would replace it in place.
        state.replay.markProduct(step: p1, as: "ptychography")
        let p2 = state.replay.record(
            kind: "ptychography",
            parameters: Plan.recordedParameters(settings: later, probeRadiusPixels: 12, calibration: physical()),
            under: .detectorIdentity)
        XCTAssertNotEqual(p1, p2)
        state.ptychography.apply(later)
        state.aperture.inner = 0
        state.aperture.outer = 12

        let refusal = await state.rewindLineage(to: p1)
        XCTAssertNil(refusal, state.statusText)
        XCTAssertEqual(state.ptychography.replaySettings, settings, "every control is the earlier run's")
        XCTAssertEqual(state.ptychographyProbeRadius, 9, "and so is the probe radius")
        XCTAssertEqual(state.aperture.outer, 12, "the virtual detector is another task's")
        // The reconstruction in memory is the later run's (p2 made it): judged by p2's settings against the
        // restored controls, it reads stale, as a strain map does after a rewind.
        XCTAssertNotEqual(ProductWorkflow.stalenessVerdict(
            recordedStep: state.recordedReplayStep(for: .singleslicePtychography),
            currentSignature: state.currentReplaySignature(for: .singleslicePtychography), hasProduct: true), .current,
            "the later run's product reads stale against the restored controls")
    }
}
