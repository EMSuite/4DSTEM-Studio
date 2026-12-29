//
//  AgentDoorSaveSessionTests.swift
//  #576 through the agent door: save_session keeps the maps as File > Save Session does and says how it ended, get_window names what the
//  file holds and what it does not, and an open that would lose results is refused until the agent saves or discards them.
//

import XCTest
import DSTEMCore
import DSTEMSession
import ShellAgentDoor
@testable import FourDSTEMStudio

@MainActor
final class AgentDoorSaveSessionTests: XCTestCase {
    private var door: AgentDoor!
    private var root: URL!
    private let session = URLSession(configuration: .ephemeral)

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("agent-session-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        door = AgentDoor(appName: "mac4DSTEM", appVersion: "test", preferredPort: 0, defaults: MemoryDefaults())
        door.register(Mac4DSTEMAgentDoor.allTools)
        door.setEnabled(true)
        for _ in 0..<250 where door.status == .starting { try await Task.sleep(for: .milliseconds(20)) }
        guard case .listening = door.status else { return XCTFail("the door did not open: \(String(describing: door.status))") }
        door.runsAllowed = true
        Mac4DSTEMAgentDoor.folder.use(folder: root)
    }

    override func tearDown() async throws {
        Mac4DSTEMAgentDoor.folder.use(folder: nil)
        door?.setEnabled(false)
        door = nil
        if let root { try? FileManager.default.removeItem(at: root) }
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

    /// A window with a strain map that no file holds; its session file goes to `place`.
    private func window(place: String) throws -> AppState {
        let locator = SessionSidecarLocator(defaults: MemoryDefaults())
        let state = AppState(sessionSidecar: locator)
        state.recoveryRecord = nil
        let descriptor = DatasetDescriptor(filePath: "/data/scan.h5", datasetPath: "/data", shape: [2, 3, 16, 16],
                                           dtypeDescription: "float32", chunkShape: nil)
        state.descriptor = descriptor
        locator.adopt(root.appendingPathComponent(place), for: descriptor)
        state.strain.publish(try XCTUnwrap(SyntheticStrain.map()))
        state.unsavedWork.landed(.strain)
        door.enroll(state) { [weak state] in state?.agentSummary() ?? [:] }
        return state
    }

    private func sessionPart(_ state: AppState, _ key: String) throws -> [String] {
        let part = try XCTUnwrap(state.agentSnapshot()["session"] as? [String: Any])
        return try XCTUnwrap(part[key] as? [String], "\(part)")
    }

    private func finishedRun(_ state: AppState) async throws -> AgentRunRecord {
        for _ in 0..<500 where state.agentLastRun?.finished != true { try await Task.sleep(for: .milliseconds(20)) }
        let record = try XCTUnwrap(state.agentLastRun)
        XCTAssertTrue(record.finished, "the save did not end")
        return record
    }

    /// Mutations: save_session answering without writing; the lists of get_window read from the wrong side.
    func testSaveSessionKeepsTheMaps() async throws {
        let state = try window(place: "scan.mac4dstem.h5")
        XCTAssertEqual(try sessionPart(state, "unsaved_results"), ["strain"])
        XCTAssertEqual(try sessionPart(state, "kept_maps"), [])
        let answer = try await call("save_session")
        XCTAssertFalse(answer.refused, answer.text)
        XCTAssertTrue(answer.text.contains("run_id"), answer.text)
        let record = try await finishedRun(state)
        XCTAssertNil(record.error)
        XCTAssertEqual(try sessionPart(state, "unsaved_results"), [])
        XCTAssertEqual(try sessionPart(state, "kept_maps"), ["strain"])
        XCTAssertEqual(try BraggVectorEMDWriter.loadWorkingMaps(from: root.appendingPathComponent("scan.mac4dstem.h5")).count, 1)
        withExtendedLifetime(state) {}
    }

    /// A window opened with without_session: the file it left aside stays as it is although the window has access to it, and the work goes
    /// into a new one beside it. Mutations: the granted file written; a Save panel while the door waits (the call never answers).
    func testASaveAfterAFreshStartGoesIntoANewFile() async throws {
        let state = try window(place: "scan.mac4dstem.h5"), old = root.appendingPathComponent("scan.mac4dstem.h5")
        let before = Data("the session of before".utf8)
        try before.write(to: old)
        state.sessionSidecar.leaveAside(old)
        func leftAside() -> String? { (state.agentSnapshot()["session"] as? [String: Any])?["left_aside"] as? String }
        XCTAssertEqual(leftAside(), "scan.mac4dstem.h5")
        let saves = Mac4DSTEMAgentDoor.savesAllowed
        defer { Mac4DSTEMAgentDoor.savesAllowed = saves }
        Mac4DSTEMAgentDoor.savesAllowed = false
        let refused = try await call("save_session")
        XCTAssertTrue(refused.refused && refused.text.contains("ask_person"), refused.text)

        Mac4DSTEMAgentDoor.savesAllowed = true
        let answer = try await call("save_session")
        XCTAssertFalse(answer.refused, answer.text)
        let record = try await finishedRun(state)
        XCTAssertNil(record.error)
        XCTAssertEqual(try sessionPart(state, "kept_maps"), ["strain"])
        XCTAssertEqual(try BraggVectorEMDWriter.loadWorkingMaps(from: root.appendingPathComponent("scan session 2.mac4dstem.h5")).count, 1)
        XCTAssertEqual(try Data(contentsOf: old), before)
        XCTAssertNil(leftAside())
        withExtendedLifetime(state) {}
    }

    /// Mutation: a save that failed reported as finished without an error.
    func testAFailedSaveSaysSo() async throws {
        let state = try window(place: "no/such/folder/scan.mac4dstem.h5")
        _ = try await call("save_session")
        let record = try await finishedRun(state)
        XCTAssertNotNil(record.error)
        XCTAssertEqual(try sessionPart(state, "unsaved_results"), ["strain"])
        withExtendedLifetime(state) {}
    }

    /// An open that would lose the map is refused in words, for both tools; a file that is not there would lose nothing, and the answer
    /// says that instead. Mutations: one tool without the check; the check before the file; the refusal raising the window's question.
    func testAnOpenThatWouldLoseResultsIsRefused() async throws {
        let state = try window(place: "scan.mac4dstem.h5")
        try Data("not hdf5".utf8).write(to: root.appendingPathComponent("next.h5"))
        for tool in ["open_file", "open_file_with_options"] {
            let refused = try await call(tool, ["path": "next.h5"])
            XCTAssertTrue(refused.refused, tool)
            XCTAssertTrue(refused.text.contains("strain map") && refused.text.contains("save_session"), "\(tool): \(refused.text)")
            let missing = try await call(tool, ["path": "missing.h5"])
            XCTAssertTrue(missing.refused, tool)
            XCTAssertTrue(missing.text.contains("missing.h5") && !missing.text.contains("strain map"), "\(tool): \(missing.text)")
        }
        XCTAssertNil(state.pendingRunInterruption, "an agent does not raise the person's question")
        XCTAssertEqual(try sessionPart(state, "unsaved_results"), ["strain"], "nothing was opened, nothing was lost")
        withExtendedLifetime(state) {}
    }

    /// The flag lets the open through. Mutation: the flag not read.
    func testAnAgentCanOpenOverResultsItDoesNotNeed() async throws {
        let state = try window(place: "scan.mac4dstem.h5")
        try Data("not hdf5".utf8).write(to: root.appendingPathComponent("next.h5"))
        let opened = try await call("open_file", ["path": "next.h5", "discard_unsaved": true])
        XCTAssertFalse(opened.refused, opened.text)
        _ = try await finishedRun(state)
        withExtendedLifetime(state) {}
    }

    /// A single spectrum opens beside the dataset and takes nothing. Mutation: open_file not saying which file the check is about.
    func testASpectrumOpensBesideUnsavedResults() async throws {
        let state = try window(place: "scan.mac4dstem.h5")
        try FileRouting.msaData(counts: [1, 2, 3], offsetKeV: 0, scaleKeV: 0.01, title: "one", beamEnergyKeV: nil)
            .write(to: root.appendingPathComponent("one.msa"))
        let opened = try await call("open_file", ["path": "one.msa"])
        XCTAssertFalse(opened.refused, opened.text)
        _ = try await finishedRun(state)
        XCTAssertNil(state.errorMessage)
        XCTAssertEqual(try sessionPart(state, "unsaved_results"), ["strain"])
        withExtendedLifetime(state) {}
    }

    /// Whether an .emd holds a scan or an EDS spectrum image, only a look into it says, and a tool answers at once: the refusal says what
    /// to do for spectra, which open in a window of their own. Mutations: the sentence left out, or said of a file that holds no spectra.
    func testAnEDSFileIsRefusedWithTheWayOn() async throws {
        let state = try window(place: "scan.mac4dstem.h5")
        var routed: [String] = []
        state.openInNewWindow = { url, _ in routed.append(url.lastPathComponent) }
        try FileManager.default.copyItem(
            at: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/velox-tiny.emd"),
            to: root.appendingPathComponent("eds.emd"))
        try Data("not hdf5".utf8).write(to: root.appendingPathComponent("next.h5"))
        let sentence = "holds an EDS spectrum image and no 4D scan"
        let refused = try await call("open_file", ["path": "eds.emd"])
        XCTAssertTrue(refused.refused && refused.text.contains("strain map") && refused.text.contains(sentence), refused.text)
        let scan = try await call("open_file", ["path": "next.h5"])
        XCTAssertTrue(scan.refused && !scan.text.contains(sentence), scan.text)

        let opened = try await call("open_file", ["path": "eds.emd", "discard_unsaved": true])
        XCTAssertFalse(opened.refused, opened.text)
        _ = try await finishedRun(state)
        XCTAssertEqual(routed, ["eds.emd"])
        XCTAssertEqual(try sessionPart(state, "unsaved_results"), ["strain"])
        withExtendedLifetime(state) {}
    }

    /// The other two ways to lose the map: the whole file opened again, and a reduced copy that is opened once it is written.
    /// Mutations: either tool without the check; the copy written although its opening was refused.
    func testReopeningAndACopyThatOpensAreRefusedToo() async throws {
        let state = try window(place: "scan.mac4dstem.h5")
        let whole = try await call("reopen_full_extent")
        XCTAssertTrue(whole.refused, whole.text)
        for part in ["reopening the whole file", "strain map", "discard_unsaved"] { XCTAssertTrue(whole.text.contains(part), whole.text) }
        XCTAssertNil(state.agentLastRun)

        await state.openDemoFixture()
        state.strain.publish(try XCTUnwrap(SyntheticStrain.map()))
        state.unsavedWork.landed(.strain)
        let saves = Mac4DSTEMAgentDoor.savesAllowed
        defer { Mac4DSTEMAgentDoor.savesAllowed = saves }
        Mac4DSTEMAgentDoor.savesAllowed = true
        let copy = try await call("preprocess", ["detector_bin": 2, "name": "binned", "open_after": true])
        XCTAssertTrue(copy.refused, copy.text)
        XCTAssertTrue(copy.text.contains("strain map"), copy.text)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("binned.h5").path))
        XCTAssertEqual(try sessionPart(state, "unsaved_results"), ["strain"])
        withExtendedLifetime(state) {}
    }

    /// An agent learns which kept map the window could not use, and why, by the word `unsaved_results` has for it. Mutations: the
    /// reason said in the Output only; the file's name for the run ("acom", "phase_mapping") given instead.
    func testGetWindowSaysWhyAKeptMapIsNotUsed() throws {
        let state = try window(place: "scan.mac4dstem.h5")
        state.unsavedWork.cannotUse(.phase, because: "its column verdict is damaged")
        state.unsavedWork.cannotUse(.orientation, because: "its disks are gone")
        let part = try XCTUnwrap(state.agentSnapshot()["session"] as? [String: Any])
        XCTAssertEqual(part["kept_maps_not_used"] as? [String: String],
                       [UnsavedWork.Item.phase.rawValue: "its column verdict is damaged", "orientation": "its disks are gone"])
        withExtendedLifetime(state) {}
    }
}
