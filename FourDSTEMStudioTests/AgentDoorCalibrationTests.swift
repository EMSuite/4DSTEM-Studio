//
//  AgentDoorCalibrationTests.swift
//  The agent door's calibration tools (App/AgentDoor/AgentDoorCalibration.swift, issue #208), asked through a real door over MCP:
//  the typed scales and voltage land as Prepare's fields put them, and the measured steps start as their buttons do.
//

import XCTest
import DSTEMCore
import DSTEMSession
import ShellAgentDoor
@testable import FourDSTEMStudio

@MainActor
final class AgentDoorCalibrationTests: XCTestCase {

    private var door: AgentDoor!
    private var defaultsSuite = ""
    private let session = URLSession(configuration: .ephemeral)

    override func setUp() async throws {
        defaultsSuite = "agent-door-calibration-tests-\(UUID().uuidString)"
        door = AgentDoor(appName: "mac4DSTEM", appVersion: "test", preferredPort: 0, defaults: try XCTUnwrap(UserDefaults(suiteName: defaultsSuite)))
        door.register(Mac4DSTEMAgentDoor.tools + Mac4DSTEMAgentDoor.runTools + Mac4DSTEMAgentDoor.kernelTools
                      + Mac4DSTEMAgentDoor.calibrationTools)
        door.setEnabled(true)
        for _ in 0..<250 where door.status == .starting { try await Task.sleep(for: .milliseconds(20)) }
        guard case .listening = door.status else { return XCTFail("the door did not open: \(String(describing: door.status))") }
    }

    override func tearDown() async throws {
        door?.setEnabled(false)
        door = nil
        UserDefaults().removePersistentDomain(forName: defaultsSuite)
    }

    private func call(_ name: String, _ arguments: [String: Any] = [:]) async throws -> (refused: Bool, text: String) {
        guard case .listening(let port) = door.status else { throw XCTSkip("door not open") }
        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/mcp")))
        request.httpMethod = "POST"
        request.setValue("Bearer \(door.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": name, "arguments": arguments],
        ])
        let (data, _) = try await session.data(for: request)
        let answer = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let result = try XCTUnwrap(answer["result"] as? [String: Any])
        let text = ((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
        return (result["isError"] as? Bool ?? true, text)
    }

    private var demoCrop: LoadSpecification {
        var spec = LoadSpecification()
        spec.scanCrop = AxisCrop(yOffset: 0, xOffset: 0, height: 4, width: 4)
        return spec
    }

    private func object(_ text: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], text)
    }

    func testTheToolsWaitForThePersonAndForADataset() async throws {
        let state = AppState()
        door.enroll(state) { [weak state] in state?.agentSummary() ?? [:] }
        let gated = try await call("set_calibration", ["voltage_kv": 200])
        XCTAssertTrue(gated.refused)
        XCTAssertTrue(gated.text.contains("Let agents run analyses"), gated.text)
        door.runsAllowed = true
        let empty = try await call("run_calibration", ["step": "origin"])
        XCTAssertTrue(empty.refused)
        XCTAssertTrue(empty.text.contains("no dataset"), empty.text)
        XCTAssertNil(state.calibrationSession.acceleratingVoltage)
        withExtendedLifetime(state) {}
    }

    /// #348: a beam centre by hand comes through set_calibration, x and y together, as Prepare's typed origin; the detector's own
    /// tool never moves it.
    func testABeamCentreByHandIsSetCalibrationsOriginXAndY() async throws {
        let state = AppState()
        await state.openDemoFixture(specification: demoCrop)
        XCTAssertTrue(state.hasDataset, state.statusText)
        door.enroll(state) { [weak state] in state?.agentSummary() ?? [:] }
        door.runsAllowed = true
        let half = try await call("set_calibration", ["origin_x": 30])
        XCTAssertTrue(half.refused)
        XCTAssertTrue(half.text.contains("together"), half.text)
        let set = try await call("set_calibration", ["origin_x": 30.5, "origin_y": 31.25])
        XCTAssertFalse(set.refused, set.text)
        let calibration = state.calibrationSession.calibration
        XCTAssertEqual(calibration.originProvenance, .manual)
        let reference = calibration.referenceOrigin(detectorQX: 64, detectorQY: 64)
        XCTAssertEqual(reference.kind, .manualCentre)
        XCTAssertEqual(reference.x, 30.5); XCTAssertEqual(reference.y, 31.25)
    }

    /// #275: the R–Q rotation and transpose by hand, py4DSTEM's QR_rotation (degrees) and QR_flip, as Prepare's typed rotation;
    /// get_window reads both back in the same convention. Mutation: set_calibration without the rotation parameters, or the
    /// door writing the typed angle unnegated - red.
    func testATypedRotationIsSetCalibrationsQRRotationAndFlip() async throws {
        let state = AppState()
        await state.openDemoFixture(specification: demoCrop)
        XCTAssertTrue(state.hasDataset, state.statusText)
        door.enroll(state) { [weak state] in state?.agentSummary() ?? [:] }
        door.runsAllowed = true
        state.calibrationSession.calibration.rotationRad = nil   // whatever the demo brings: no rotation in force

        let flipOnly = try await call("set_calibration", ["qr_flip": true])
        XCTAssertTrue(flipOnly.refused, "a flip with no angle typed or measured has nothing to flip against")
        XCTAssertTrue(flipOnly.text.contains("qr_rotation_deg"), flipOnly.text)

        let set = try await call("set_calibration", ["qr_rotation_deg": 15, "qr_flip": true])
        XCTAssertFalse(set.refused, set.text)
        let stored = try XCTUnwrap(state.calibrationSession.calibration.rotationRad)
        XCTAssertEqual(RQRotationConvention.displayDegrees(fromApp: stored), 15, accuracy: 1e-4)
        XCTAssertEqual(state.calibrationSession.calibration.transposeQR, true)
        XCTAssertEqual(state.calibrationSession.provenance.rotation, .manual)
        let calibration = try XCTUnwrap(try object(set.text)["calibration"] as? [String: Any])
        XCTAssertEqual(try XCTUnwrap(calibration["qr_rotation_deg"] as? Double), 15, accuracy: 1e-4)
        XCTAssertEqual(calibration["qr_flip"] as? Bool, true)

        // The angle alone keeps the transpose in force; the flip alone keeps the angle.
        _ = try await call("set_calibration", ["qr_rotation_deg": -20])
        XCTAssertEqual(state.calibrationSession.calibration.transposeQR, true)
        _ = try await call("set_calibration", ["qr_flip": false])
        XCTAssertEqual(state.calibrationSession.calibration.transposeQR, false)
        XCTAssertEqual(RQRotationConvention.displayDegrees(fromApp: try XCTUnwrap(state.calibrationSession.calibration.rotationRad)),
                       -20, accuracy: 1e-4)
    }

    /// Mutation: a unit is applied after its size (the size lands in the old unit), or a field is skipped - red.
    func testTypedScalesLandAsPreparesFieldsPutThem() async throws {
        let state = AppState()
        await state.openDemoFixture(specification: demoCrop)
        XCTAssertTrue(state.hasDataset, state.statusText)
        door.enroll(state) { [weak state] in state?.agentSummary() ?? [:] }
        door.runsAllowed = true

        let badUnit = try await call("set_calibration", ["q_pixel_size": 0.3, "q_units": "furlong"])
        XCTAssertTrue(badUnit.refused)
        XCTAssertTrue(badUnit.text.contains("q_units"), badUnit.text)

        let set = try await call("set_calibration", ["q_pixel_size": 0.25, "q_units": "mrad", "voltage_kv": 300,
                                                     "r_pixel_size": 4.5, "r_units": "A"])
        XCTAssertFalse(set.refused, set.text)
        let calibration = state.calibrationSession.calibration
        XCTAssertEqual(calibration.qPixelSize, 0.25)
        XCTAssertEqual(calibration.qPixelUnits, "mrad")
        XCTAssertEqual(state.calibrationSession.provenance.qScale, .manual)
        XCTAssertEqual(calibration.rPixelSize, 4.5)
        XCTAssertEqual(calibration.rPixelUnits, "Å")
        XCTAssertEqual(state.calibrationSession.acceleratingVoltage, 300)
        XCTAssertTrue(state.activityLog.messages.contains { $0.contains("An agent set the calibration:") && $0.contains("voltage_kv 300") },
                      "the Output says the agent typed it: \(state.activityLog.messages.suffix(3))")
        let answered = try XCTUnwrap(try object(set.text)["calibration"] as? [String: Any])
        XCTAssertEqual(answered["q_pixel_size"] as? Double, 0.25)
        XCTAssertEqual(answered["accelerating_voltage_kv"] as? Double, 300)

        let unitOnly = try await call("set_calibration", ["q_units": "1/A"])
        XCTAssertFalse(unitOnly.refused, unitOnly.text)
        XCTAssertEqual(state.calibrationSession.calibration.qPixelUnits, "Å⁻¹", "the unit alone changes, as the picker does")
        XCTAssertEqual(state.calibrationSession.calibration.qPixelSize, 0.25)
        withExtendedLifetime(state) {}
    }

    /// Mutation: run_calibration does not start the step, or ignores the annulus - red.
    func testTheMeasuredStepsStartAsTheirButtonsDo() async throws {
        let state = AppState()
        await state.openDemoFixture(specification: demoCrop)
        door.enroll(state) { [weak state] in state?.agentSummary() ?? [:] }
        door.runsAllowed = true

        // origin_from_bragg_peaks no longer refuses without a detection: it runs Detect All Disks first, as the row's button
        // (#511, OriginSpotPatternTests).
        let innerBefore = state.calibrationSession.ellipseFitInnerRadius   // the open sets it from the detector's size
        let annulus = try await call("run_calibration", ["step": "ellipse", "fit_inner_px": 30, "fit_outer_px": 20])
        XCTAssertTrue(annulus.refused, "an inner radius above the outer is refused")
        XCTAssertEqual(state.calibrationSession.ellipseFitInnerRadius, innerBefore, "and nothing was changed")

        state.calibrationSession.calibration.origin = nil   // whatever the file carried: the fit below must make it
        let origin = try await call("run_calibration", ["step": "origin"])
        XCTAssertFalse(origin.refused, origin.text)
        XCTAssertEqual(try object(origin.text)["started"] as? String, "origin")
        for _ in 0..<500 where !state.calibrationSession.calibration.hasFittedOrigin || state.isBusy {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(state.calibrationSession.calibration.hasFittedOrigin, "Calibrate Origin ran: \(state.statusText)")
        XCTAssertNotNil(state.calibrationSession.calibration.probeRadius)

        // fit_over (#452): a point is refused and leaves the panel as it was; a region starts the step and is what it is fitted over.
        state.realSpaceShape = .point
        let point = try await call("run_calibration", ["step": "origin", "fit_over": "selected_region"])
        XCTAssertTrue(point.refused, point.text)
        XCTAssertTrue(point.text.contains("region_shape"), point.text)
        XCTAssertEqual(state.calibrationSession.originFitScope, .wholeScan)
        state.realSpaceShape = .rectangle
        state.realSpaceRadius = 1
        state.selectedScan = ScanPos(x: 1, y: 1)
        let region = try await call("run_calibration", ["step": "origin", "fit_over": "selected_region"])
        XCTAssertFalse(region.refused, region.text)
        for _ in 0..<500 where state.calibrationSession.calibration.origin?.fitRegion == nil || state.isBusy {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(state.agentCalibration["origin_fit_region_positions"] as? Int, 9, state.statusText)

        // Flip 180° turns the measured rotation by half a turn and says both angles.
        state.calibrationSession.calibration.rotationRad = nil
        let noRotation = try await call("run_calibration", ["step": "flip_rotation_180"])
        XCTAssertTrue(noRotation.refused, "nothing to flip")
        state.calibrationSession.calibration.rotationRad = 0.2
        let flipped = try await call("run_calibration", ["step": "flip_rotation_180"])
        XCTAssertFalse(flipped.refused, flipped.text)
        XCTAssertEqual(try XCTUnwrap(state.calibrationSession.calibration.rotationRad), 0.2 - .pi, accuracy: 1e-5)
        let answer = try object(flipped.text)
        let before = try XCTUnwrap(answer["rotation_deg_before"] as? Double), after = try XCTUnwrap(answer["rotation_deg_after"] as? Double)
        XCTAssertEqual(abs(before - after), 180, accuracy: 1e-3)
        withExtendedLifetime(state) {}
    }
}
