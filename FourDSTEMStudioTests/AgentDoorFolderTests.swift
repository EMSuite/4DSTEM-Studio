//
//  AgentDoorFolderTests.swift
//  The agent door's folder tools (App/AgentDoor/AgentDoorFolder.swift, issue #191), asked through a real door over MCP: only the
//  Agent folder is listed, opened or written; opening waits for "Let agents run analyses", saving also for "Let agents save
//  results there"; a save never replaces a file.
//

import XCTest
import DSTEMCore
import DSTEMSession
import ShellAgentDoor
@testable import FourDSTEMStudio

@MainActor
final class AgentDoorFolderTests: XCTestCase {

    private var door: AgentDoor!
    private var root: URL!
    private var outside: URL!
    private let session = URLSession(configuration: .ephemeral)

    override func setUp() async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("agent-folder-\(UUID().uuidString)")
        root = scratch.appendingPathComponent("Agent")
        outside = scratch.appendingPathComponent("Elsewhere")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: root.appendingPathComponent("a.dm4"))
        try Data("bb".utf8).write(to: root.appendingPathComponent("sub/b.h5"))
        try Data("taken".utf8).write(to: root.appendingPathComponent("taken.png"))
        try Data("secret".utf8).write(to: outside.appendingPathComponent("secret.dm4"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link.dm4"),
                                                   withDestinationURL: outside.appendingPathComponent("secret.dm4"))

        door = AgentDoor(appName: "mac4DSTEM", appVersion: "test", preferredPort: 0, defaults: MemoryDefaults())
        door.register(Mac4DSTEMAgentDoor.tools + Mac4DSTEMAgentDoor.runTools + Mac4DSTEMAgentDoor.folderTools)
        door.setEnabled(true)
        for _ in 0..<250 where door.status == .starting { try await Task.sleep(for: .milliseconds(20)) }
        guard case .listening = door.status else { return XCTFail("the door did not open: \(String(describing: door.status))") }
    }

    override func tearDown() async throws {
        Mac4DSTEMAgentDoor.folder.use(folder: nil)
        Mac4DSTEMAgentDoor.savesAllowed = false
        door?.setEnabled(false)
        door = nil
        if let root { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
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

    /// Mutation: the listing walks out through a link, or the folder check is dropped - red.
    func testTheListingHoldsTheFolderAndNothingElse() async throws {
        let none = try await call("list_agent_folder")
        XCTAssertTrue(none.refused)
        XCTAssertTrue(none.text.contains("No Agent folder"), none.text)

        Mac4DSTEMAgentDoor.folder.use(folder: root)
        let listed = try await call("list_agent_folder")
        XCTAssertFalse(listed.refused, listed.text)
        let files = try XCTUnwrap((try JSONSerialization.jsonObject(with: Data(listed.text.utf8)) as? [String: Any])?["files"] as? [[String: Any]])
        XCTAssertEqual(files.compactMap { $0["path"] as? String }, ["a.dm4", "sub/b.h5", "taken.png"])
        XCTAssertEqual(files.first?["bytes"] as? Int, 1)

        // #515: a subfolder, a glob, pages, and the absolute path.
        func paths(_ arguments: [String: Any]) async throws -> (paths: [String], answer: [String: Any]) {
            let listed = try await call("list_agent_folder", arguments)
            XCTAssertFalse(listed.refused, listed.text)
            let answer = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(listed.text.utf8)) as? [String: Any])
            let files = try XCTUnwrap(answer["files"] as? [[String: Any]])
            return (files.compactMap { $0["path"] as? String }, answer)
        }
        let all = try await paths([:])
        XCTAssertTrue((all.answer["absolute_path"] as? String ?? "").hasSuffix("/Agent"), "\(all.answer)")
        XCTAssertEqual(all.answer["total"] as? Int, 3)
        let found0 = try await paths(["pattern": "*.h5"]).paths
        XCTAssertEqual(found0, ["sub/b.h5"])
        let found1 = try await paths(["pattern": "sub/*"]).paths
        XCTAssertEqual(found1, ["sub/b.h5"])
        let found2 = try await paths(["path": "sub"]).paths
        XCTAssertEqual(found2, ["sub/b.h5"])
        let page = try await paths(["offset": 1, "limit": 1])
        XCTAssertEqual(page.paths, ["sub/b.h5"])
        XCTAssertEqual(page.answer["more"] as? Bool, true)
        let out = try await call("list_agent_folder", ["path": "../Elsewhere"])
        XCTAssertTrue(out.refused, out.text)
    }

    /// HyperSpy's .zspy is a folder of many files: one entry, and a path that open_file takes, unlike any other folder.
    /// Mutation: list its parts, or refuse it as a folder - red.
    func testAZspyFolderIsOneFile() async throws {
        Mac4DSTEMAgentDoor.folder.use(folder: root)
        let store = root.appendingPathComponent("sub/scan.zspy/Experiments")
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        try Data("0".utf8).write(to: store.appendingPathComponent("0"))
        let listed = try await call("list_agent_folder", ["path": "sub"])
        let files = try XCTUnwrap((try JSONSerialization.jsonObject(with: Data(listed.text.utf8)) as? [String: Any])?["files"] as? [[String: Any]])
        XCTAssertEqual(files.compactMap { $0["path"] as? String }, ["sub/b.h5", "sub/scan.zspy"])
        XCTAssertTrue(files.last?["bytes"] is NSNull, "\(files)")

        let state = AppState()
        door.enroll(state) { [weak state] in state?.agentSummary() ?? [:] }
        door.runsAllowed = true
        let part = try await call("open_file", ["path": "sub/scan.zspy/Experiments"])
        XCTAssertTrue(part.refused, "a folder inside the store is no dataset")
        let opened = try await call("open_file", ["path": "sub/scan.zspy"])
        XCTAssertFalse(opened.refused, opened.text)
        let answer = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(opened.text.utf8)) as? [String: Any])
        XCTAssertEqual(answer["opening"] as? String, "sub/scan.zspy")
        // The store holds no signal, so the open ends with a refusal of the reader's.
        let run = try XCTUnwrap(answer["run_id"] as? Int)
        for _ in 0..<500 where (state.agentFinishedRunID ?? 0) < run { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(state.agentFinishedRunID, run)
        XCTAssertTrue(state.errorMessage?.contains("scan.zspy") == true, state.errorMessage ?? "no refusal")

        // A block that is a link shows an agent the file it leads to as pixels, outside the folder too, there perhaps over a second link.
        // Mutation: the links not looked for - red.
        let whole = root.appendingPathComponent("sub/scan.zspy"), link = store.appendingPathComponent("1")
        XCTAssertTrue(AgentFolder.isFreeOfLinks(whole))
        XCTAssertFalse(AgentFolder.isFreeOfLinks(whole, visitLimit: 1))
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let linked = try await call("open_file", ["path": "sub/scan.zspy"])
        XCTAssertTrue(linked.refused)
        XCTAssertTrue(linked.text.contains("scan.zspy holds a symbolic link"), linked.text)
        try FileManager.default.removeItem(at: link)
        // A folder that may be entered but not listed would hide its links.
        try FileManager.default.setAttributes([.posixPermissions: 0o111], ofItemAtPath: store.path)
        XCTAssertFalse(AgentFolder.isFreeOfLinks(whole))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.path)
    }

    /// #515: a save may name sub-folders inside the Agent folder; they are made, and one that leads out by a link is refused.
    /// Mutation: the target's folder not checked after it is made - red at the link.
    func testSavesMayNameSubFoldersInsideTheFolder() throws {
        Mac4DSTEMAgentDoor.folder.use(folder: root)
        Mac4DSTEMAgentDoor.savesAllowed = true
        let saved = Mac4DSTEMAgentDoor.saveNewFile(Data("x".utf8), named: "maps/run 1/table", default: "x", extension: "csv")
        XCTAssertEqual(try? saved.get(), "maps/run 1/table.csv")
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("maps/run 1/table.csv")), Data("x".utf8))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("away"), withDestinationURL: outside)
        let leaked = Mac4DSTEMAgentDoor.saveNewFile(Data("x".utf8), named: "away/table", default: "x", extension: "csv")
        guard case .failure(let refusal) = leaked else { return XCTFail("a save followed a link out of the folder") }
        XCTAssertTrue(refusal.message.contains("outside the Agent folder"), refusal.message)
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.appendingPathComponent("table.csv").path))
        let deeper = Mac4DSTEMAgentDoor.saveNewFile(Data("x".utf8), named: "away/new/table", default: "x", extension: "csv")
        guard case .failure = deeper else { return XCTFail("a save made folders through a link out of the folder") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.appendingPathComponent("new").path))
    }

    /// Opening acts: refused until runs are allowed, and refused for anything outside the folder or missing.
    func testOpeningStaysInsideTheFolder() async throws {
        let state = AppState()
        door.enroll(state) { [weak state] in state?.agentSummary() ?? [:] }
        Mac4DSTEMAgentDoor.folder.use(folder: root)

        let gated = try await call("open_file", ["path": "a.dm4"])
        XCTAssertTrue(gated.refused)
        XCTAssertTrue(gated.text.contains("Let agents run analyses"), gated.text)

        door.runsAllowed = true
        for path in ["../Elsewhere/secret.dm4", "link.dm4", "sub/../../Elsewhere/secret.dm4"] {
            let refused = try await call("open_file", ["path": path])
            XCTAssertTrue(refused.refused, path)
            XCTAssertTrue(refused.text.contains("outside the Agent folder"), "\(path): \(refused.text)")
        }
        let absolute = try await call("open_file", ["path": outside.appendingPathComponent("secret.dm4").path])
        XCTAssertTrue(absolute.refused)
        let missing = try await call("open_file", ["path": "missing.dm4"])
        XCTAssertTrue(missing.refused)
        XCTAssertTrue(missing.text.contains("There is no file"), missing.text)
        let aFolder = try await call("open_file", ["path": "sub"])
        XCTAssertTrue(aFolder.refused)

        // The settings and the positions of a Direct Electron movie are read with it. Mutation: only the named file looked at - red.
        try Data("movie".utf8).write(to: root.appendingPathComponent("sub/scan_movie.mrc"))
        try Data("info".utf8).write(to: root.appendingPathComponent("sub/scan_info.txt"))
        let positions = root.appendingPathComponent("sub/scan_scan_coordinates.csv")
        try FileManager.default.createSymbolicLink(at: positions, withDestinationURL: outside.appendingPathComponent("secret.dm4"))
        let led = try await call("open_file", ["path": "sub/scan_movie.mrc"])
        XCTAssertTrue(led.refused)
        XCTAssertTrue(led.text.contains("scan_scan_coordinates.csv, which leads outside the Agent folder"), led.text)
        try FileManager.default.removeItem(at: positions)
        try Data("1,1".utf8).write(to: positions)
        // So is the session saved beside it, but for an open without it. Mutation: the session's file not looked at - red.
        let saved = root.appendingPathComponent("sub/scan_movie.mac4dstem.h5")
        try FileManager.default.createSymbolicLink(at: saved, withDestinationURL: outside.appendingPathComponent("secret.dm4"))
        let restored = try await call("open_file", ["path": "sub/scan_movie.mrc"])
        XCTAssertTrue(restored.refused)
        XCTAssertTrue(restored.text.contains("scan_movie.mac4dstem.h5, which leads outside the Agent folder"), restored.text)
        XCTAssertTrue(restored.text.contains("without_session"), restored.text)
        try FileManager.default.removeItem(at: saved)
        let whole = try await call("open_file", ["path": "sub/scan_movie.mrc"])
        XCTAssertFalse(whole.refused, whole.text)
        withExtendedLifetime(state) {}
    }

    /// #330: without_session leaves the saved session aside for that open (Reopen Without Session's one-shot skip), and the
    /// answer names its run. Mutation: the argument ignored - red.
    func testOpeningWithoutTheSessionSetsTheOneShotSkip() async throws {
        let state = AppState()
        door.enroll(state) { [weak state] in state?.agentSummary() ?? [:] }
        Mac4DSTEMAgentDoor.folder.use(folder: root)
        door.runsAllowed = true
        let skips = state.agentRunSerial
        let opened = try await call("open_file", ["path": "a.dm4", "without_session": true])
        XCTAssertFalse(opened.refused, opened.text)
        let answer = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(opened.text.utf8)) as? [String: Any])
        XCTAssertEqual(answer["without_session"] as? Bool, true)
        XCTAssertEqual(answer["run_id"] as? Int, skips + 1)
        // The file is not a real dm4, so the open fails before any session is read: the skip still names this file.
        for _ in 0..<500 where (state.agentFinishedRunID ?? 0) < skips + 1 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(state.ignoreSessionForDatasetID?.hasSuffix("/a.dm4") == true, "\(state.ignoreSessionForDatasetID ?? "nil")")
    }

    /// #313: during an analysis, open_file is refused with a sentence that names the run, and the run goes on; the window's own
    /// question (`RunInterruptionDialog`) is for the person, never raised by an agent. Mutation: the door's open using the plain
    /// busy refusal ("The window is busy") - red.
    func testOpeningDuringARunIsRefusedNamingTheRun() async throws {
        let state = AppState()
        door.enroll(state) { [weak state] in state?.agentSummary() ?? [:] }
        Mac4DSTEMAgentDoor.folder.use(folder: root)
        door.runsAllowed = true
        let token = state.beginCancellableOperation("Orientation mapping", status: "Running Orientation mapping…")
        XCTAssertTrue(state.analysisIsRunning, "precondition: an analysis runs")

        let refused = try await call("open_file", ["path": "a.dm4"])
        XCTAssertTrue(refused.refused)
        XCTAssertEqual(refused.text, RunInterruptionWording.doorRefusal(operation: "Orientation mapping"))
        XCTAssertTrue(refused.text.hasPrefix("Orientation mapping is still running"), refused.text)
        XCTAssertFalse(token.isCancelled, "the refusal must not stop the run")
        XCTAssertTrue(state.isBusy)
        XCTAssertNil(state.pendingRunInterruption, "an agent never raises the person's question")
        XCTAssertFalse(state.openInFlight, "nothing was opened")
    }

    /// Saving needs its own switch and never replaces a file.
    func testSavingWaitsForItsSwitchAndNeverReplacesAFile() async throws {
        let state = AppState()
        door.enroll(state) { [weak state] in state?.agentSummary() ?? [:] }
        Mac4DSTEMAgentDoor.folder.use(folder: root)
        door.runsAllowed = true

        let off = try await call("save_result_image", ["name": "new"])
        XCTAssertTrue(off.refused)
        XCTAssertTrue(off.text.contains("Let agents save results there"), off.text)

        Mac4DSTEMAgentDoor.savesAllowed = true
        let taken = try await call("save_result_image", ["name": "taken"])
        XCTAssertTrue(taken.refused)
        XCTAssertTrue(taken.text.contains("never replaced"), taken.text)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("taken.png")), Data("taken".utf8))

        // A link already in the folder that leads nowhere (outside): a save of its name is refused and nothing is made there.
        let dangling = outside.appendingPathComponent("planted.png")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link.png"), withDestinationURL: dangling)
        let link = try await call("save_result_image", ["name": "link"])
        XCTAssertTrue(link.refused)
        XCTAssertTrue(link.text.contains("never replaced"), link.text)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dangling.path))

        let escape = try await call("save_result_image", ["name": "../Elsewhere/x"])
        XCTAssertTrue(escape.refused)
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.appendingPathComponent("x.png").path))

        let nothingShown = try await call("save_result_image", ["name": "new"])
        XCTAssertTrue(nothingShown.refused, "a window with no result has nothing to save")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("new.png").path))
        withExtendedLifetime(state) {}
    }

    func testFileNamesStayInTheFolder() {
        XCTAssertEqual(try? Mac4DSTEMAgentDoor.fileName("map 1", default: "x").get(), "map 1.png")
        XCTAssertEqual(try? Mac4DSTEMAgentDoor.fileName("map.PNG", default: "x").get(), "map.png")
        XCTAssertEqual(try? Mac4DSTEMAgentDoor.fileName(nil, default: "scan (2)/a_result").get(), "scan _2__a_result.png")
        XCTAssertEqual(try? Mac4DSTEMAgentDoor.fileName("", default: ".hidden").get(), "_hidden.png")
        XCTAssertNil(try? Mac4DSTEMAgentDoor.fileName("../x", default: "x").get())
        // #515: sub-folders, each part by the same rule.
        XCTAssertEqual(try? Mac4DSTEMAgentDoor.fileName("a/b", default: "x").get(), "a/b.png")
        XCTAssertEqual(try? Mac4DSTEMAgentDoor.fileName("maps/run 1/strain.png", default: "x").get(), "maps/run 1/strain.png")
        XCTAssertNil(try? Mac4DSTEMAgentDoor.fileName("a/../b", default: "x").get())
        XCTAssertNil(try? Mac4DSTEMAgentDoor.fileName("/abs/b", default: "x").get())
        XCTAssertNil(try? Mac4DSTEMAgentDoor.fileName("a//b", default: "x").get())
        XCTAssertNil(try? Mac4DSTEMAgentDoor.fileName("a/.hidden/b", default: "x").get())
        XCTAssertNil(try? Mac4DSTEMAgentDoor.fileName("a/", default: "x").get())
        XCTAssertNil(try? Mac4DSTEMAgentDoor.fileName(".x", default: "x").get())
    }
}
