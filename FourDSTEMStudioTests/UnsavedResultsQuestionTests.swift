//
//  UnsavedResultsQuestionTests.swift
//  #583: opening another dataset, closing the window or quitting asks first when results that took a run to get would go. Found in
//  the walk of 28 December: the demo's strain, orientation and phase maps went without a word when another file was opened.
//

import XCTest
import DSTEMCore
import DSTEMSession
@testable import FourDSTEMStudio

@MainActor
final class UnsavedResultsQuestionTests: XCTestCase {

    private let next = URL(fileURLWithPath: "/nonexistent/next.h5")

    private func strainMap() -> StrainMap {
        let z: [Float] = [0]
        let diagnostics = StrainFitDiagnostics(
            automaticBasis: false, referenceMaskApplied: false, basisObservationCount: 0, basisSupportCount: 0,
            basisSupportFraction: 0, basisResidualPixels: 0, basisConditionNumber: 1, indexingTolerancePixels: 1,
            localResidualMedianPixels: 0, referenceCandidateCount: 0, referenceRejectedCount: 0)
        return StrainMap(width: 1, height: 1, exx: z, eyy: z, exy: z, theta: z,
                         mask: [true], localG1x: z, localG1y: z, localG2x: z, localG2y: z,
                         localResidualPixels: z, refG1: (x: 1, y: 0), refG2: (x: 0, y: 1),
                         referencePositionCount: 1, indexedFraction: 1, diagnostics: diagnostics)
    }

    /// A window that holds a strain map its own run published.
    private func withStrain(recents: [RecentDataset] = []) throws -> AppState {
        let suite = "mac4dstem.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let state = AppState(sessionSidecar: SessionSidecarLocator(defaults: defaults),
                             recents: RecentDatasets(entries: recents, persist: { _ in }))
        state.recoveryRecord = nil   // never touch the host's real recovery record
        state.strain.publish(strainMap())
        state.unsavedWork.landed(.strain)
        XCTAssertEqual(state.unsavedResults, [.strain], "precondition")
        return state
    }

    // MARK: - The ways to open

    /// File > Open Dataset…, a drop on the window and an open from Finder all call `openFile`.
    /// Before #583: no question, and the open began at once.
    func testOpeningAFileAsksBeforeResultsAreLost() throws {
        let state = try withStrain()
        state.openFile(url: next)
        XCTAssertEqual(state.pendingRunInterruption, .open(next, configure: false))
        XCTAssertFalse(state.openInFlight, "nothing opens before the answer")
        XCTAssertNotNil(state.strain.map)
    }

    /// The same open, sent by the menu to another window (`MenuActionRelay`), and File > Open with Options….
    func testTheMenusOpensAsk() throws {
        for configure in [false, true] {
            let state = try withStrain()
            MenuActionRelay.run(.openFile(next, configure: configure), in: state)
            XCTAssertEqual(state.pendingRunInterruption, .open(next, configure: configure))
            XCTAssertFalse(state.openInFlight)
        }
    }

    /// File > Open Recent. A real bookmark, because a dead one never reaches the open.
    func testOpenRecentAsks() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("unsaved-\(UUID().uuidString).h5")
        try Data("not hdf5".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let bookmark = try WorkspaceRecoveryStore.bookmark(for: file)
        let recent = RecentDataset(id: file.standardizedFileURL.path, displayName: file.lastPathComponent,
                                   bookmark: bookmark, lastOpened: Date())
        let state = try withStrain(recents: [recent])
        MenuActionRelay.run(.openRecent(recent), in: state)
        guard case .open(let url, configure: false)? = state.pendingRunInterruption else {
            return XCTFail("no question: \(String(describing: state.pendingRunInterruption)), \(state.statusText)")
        }
        XCTAssertEqual(url.lastPathComponent, file.lastPathComponent)
        XCTAssertFalse(state.openInFlight)
    }

    // MARK: - The answers

    /// Mutation: the confirmed open going through the question again - red (it would never open).
    func testDiscardAndOpenOpensWithoutAskingAgain() throws {
        let state = try withStrain()
        state.openFile(url: next)
        state.confirmRunInterruption()
        XCTAssertNil(state.pendingRunInterruption)
        XCTAssertTrue(state.openInFlight, "the open went ahead")
    }

    func testCancelKeepsTheResultsAndTheNextOpenAsksAgain() throws {
        let state = try withStrain()
        state.openFile(url: next)
        state.dismissRunInterruption()
        XCTAssertNil(state.pendingRunInterruption)
        XCTAssertFalse(state.openInFlight)
        XCTAssertNotNil(state.strain.map)
        state.openFile(url: next)
        XCTAssertNotNil(state.pendingRunInterruption)
    }

    func testClosingTheWindowAsks() throws {
        let state = try withStrain()
        var closed = 0
        state.closeWindowWithoutAsking = { closed += 1 }
        XCTAssertFalse(state.windowShouldClose())
        XCTAssertEqual(state.pendingRunInterruption, .close)
        state.confirmRunInterruption()
        XCTAssertEqual(closed, 1)
    }

    /// Quit asks once, naming the results of every window. Mutation: the question reading only the asked window's results - red.
    func testQuittingAsksOnceForAllWindows() throws {
        let first = try withStrain(), second = AppState(), empty = AppState()
        second.resultPresentation.setBraggVectors(BraggVectors(scanWidth: 1, scanHeight: 1, peaks: [[]]))
        second.unsavedWork.landed(.disks)
        for state in [empty, first, second] { RunGuard.enroll(state) }
        defer { for state in [empty, first, second] { RunGuard.withdraw(state) } }
        var replies: [Bool] = []
        XCTAssertEqual(RunGuard.shouldTerminate { replies.append($0) }, .terminateLater)
        XCTAssertNil(empty.pendingRunInterruption)
        XCTAssertEqual(first.pendingRunInterruption, .quit)
        XCTAssertTrue(first.interruptionQuestion(.quit).message.contains("loses the detected disks and the strain map."),
                      first.interruptionQuestion(.quit).message)
        first.dismissRunInterruption()
        XCTAssertEqual(replies, [false], "Cancel keeps the app")
        XCTAssertNotNil(first.strain.map)

        _ = RunGuard.shouldTerminate { replies.append($0) }
        first.confirmRunInterruption()
        XCTAssertEqual(replies, [false, true])
    }

    /// The confirmed "Reopen Without the Saved Session" was asked about by its own dialog.
    /// Mutation: its open going through this question too - red (a second question, and the session flag left standing).
    func testTheConfirmedReopenIsNotAskedAboutTwice() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("unsaved-\(UUID().uuidString).h5")
        try Data("not hdf5".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let bookmark = try WorkspaceRecoveryStore.bookmark(for: file)
        let recent = RecentDataset(id: file.standardizedFileURL.path, displayName: file.lastPathComponent,
                                   bookmark: bookmark, lastOpened: Date())
        let state = try withStrain(recents: [recent])
        state.recoveryRecord = DatasetRecoveryRecord(
            datasetID: recent.id, bookmark: bookmark, selectedX: 0, selectedY: 0,
            analysisMode: "virtualDetector", updated: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(state.claimOpen(), "an open already claimed, so that the reopen is refused at once and starts nothing")
        defer { state.releaseOpenClaim() }
        state.confirmReopenIgnoringSessionSidecar()
        XCTAssertNil(state.pendingRunInterruption)
        XCTAssertTrue(state.statusText.hasPrefix("Already opening a dataset"), state.statusText)
    }

    // MARK: - What counts

    /// Nothing computed, a map of a region, a preview, a result that is gone, a load in flight: no question.
    func testWhatDoesNotCount() throws {
        let state = AppState()
        state.strain.publish(strainMap())
        XCTAssertEqual(state.unsavedResults, [], "a map no run of this window made")

        let ran = try withStrain()
        ran.strain.clear()
        XCTAssertEqual(ran.unsavedResults, [], "the map is gone already")

        let loading = try withStrain()
        XCTAssertTrue(loading.claimOpen())
        XCTAssertEqual(loading.unsavedResults, [], "asked about when that open began")
        loading.openFile(url: next)
        XCTAssertNil(loading.pendingRunInterruption)
        XCTAssertTrue(loading.statusText.hasPrefix("Already opening a dataset"), loading.statusText)
        loading.releaseOpenClaim()
        XCTAssertEqual(loading.unsavedResults, [.strain], "an open that came to nothing left the results")
    }

    /// The real runs report their results, and another dataset starts with none.
    /// Mutation: a run's `landed` line, or the `clear` at the load, removed - red.
    func testTheRunsReportTheirResultsAndAnotherDatasetStartsClean() async throws {
        let state = AppState()
        var corner = LoadSpecification()
        corner.scanCrop = AxisCrop(yOffset: 0, xOffset: 0, height: 4, width: 4)
        await state.openDemoFixture(calibrated: true, specification: corner)
        XCTAssertEqual(state.unsavedResults, [])
        state.navigation.analysisMode = .disks
        await state.runDiskDetection()
        XCTAssertEqual(state.unsavedResults, [.disks], state.statusText)
        state.navigation.analysisMode = .strain
        _ = await state.runStrainMapping()
        XCTAssertEqual(state.unsavedResults, [.disks, .strain], state.statusText)
        state.unsavedWork.saved(.disks)
        XCTAssertEqual(state.unsavedResults, [.strain])

        await state.openDemoFixture(calibrated: true, specification: corner)
        XCTAssertEqual(state.unsavedResults, [])
        state.navigation.analysisMode = .disks
        await state.runDiskDetection()
        XCTAssertEqual(state.unsavedResults, [.disks], "the strain map of the dataset before is not counted again")
    }

    // MARK: - The words

    func testTheWords() {
        let open = RunInterruption.open(next, configure: false)
        XCTAssertEqual(RunInterruptionWording.question(open, running: false, operation: nil, unsaved: [.strain, .orientation, .phase]),
                       .init(title: "Discard the Results?",
                             message: "Opening next.h5 loses the strain map, the orientation map, and the phase map. "
                                 + "Results you saved to the session stay.",
                             goAhead: "Discard and Open"))
        XCTAssertEqual(RunInterruptionWording.question(.close, running: true, operation: "Phase mapping", unsaved: [.disks]),
                       .init(title: "Stop Phase mapping?",
                             message: "Phase mapping is still running. Closing the window stops it, and what it has computed so far "
                                 + "is lost. The detected disks are lost too. Results you saved to the session stay.",
                             goAhead: "Stop and Close"))
        XCTAssertEqual(RunInterruptionWording.question(open, running: true, operation: "Phase mapping", unsaved: []).message,
                       RunInterruptionWording.message(open, operation: "Phase mapping"), "a run alone keeps its own words (#313)")
    }
}
