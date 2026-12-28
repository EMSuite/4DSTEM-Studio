//
//  GoldenDoorHost.swift
//  Role: Opens an agent door inside the app's own test program and keeps it open while golden.py plays its cases (README.md, "Run it").
//        golden.py copies this file into the unit test folder of a checkout; it is in no app repo and in no release.
//
//        The door, its key and the window are this test's own, as in the apps' own door tests: the key is made here, for one run, and
//        goes to golden.py in a file only this account can read. The settings, the key and the Agent folder of an installed app are
//        neither read nor changed. Nothing is shown in the app's window; the analyses run on the state a window would show.
//

import Foundation
import ShellAgentDoor
import XCTest
#if canImport(EMStudio)
import TEMCore
import TEMSession
@testable import EMStudio
#else
import DSTEMCore
import DSTEMSession
@testable import FourDSTEMStudio
#endif

nonisolated final class GoldenDoorHost: XCTestCase {
    @MainActor func testHoldTheDoorOpen() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["GOLDEN_DOOR"], let owner = environment["GOLDEN_PID"].flatMap({ pid_t($0) }) else {
            throw XCTSkip("golden.py starts this test")
        }
        let meeting = URL(fileURLWithPath: path, isDirectory: true)
        let suite = "golden-door-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        #if canImport(EMStudio)
        let door = AgentDoor(appName: "Electron Microscopy Studio", appVersion: version, preferredPort: 0, defaults: defaults)
        door.register(MacTEMAgentDoor.allTools)
        MacTEMAgentDoor.folder.use(folder: root)
        let state = AppState(launch: LaunchOptions(arguments: []))
        door.enroll(state) { [weak state] in state.map { MacTEMAgentDoor.summary(of: $0) } ?? [:] }
        #else
        let door = AgentDoor(appName: "4DSTEM Studio", appVersion: version, preferredPort: 0, defaults: defaults)
        door.register(Mac4DSTEMAgentDoor.allTools)
        Mac4DSTEMAgentDoor.folder.use(folder: root)
        let state = AppState()
        door.enroll(state) { [weak state] in state?.agentSummary() ?? [:] }
        #endif
        door.runsAllowed = true
        door.setEnabled(true)
        defer { door.setEnabled(false) }

        var port: UInt16?
        for _ in 0..<500 {
            if case .listening(let open) = door.status { port = open; break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let open = try XCTUnwrap(port, "the door did not open: \(door.status)")

        // Written under another name first, so golden.py never reads half a file.
        let half = meeting.appendingPathComponent("door.part")
        let note = try JSONSerialization.data(withJSONObject: ["port": Int(open), "token": door.token])
        guard FileManager.default.createFile(atPath: half.path, contents: note, attributes: [.posixPermissions: 0o600]) else {
            return XCTFail("the door's address could not be written")
        }
        try FileManager.default.moveItem(at: half, to: meeting.appendingPathComponent("door.json"))

        // Until golden.py is done, or gone.
        let stop = meeting.appendingPathComponent("stop").path
        while !FileManager.default.fileExists(atPath: stop), kill(owner, 0) == 0 {
            try await Task.sleep(for: .milliseconds(200))
        }
        withExtendedLifetime(state) {}
    }
}
