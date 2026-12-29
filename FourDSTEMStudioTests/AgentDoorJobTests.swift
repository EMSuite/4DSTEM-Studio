//
//  AgentDoorJobTests.swift
//  #518: a recipe handed to the agent door as one job (App/AgentDoor/AgentDoorJobs.swift). When a step counts as done and what counts
//  as a failure, then a real list of steps through a real door on the demo.
//

import XCTest
import DSTEMCore
import DSTEMSession
import ShellAgentDoor
@testable import FourDSTEMStudio

@MainActor
final class AgentDoorJobTests: XCTestCase {
    /// `running`, `finished` or the failure's words.
    private func words(_ step: AgentStepState) -> String {
        switch step {
        case .running: "running"
        case .finished: "finished"
        case .failed(let why): why
        }
    }

    private func standing(_ state: AppState, _ answer: [String: Any]) -> String {
        words(Mac4DSTEMAgentDoor.stepState(of: state, after: answer))
    }

    private func end(_ state: AppState, _ id: Int) async throws {
        for _ in 0..<500 where (state.agentFinishedRunID ?? 0) < id { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertGreaterThanOrEqual(state.agentFinishedRunID ?? 0, id, "run \(id) did not finish")
    }

    /// A step waits for its own run, and a run that failed or was refused is not success.
    /// Mutation: a run's outcome dropped, or `busy` asked instead of the run - red.
    func testAStepWaitsForItsRunAndKeepsItsFailure() async throws {
        let state = AppState()
        XCTAssertEqual(standing(state, ["phase": "changed"]), "finished", "a tool that starts nothing is done when it answers")

        let good = state.agentRun("good") { try? await Task.sleep(for: .milliseconds(30)) }
        XCTAssertFalse(state.agentBusy, "busy alone would call it done")
        XCTAssertEqual(standing(state, ["run_id": good]), "running")
        try await end(state, good)
        XCTAssertEqual(standing(state, ["run_id": good]), "finished")

        let refused = state.agentRunWithOutcome("refused") { .failed("Mark one phase as the matrix first.") }
        try await end(state, refused)
        XCTAssertEqual(standing(state, ["run_id": refused]), "Mark one phase as the matrix first.")
        XCTAssertNotEqual(standing(state, ["run_id": good]), "finished", "a run whose end nobody read is not called good")
    }

    /// The same error twice is two failures. Mutation: errors told apart by their words - red at the second.
    func testTheSameErrorTwiceFailsTwice() async throws {
        let state = AppState()
        for _ in 0..<2 {
            let id = state.agentRun("open_file") { state.present(SimpleError("The file cannot be read.")) }
            try await end(state, id)
            XCTAssertTrue(standing(state, ["run_id": id]).contains("cannot be read"), standing(state, ["run_id": id]))
        }
    }

    /// Stop in the window ends the job, and get_window says cancelled; a run that published before Stop reached it is done.
    /// Mutation: `noteAgentRunStopped` left out of `cancelActiveOperation` - red.
    func testStopInTheWindowIsNotSuccess() async throws {
        let state = AppState()
        func stopped(_ outcome: AnalysisRunOutcome?) async throws -> Int {
            let id = state.agentRunWithOutcome("run") {
                let token = state.beginCancellableOperation("run", status: "Running…")
                defer { state.finishCancellableOperation(token) }
                state.cancelActiveOperation()
                return outcome
            }
            try await end(state, id)
            return id
        }
        let id = try await stopped(nil)
        XCTAssertEqual(standing(state, ["run_id": id]), "It was stopped in the window.")
        XCTAssertEqual(state.agentLastRun?.json["state"] as? String, "cancelled")
        let late = try await stopped(.published)
        XCTAssertEqual(standing(state, ["run_id": late]), "finished")
    }

    /// A 4D file opened from a window with only a spectrum image goes to a new window: the job must not go on with this one's data.
    /// Mutation: the note on the run left out - red.
    func testAFileThatOpenedInANewWindowStopsTheJob() async throws {
        let state = AppState()
        let id = state.agentRun("open_file") { state.agentLastRun?.openedNewWindow = true }
        try await end(state, id)
        XCTAssertTrue(standing(state, ["run_id": id]).contains("new window"), standing(state, ["run_id": id]))
    }

    /// preprocess is done when its file is written, and with open_after when that file is open.
    func testAWrittenFileIsFollowedToItsOpen() async throws {
        let state = AppState()
        let answer: [String: Any] = ["writing": "small.h5"]
        state.agentLastExport = AgentExportOutcome(file: "small.h5", state: .writing)
        XCTAssertEqual(standing(state, answer), "running")
        state.agentLastExport = AgentExportOutcome(file: "small.h5", state: .failed, error: "The disk is full.")
        XCTAssertEqual(standing(state, answer), "The disk is full.")
        state.agentLastExport = AgentExportOutcome(file: "small.h5", state: .written)
        XCTAssertEqual(standing(state, answer), "finished")
        let id = state.agentRun("open_file") { state.present(SimpleError("The file cannot be read.")) }
        state.agentLastExport = AgentExportOutcome(file: "small.h5", state: .written, openRunID: id)
        XCTAssertEqual(standing(state, answer), "running")
        try await end(state, id)
        XCTAssertTrue(standing(state, answer).contains("cannot be read"), standing(state, answer))
    }

    /// The list runs in order on the demo through the door: the origin is measured before the position is shown, and the pattern read
    /// after it is that position's. Mutation: the host not set, or select_scan_position done at its answer - red.
    func testAListOfStepsRunsOnTheDemo() async throws {
        let suite = "agent-door-job-tests-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let door = AgentDoor(appName: "mac4DSTEM", appVersion: "test", preferredPort: 0, defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        door.register(Mac4DSTEMAgentDoor.allTools)
        door.jobHost = Mac4DSTEMAgentDoor.jobHost
        door.runsAllowed = true
        door.setEnabled(true)
        defer { door.setEnabled(false) }
        for _ in 0..<250 where door.status == .starting { try await Task.sleep(for: .milliseconds(20)) }
        guard case .listening(let port) = door.status else { return XCTFail("the door did not open: \(String(describing: door.status))") }

        let state = AppState()
        await state.openDemoFixture()
        XCTAssertGreaterThan(try XCTUnwrap(state.descriptor, state.statusText).rx, 1)
        state.patternDisplayMode = .current
        door.enroll(state) { [weak state] in state?.agentSummary() ?? [:] }

        let started = try await call(door, port, "run_steps", ["steps": [
            ["tool": "run_calibration", "arguments": ["step": "origin"]],
            ["tool": "select_scan_position", "arguments": ["x": 1, "y": 0]],
            ["tool": "get_detected_disks"],
        ]])
        let id = try XCTUnwrap(started["job_id"] as? String, "\(started)")
        var job: [String: Any] = [:]
        for _ in 0..<600 {
            job = try await call(door, port, "get_job", ["job_id": id])
            if job["state"] as? String != "running" { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(job["state"] as? String, "finished", "\(job)")
        XCTAssertTrue(state.calibrationSession.calibration.hasFittedOrigin)
        let steps = try XCTUnwrap(job["steps"] as? [[String: Any]])
        XCTAssertEqual(steps.count, 3)
        let disks = try XCTUnwrap(steps.last?["answer"] as? [String: Any], "\(job)")
        XCTAssertEqual(disks["ready"] as? Bool, true)
        XCTAssertEqual((disks["pattern_scan_position"] as? [String: Any])?["x"] as? Int, 1)
    }

    /// #573: a tool that changes the detection is done when the shown pattern's disks are the new ones.
    /// Mutation: the wait asks for a scan position in the answer, or the old disks count as ready - red.
    func testAChangedDetectionIsWaitedFor() async throws {
        let state = AppState()
        await state.openDemoFixture()
        state.navigation.analysisMode = .disks
        await state.generateProbeKernel()
        for _ in 0..<500 where !state.agentPatternReady { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(state.agentPatternReady, "precondition: \(state.statusText)")
        let answer: [String: Any] = ["disk_detection": ["min_peak_spacing": 25], "ready": false]
        state.agentDetectsShownPattern()
        XCTAssertEqual(standing(state, answer), "running")
        for _ in 0..<500 where !state.agentPatternReady { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(standing(state, answer), "finished")
        // These tools load no pattern, so they never wait for one. Mutation: the whole of agentPatternReady is awaited - red.
        state.selectedScan = ScanPos(x: 2, y: 1)
        state.currentPatternScan = nil
        state.navigation.analysisMode = .strain
        XCTAssertFalse(state.agentPatternReady, "precondition")
        XCTAssertEqual(standing(state, answer), "finished")
        XCTAssertEqual(standing(AppState(), answer), "finished", "a window without a dataset")
    }

    private func call(_ door: AgentDoor, _ port: UInt16, _ name: String, _ arguments: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/mcp")))
        request.httpMethod = "POST"
        request.setValue("Bearer \(door.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": name, "arguments": arguments],
        ])
        let (data, _) = try await URLSession.shared.data(for: request)
        let answer = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let result = try XCTUnwrap(answer["result"] as? [String: Any], "\(answer)")
        let text = ((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
        XCTAssertFalse(result["isError"] as? Bool ?? false, text)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], text)
    }
}
