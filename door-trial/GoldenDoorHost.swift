//
//  GoldenDoorHost.swift
//  Role: Opens an agent door inside the app's own test program and keeps it open while golden.py plays its cases (README.md, "Run it").
//        golden.py copies this file into the unit test folder of a checkout; it is in no app repo and in no release.
//
//        The windows are the app's real ones: the one its launch opens and every tab a file or a result gets, found through the
//        app's own door, which this test does not open. Work that a view starts when a file opens therefore runs, as it does for a person.
//        The door that golden.py talks to and its key are this test's own: the key is made here, for one run, and goes to golden.py
//        in a file only this account can read.
//

import Foundation
import XCTest
@testable import ShellAgentDoor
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
        let app = MacTEMAgentDoor.shared, folder = MacTEMAgentDoor.folder
        func summary(_ state: AppState) -> [String: Any] { MacTEMAgentDoor.summary(of: state) }
        #else
        let door = AgentDoor(appName: "4DSTEM Studio", appVersion: version, preferredPort: 0, defaults: defaults)
        door.register(Mac4DSTEMAgentDoor.allTools)
        let app = Mac4DSTEMAgentDoor.shared, folder = Mac4DSTEMAgentDoor.folder
        func summary(_ state: AppState) -> [String: Any] { state.agentSummary() }
        #endif

        /// The door knows the windows the app has now. The app's first window may set the Agent folder to one kept in the settings.
        func follow() {
            let here = app.liveWindows.compactMap { $0.window.state as? AppState }
            for window in door.liveWindows where !here.contains(where: { $0 === window.window.state }) { door.withdraw(window.window.state) }
            for state in here { door.enroll(state) { [weak state] in state.map { summary($0) } ?? [:] } }
            if folder.url?.path != root.path { folder.use(folder: root) }
        }

        // A Mac nobody looks at slows an app down that is not in front.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "golden.py plays its cases")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        door.runsAllowed = true
        door.setEnabled(true)
        defer { door.setEnabled(false) }

        var port: UInt16?
        for _ in 0..<600 {
            follow()
            if case .listening(let open) = door.status, !door.liveWindows.isEmpty { port = open; break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let open = try XCTUnwrap(port, "no door after a minute: \(door.status), \(door.liveWindows.count) windows")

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
            follow()
            try await Task.sleep(for: .milliseconds(100))
        }
    }
}
