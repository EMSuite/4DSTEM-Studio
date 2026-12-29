//
//  FinishedResultsDemoSessionTests.swift
//  The list of finished results over a whole session on the bundled demo, from real runs: groups, strain, orientation and phases,
//  another origin, the pictures saved, the session opened again. It reads what the agent door's list_results and
//  get_result_thumbnail answer with (`FinishedResult.agentEntry`, `AppState.finishedResultDrawing`), without a door.
//

import XCTest
import DSTEMCore
import DSTEMSession
@testable import FourDSTEMStudio

extension FinishedResultsAppStateTests {

    private static let rooms: [AnalysisMode] = [.diffractionGroups, .strain, .acom, .phaseMapping]
    private static let newestFirst: [AnalysisMode?] = rooms.reversed()

    /// The demo's top-left corner has one lattice angle, so a strain reference is well posed there.
    private var oneLatticeCrop: LoadSpecification {
        var spec = LoadSpecification()
        spec.scanCrop = AxisCrop(yOffset: 0, xOffset: 0, height: 4, width: 4)
        return spec
    }

    /// Every value of the picture on screen, bit for bit (a map can hold NaN, which equals nothing).
    private func numbersOnScreen(_ state: AppState, _ context: String) throws -> [UInt32] {
        switch try XCTUnwrap(state.resultPresentation.product, "\(context): \(state.statusText)").payload {
        case .scalar(let image): image.pixels.map(\.bitPattern)
        case .rgba(let image): image.rgba.map { UInt32($0) }
        }
    }

    private func result(of mode: AnalysisMode, in state: AppState) throws -> FinishedResult {
        try XCTUnwrap(state.finishedResults.first { $0.mode == mode }, "\(mode) is not in the list")
    }

    /// Saves the map on screen and waits for the app's own read of the file to end (the HDF5 library is not thread-safe).
    private func saveResultOnScreen(_ state: AppState) async throws {
        state.statusText = ""
        state.saveCurrentResultToSessionSidecar()
        for _ in 0..<200 where !state.statusText.hasPrefix("Saved") { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(state.statusText.hasPrefix("Saved"), "the save never completed: \(state.statusText)")
    }

    /// The whole of #590's check. Mutations: a run missing from the list or listed twice, a map opened with another map's numbers,
    /// the changed origin not said or said of the groups, which use none, or an entry that after the reopen has another id, title,
    /// extent, run, finishing time or state - red. The session keeps the strain, orientation and phase maps as maps (#576), so these
    /// three are in memory again after the reopen; the groups are the picture the file holds. `caption` and `saved_pictures` are not
    /// compared.
    func testFourRunsAreFourResultsBeforeAndAfterAReopen() async throws {
        let suite = "mac4dstem.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FinishedResults-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        // The four runs. Strain, orientation and phases stand on one measured origin and one set of disks, the groups on neither.
        let state = AppState(sessionSidecar: SessionSidecarLocator(defaults: defaults))
        await state.openDemoFixture(specification: oneLatticeCrop)
        XCTAssertEqual(state.finishedResults, [], "opening a file finishes nothing")
        state.navigation.analysisMode = .diffractionGroups   // the origin's rerun of the room's own image would be a run too
        await state.calibrateOrigin()
        let origin = try XCTUnwrap(state.calibrationSession.calibration.meanOrigin, state.statusText)
        state.navigation.analysisMode = .disks
        await state.runDiskDetection()
        XCTAssertNotNil(state.resultPresentation.braggVectors, state.statusText)
        state.acomSession.modelSelection = .library("au_fcc")
        state.acomSession.scope = .fullScan
        state.phaseMapping.useAlMgSiPhaseList(precipitate: try XCTUnwrap(CrystalModelLibrary.model(id: "mg_hcp")))

        var numbers: [AnalysisMode: [UInt32]] = [:]
        for room in Self.rooms {
            state.navigation.analysisMode = room
            let outcome = switch room {
            case .diffractionGroups: await state.runDiffractionGroups()
            case .strain: await state.runStrainMapping()
            case .acom: await state.runACOM()
            default: await state.runPhaseMapping()
            }
            XCTAssertEqual(outcome, .published, "\(room): \(state.statusText)")
            numbers[room] = try numbersOnScreen(state, "\(room)")
        }
        XCTAssertEqual(Set(numbers.values).count, Self.rooms.count, "precondition: four different maps")

        // Four entries, newest first, each current, each with a picture, each opening its own map.
        XCTAssertEqual(state.finishedResults.map(\.mode), Self.newestFirst)
        var pictures: [AnalysisMode: [UInt8]] = [:]
        for room in Self.rooms {
            let entry = try result(of: room, in: state)
            XCTAssertEqual(entry.changes, [], "\(room)")
            XCTAssertEqual(entry.agentEntry["current"] as? Bool, true, "\(room)")
            XCTAssertEqual(entry.agentEntry["recorded"] as? Bool, true, "\(room)")
            let drawn = try state.finishedResultDrawing(entry)?()
            pictures[room] = try XCTUnwrap(drawn, "\(room) has no picture").rgba
            await state.openFinishedResult(entry)
            XCTAssertEqual(state.navigation.analysisMode, room)
            XCTAssertEqual(try numbersOnScreen(state, "\(room) opened"), numbers[room], "\(room) opens with its own numbers")
        }

        // Another origin: the three that stood on the old one say so, the groups do not.
        state.setManualOrigin(x: origin.x + 1, y: origin.y)
        func checkTheOriginIsSaid(_ state: AppState, _ context: String) throws {
            XCTAssertEqual(state.finishedResults.map(\.mode), Self.newestFirst, context)
            for room in Self.rooms {
                let entry = try result(of: room, in: state)
                let usesTheOrigin = room != .diffractionGroups
                XCTAssertEqual(entry.changes, usesTheOrigin ? [.replaced(.origin)] : [], "\(room) \(context)")
                XCTAssertEqual(entry.agentEntry["current"] as? Bool, !usesTheOrigin, "\(room) \(context)")
                let sentence = entry.agentEntry["state"] as? String
                XCTAssertEqual(sentence?.contains("origin") ?? false, usesTheOrigin, "\(room) \(context): \(sentence ?? "none")")
            }
        }
        try checkTheOriginIsSaid(state, "after the change")

        // Each picture saved with the session.
        state.sessionSidecar.adopt(folder.appendingPathComponent("demo.mac4dstem.h5"), for: try XCTUnwrap(state.descriptor))
        for room in Self.rooms {
            await state.openFinishedResult(try result(of: room, in: state))
            try await saveResultOnScreen(state)
        }
        try checkTheOriginIsSaid(state, "after saving")
        for room in Self.rooms { XCTAssertEqual(try result(of: room, in: state).savedPictures.count, 1, "\(room)") }

        // The same session in a new window: the same four entries, three with their maps, the groups now of the file.
        let reopened = AppState(sessionSidecar: SessionSidecarLocator(defaults: defaults))
        await reopened.openDemoFixture(specification: oneLatticeCrop)
        for _ in 0..<100 where reopened.sessionInventory.results.count < Self.rooms.count {
            try await Task.sleep(for: .milliseconds(50))
        }
        try checkTheOriginIsSaid(reopened, "after the reopen")
        for room in Self.rooms {
            let before = try result(of: room, in: state), after = try result(of: room, in: reopened)
            let isMap = room != .diffractionGroups
            XCTAssertEqual(after.isHeld, isMap, "\(room)")
            for key in ["id", "title", "extent", "lineage_step", "finished", "current", "state"] {
                XCTAssertEqual(after.agentEntry[key] as? AnyHashable, before.agentEntry[key] as? AnyHashable, "\(room) \(key)")
            }
            XCTAssertEqual(before.agentEntry["recorded"] as? Bool, true, "\(room)")
            XCTAssertEqual(after.agentEntry["recorded"] as? Bool, true, "\(room)")
            let drawn = try reopened.finishedResultDrawing(after)?()
            XCTAssertEqual(drawn?.rgba, pictures[room], "\(room) has the same picture")
            await reopened.openFinishedResult(after)
            XCTAssertEqual(reopened.resultPresentation.product?.origin, isMap ? .computed : .restoredFromSidecar, "\(room)")
            XCTAssertEqual(try numbersOnScreen(reopened, "\(room) reopened"), numbers[room], "\(room) keeps its numbers")
        }
    }
}
