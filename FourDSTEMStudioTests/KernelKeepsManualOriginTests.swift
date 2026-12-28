//
//  KernelKeepsManualOriginTests.swift
//  #364: Build Kernel measures a missing probe radius without replacing an origin set by hand; #584: so does the R–Q rotation;
//  #610: both leave an origin from the file or a session as it is, too.
//

import XCTest
import DSTEMCore
import DSTEMSession
@testable import FourDSTEMStudio

@MainActor
final class KernelKeepsManualOriginTests: XCTestCase {

    /// Mutation it catches: `ensureProbeRadius` running Calibrate Origin for a hand-set origin (red: the provenance turns
    /// `.fitted` and the typed x moves).
    func testBuildKernelKeepsAHandSetOrigin() async throws {
        let state = AppState()
        var spec = LoadSpecification()
        spec.scanCrop = AxisCrop(yOffset: 0, xOffset: 0, height: 4, width: 4)
        await state.openDemoFixture(specification: spec)
        XCTAssertTrue(state.hasDataset, state.statusText)
        state.calibrationSession.calibration.probeRadius = nil
        state.setManualOrigin(x: 33.5, y: 26)
        XCTAssertEqual(state.calibrationSession.calibration.originProvenance, .manual)

        state.navigation.analysisMode = .disks
        await state.generateProbeKernel()

        XCTAssertEqual(state.calibrationSession.calibration.originProvenance, .manual, state.statusText)
        XCTAssertEqual(state.calibrationSession.calibration.recordedOriginX, 33.5)
        XCTAssertEqual(state.calibrationSession.calibration.recordedOriginY, 26)
        let radius = try XCTUnwrap(state.calibrationSession.calibration.probeRadius, state.statusText)
        XCTAssertGreaterThan(radius, 0)
        XCTAssertEqual(state.calibrationSession.provenance.probe, .measuredInApp)
        XCTAssertNotNil(state.probeKernel, state.statusText)
    }

    /// #584, seen on a public EMPAD scan: Use Detector Centre as Origin, then Measure R–Q Rotation, and the flagged fit was back.
    /// Mutation it catches: the rotation running Calibrate Origin for a hand-set origin (red: maps, and provenance `.fitted`).
    func testMeasureRotationKeepsAHandSetOrigin() async throws {
        let state = AppState()
        var spec = LoadSpecification()
        spec.scanCrop = AxisCrop(yOffset: 0, xOffset: 0, height: 4, width: 4)
        await state.openDemoFixture(specification: spec)
        await state.calibrateOrigin()
        XCTAssertTrue(state.calibrationSession.calibration.hasFittedOrigin, state.statusText)
        state.setManualOrigin(x: 33.5, y: 26)

        await state.calibrateRotation()

        let calibration = state.calibrationSession.calibration
        XCTAssertEqual(calibration.originProvenance, .manual, state.statusText)
        XCTAssertFalse(calibration.hasFittedOrigin)
        XCTAssertEqual(calibration.recordedOriginX, 33.5)
        XCTAssertEqual(calibration.recordedOriginY, 26)
        XCTAssertNotNil(state.lastRotationResult, "the rotation ran on the hand-set centre: \(state.statusText)")
    }

    private func demoCorner() async -> AppState {
        let state = AppState()
        var spec = LoadSpecification()
        spec.scanCrop = AxisCrop(yOffset: 0, xOffset: 0, height: 4, width: 4)
        await state.openDemoFixture(specification: spec)
        state.calibrationSession.calibration.origin = nil
        state.calibrationSession.calibration.recordedOriginX = 31.5
        state.calibrationSession.calibration.recordedOriginY = 32.5
        state.calibrationSession.calibration.originProvenance = .sessionMean
        return state
    }

    private func assertTheSessionsOrigin(_ state: AppState, line: UInt = #line) {
        let calibration = state.calibrationSession.calibration
        XCTAssertEqual(calibration.originProvenance, .sessionMean, state.statusText, line: line)
        XCTAssertFalse(calibration.hasFittedOrigin, line: line)
        XCTAssertEqual(calibration.recordedOriginX, 31.5, line: line)
        XCTAssertEqual(calibration.recordedOriginY, 32.5, line: line)
    }

    /// #610: a session that kept only the mean origin. Before, both ran Calibrate Origin and put a new fit in its place without a
    /// word. Mutation: either condition back on the hand-set origin alone - red.
    func testKernelAndRotationKeepASessionsOrigin() async throws {
        let state = await demoCorner()
        state.calibrationSession.calibration.probeRadius = nil
        state.navigation.analysisMode = .disks
        await state.generateProbeKernel()
        assertTheSessionsOrigin(state)
        XCTAssertNotNil(state.calibrationSession.calibration.probeRadius, state.statusText)
        XCTAssertNotNil(state.probeKernel, state.statusText)

        await state.calibrateRotation()
        assertTheSessionsOrigin(state)
        XCTAssertNotNil(state.lastRotationResult, state.statusText)
    }

    /// #610: an origin map that came without its probe radius stays, too.
    func testBuildKernelKeepsARestoredOriginMap() async throws {
        let state = await demoCorner()
        await state.calibrateOrigin()
        let map = try XCTUnwrap(state.calibrationSession.calibration.origin, state.statusText)
        state.calibrationSession.calibration.originProvenance = .sessionMaps
        state.calibrationSession.calibration.probeRadius = nil
        state.navigation.analysisMode = .disks
        await state.generateProbeKernel()
        XCTAssertEqual(state.calibrationSession.calibration.originProvenance, .sessionMaps, state.statusText)
        XCTAssertEqual(state.calibrationSession.calibration.origin?.fittedX, map.fittedX)
        XCTAssertNotNil(state.calibrationSession.calibration.probeRadius, state.statusText)
    }

    /// Without any origin both still measure one.
    func testWithoutAnOriginTheRotationFitsOne() async throws {
        let state = await demoCorner()
        state.calibrationSession.calibration.recordedOriginX = nil
        state.calibrationSession.calibration.recordedOriginY = nil
        state.calibrationSession.calibration.originProvenance = .geometricDefault
        await state.calibrateRotation()
        XCTAssertTrue(state.calibrationSession.calibration.hasFittedOrigin, state.statusText)
    }
}
