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

    private func fixture(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures").appendingPathComponent(name)
    }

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
        let defaults = MemoryDefaults()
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
        first.openFile(url: next)
        XCTAssertEqual(first.pendingRunInterruption, .quit, "an open under the question does not take its place: the quit waits for its answer")
        XCTAssertTrue(first.statusText.hasPrefix("Answer this window's question first"), first.statusText)
        first.dismissRunInterruption()
        XCTAssertEqual(replies, [false], "Cancel keeps the app")
        XCTAssertNotNil(first.strain.map)

        _ = RunGuard.shouldTerminate { replies.append($0) }
        first.confirmRunInterruption()
        XCTAssertEqual(replies, [false, true])
    }

    /// A quit that takes the place of the close question in the moment of the click: the close that was read is what happens, and the
    /// quit is answered with Cancel. Mutation: the answer going to whatever stands - red (the app quits on "Discard and Close").
    func testAnAnswerGoesToTheQuestionThatWasRead() throws {
        let state = try withStrain()
        RunGuard.enroll(state)
        defer { RunGuard.withdraw(state) }
        var closed = 0, replies: [Bool] = []
        state.closeWindowWithoutAsking = { closed += 1 }
        XCTAssertFalse(state.windowShouldClose())
        XCTAssertEqual(RunGuard.shouldTerminate { replies.append($0) }, .terminateLater)
        state.confirmRunInterruption(.close)
        XCTAssertEqual(replies, [false])
        XCTAssertEqual(closed, 1)
        XCTAssertNil(state.pendingRunInterruption)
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
        state.confirmReopenIgnoringSessionSidecar()
        XCTAssertNil(state.pendingRunInterruption)
        XCTAssertTrue(state.openInFlight, "the reopen went ahead: \(state.statusText)")
    }

    /// A session save that began while the question stood is not cancelled by the answer: Close, Quit and an open, with or without
    /// load options, are refused as they would have been at the start. Mutation: any of the checks removed - red (the window closes,
    /// the app quits or a load begins over the write).
    func testASaveBegunDuringTheQuestionIsNotCutOff() throws {
        let saveName = try XCTUnwrap(SessionSidecarLocator.saveOperationNames.first)
        let state = try withStrain()
        var closed = 0
        state.closeWindowWithoutAsking = { closed += 1 }
        XCTAssertFalse(state.windowShouldClose())
        let save = state.beginCancellableOperation(saveName, status: "Saving…")
        state.confirmRunInterruption()
        XCTAssertEqual(closed, 0)
        XCTAssertNil(state.pendingRunInterruption)
        XCTAssertEqual(state.statusText, "Still saving the session file — close the window when the save finishes")
        state.finishCancellableOperation(save)

        for configure in [false, true] {
            if configure { state.openFileForConfiguration(url: next) } else { state.openFile(url: next) }
            XCTAssertEqual(state.pendingRunInterruption, .open(next, configure: configure))
            let saving = state.beginCancellableOperation(saveName, status: "Saving…")
            state.confirmRunInterruption()
            XCTAssertFalse(state.openInFlight, "load options: \(configure)")
            XCTAssertFalse(saving.isCancelled)
            XCTAssertTrue(state.sessionSaveIsInFlight)
            XCTAssertEqual(state.statusText, "Still saving the session file — open \(next.lastPathComponent) when the save finishes")
            state.finishCancellableOperation(saving)
        }

        RunGuard.enroll(state)
        defer { RunGuard.withdraw(state) }
        var replies: [Bool] = []
        XCTAssertEqual(RunGuard.shouldTerminate { replies.append($0) }, .terminateLater)
        let second = state.beginCancellableOperation(saveName, status: "Saving…")
        state.confirmRunInterruption()
        XCTAssertEqual(replies, [false])
        XCTAssertFalse(second.isCancelled)
        XCTAssertEqual(state.statusText, "Still saving the session file — quit when the save finishes")
        state.finishCancellableOperation(second)
    }

    /// The question on Quit can stand in a minimized window, which would leave the quit waiting unseen.
    func testQuitBringsTheAskedWindowForward() throws {
        let state = try withStrain()
        var shown = 0
        state.bringWindowForward = { shown += 1 }
        RunGuard.enroll(state)
        defer { RunGuard.withdraw(state) }
        XCTAssertEqual(RunGuard.shouldTerminate { _ in }, .terminateLater)
        XCTAssertEqual(shown, 1)
        state.dismissRunInterruption()
    }

    // MARK: - What counts

    /// A map no run made, a result that is gone, a load in flight: no question. (An orientation preview is in the runs' test below,
    /// a phase map of a region in `AgentDoorPhasesTests`.)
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

    /// A file another window holds takes nothing from this one: it is refused with its own sentence. Mutation: the exception removed
    /// - red (a question that says the map is lost).
    func testAnOpenThatIsRefusedIsNotAskedAbout() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("held-\(UUID().uuidString).h5")
        try Data("not hdf5".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let state = try withStrain(), other = AppState()
        OpenDatasetRegistry.beginOpening(file, by: other)
        defer { OpenDatasetRegistry.endOpening(file, by: other) }
        XCTAssertFalse(state.askBeforeInterruptingRun(.open(file, configure: false)))
        XCTAssertNil(state.pendingRunInterruption)
        XCTAssertTrue(state.askBeforeInterruptingRun(.open(next, configure: false)))
    }

    /// A window with the demo scan and an unsaved strain map; files for new windows land in `routed`.
    private func scanWithStrain() async -> AppState {
        let state = AppState(sessionSidecar: SessionSidecarLocator(defaults: MemoryDefaults()),
                             recents: RecentDatasets(entries: [], persist: { _ in }))
        state.recoveryRecord = nil   // never touch the host's real recovery record
        await state.openDemoFixture()
        state.strain.publish(strainMap())
        state.unsavedWork.landed(.strain)
        state.openInNewWindow = { [weak self] url, configure in self?.routed.append(url); self?.routedWithOptions.append(configure) }
        XCTAssertTrue(state.hasDataset, "precondition: \(state.statusText)")
        XCTAssertEqual(state.unsavedResults, [.strain], "precondition")
        return state
    }

    private var routed: [URL] = [], routedWithOptions: [Bool] = []

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(condition())
    }

    /// #606: spectra open beside a 4D scan, a spectrum image in a window of its own, so nothing is asked, the run goes on and the map
    /// stays. Before, every .emd and .dm4 was asked about, and going ahead stopped the run for nothing. Mutation: `askBeforeOpening`
    /// asks at once - red.
    func testSpectraOpenBesideTheScanWithoutAQuestion() async throws {
        let state = await scanWithStrain()
        let run = state.beginCancellableOperation("Phase mapping", status: "Mapping…")
        let velox = fixture("velox-tiny.emd")
        state.openFile(url: velox)
        try await until { routed == [velox] }
        state.openFileForConfiguration(url: velox)
        try await until { routed == [velox, velox] }
        XCTAssertEqual(routedWithOptions, [false, false], "spectra have no load options")

        let msa = FileManager.default.temporaryDirectory.appendingPathComponent("one-\(UUID().uuidString).msa")
        defer { try? FileManager.default.removeItem(at: msa) }
        try FileRouting.msaData(counts: [1, 2, 3], offsetKeV: 0, scaleKeV: 0.01, title: "one", beamEnergyKeV: nil).write(to: msa)
        state.openFile(url: msa)
        try await until { state.hasSpectrumImage && !state.openInFlight }

        XCTAssertNil(state.pendingRunInterruption)
        XCTAssertFalse(run.isCancelled)
        XCTAssertEqual(state.unsavedResults, [.strain])
        XCTAssertTrue(state.hasDataset)
        state.finishCancellableOperation(run)
    }

    /// A 4D scan in the same kind of file is asked about, once the look has told it from spectra, and going ahead opens it. The
    /// window's own file needs no look. Mutation: the question left out after the look - red.
    func testAScanInAnEMDOrDM4FileIsStillAskedAbout() async throws {
        let state = await scanWithStrain()
        let cube = fixture("demo-edx-tiny.dm4")
        for configure in [false, true] {
            if configure { state.openFileForConfiguration(url: cube) } else { state.openFile(url: cube) }
            XCTAssertNil(state.pendingRunInterruption, "the look comes first")
            try await until { state.pendingRunInterruption != nil }
            XCTAssertEqual(state.pendingRunInterruption, .open(cube, configure: configure))
            state.dismissRunInterruption()
        }
        XCTAssertEqual(state.unsavedResults, [.strain])
        state.openFile(url: cube)
        try await until { state.pendingRunInterruption != nil }
        state.confirmRunInterruption()
        try await until { !state.openInFlight && !state.datasetSession.isLoading }
        XCTAssertEqual(state.descriptor?.fileName, cube.lastPathComponent, state.statusText)
        XCTAssertNil(state.pendingRunInterruption)
        XCTAssertEqual(routed, [])

        state.strain.publish(strainMap())
        state.unsavedWork.landed(.strain)
        state.openFile(url: cube)
        XCTAssertEqual(state.pendingRunInterruption, .open(cube, configure: false), "the window's own scan is asked about at once")
    }

    /// Another file chosen while the first is still looked into takes its place. Mutation: the look not cancelled - red.
    func testTheNextOpenEndsTheLook() async throws {
        let state = await scanWithStrain()
        state.openFile(url: fixture("velox-tiny.emd"))
        let look = try XCTUnwrap(state.openLook?.task)
        state.openFile(url: next)
        XCTAssertEqual(state.pendingRunInterruption, .open(next, configure: false))
        await look.value
        XCTAssertEqual(routed, [])
    }

    /// While the look runs the window says so, an agent's open is refused, and a closed window opens nothing afterwards. Mutation: the
    /// look goes on after the close - red (the file is routed).
    func testTheLookIsSaidAndEndsWithTheWindow() async throws {
        let state = await scanWithStrain()
        let before = state.statusText
        state.openFile(url: fixture("velox-tiny.emd"))
        let look = try XCTUnwrap(state.openLook?.task)
        XCTAssertEqual(state.statusText, "Looking into velox-tiny.emd…")
        XCTAssertNotNil(Mac4DSTEMAgentDoor.openRefusal(state))
        await state.windowClosed().value
        XCTAssertNil(state.openLook)
        await look.value
        XCTAssertEqual(routed, [])
        XCTAssertNil(state.pendingRunInterruption)
        XCTAssertEqual(state.statusText, before)
    }

    /// A person's spectra that go to a new window say nothing about what an agent runs in this one, whose job goes on; an agent's own
    /// open is marked. Mutation: any run marked - red.
    func testAPersonsSpectraDoNotMarkAnAgentsRun() async throws {
        let state = await scanWithStrain()
        let velox = fixture("velox-tiny.emd")
        let (held, release) = AsyncStream<Void>.makeStream()
        state.agentRun("find_phases") { for await _ in held {} }
        state.openFile(url: velox)
        try await until { routed == [velox] }
        XCTAssertEqual(state.agentLastRun?.openedNewWindow, false)
        release.finish()
        try await until { state.agentLastRun?.finished == true }

        state.agentRun("open_file") { await state.openFileAsync(url: velox) }
        try await until { state.agentLastRun?.finished == true }
        XCTAssertEqual(routed, [velox, velox])
        XCTAssertEqual(state.agentLastRun?.openedNewWindow, true)
    }

    private func sheet(for url: URL) async throws -> PendingLoad {
        let reader = DemoFourDDataSource()
        return PendingLoad(source: try await reader.discoverPrimaryDataset(), reader: reader, url: url, accessedSecurityScope: false,
                           fileByteCount: nil)
    }

    /// The question about Load belongs to the sheet it stands on: it goes when the sheet goes, and agreeing to it loads no other file.
    /// Load during another open is refused with that open's sentence. Mutations: the question left standing, the file not compared,
    /// or the open not looked at - red.
    func testTheLoadQuestionBelongsToItsSheet() async throws {
        let state = try withStrain()
        state.promotionRun.replace(with: try await sheet(for: next))
        state.loadPending()
        XCTAssertEqual(state.pendingRunInterruption, .load(next))
        state.discardPendingLoad()
        XCTAssertNil(state.pendingRunInterruption)

        state.promotionRun.replace(with: try await sheet(for: next))
        state.loadPending()
        state.promotionRun.replace(with: try await sheet(for: next.deletingLastPathComponent().appendingPathComponent("other.h5")))
        state.confirmRunInterruption()
        XCTAssertNotNil(state.promotionRun.pendingLoad)
        XCTAssertEqual(state.unsavedResults, [.strain])

        XCTAssertTrue(state.claimOpen())
        state.loadPending()
        XCTAssertNotNil(state.promotionRun.pendingLoad)
        XCTAssertTrue(state.statusText.hasPrefix("Already opening a dataset"), state.statusText)
        state.releaseOpenClaim()
    }

    /// Load in Open with Options (#606): what the person agreed to lose when the sheet opened is not asked about again; a result or a
    /// run that came while the sheet was up is. Mutation: the button calls `commitPendingLoad` - red.
    func testLoadAsksOnlyAboutWhatCameSinceTheSheetOpened() async throws {
        let state = try withStrain()
        state.openFileForConfiguration(url: next)
        XCTAssertEqual(state.pendingRunInterruption, .open(next, configure: true))
        state.confirmRunInterruption()
        try await until { !state.openInFlight && !state.datasetSession.isLoading }   // the file does not exist; the sheet is put up here
        state.promotionRun.replace(with: try await sheet(for: next))
        XCTAssertFalse(state.askBeforeInterruptingRun(.load(next)), "agreed to already")

        state.unsavedWork.landed(.strain)   // an agent ran it again meanwhile
        state.loadPending()
        XCTAssertEqual(state.pendingRunInterruption, .load(next))
        XCTAssertEqual(state.interruptionQuestion(.load(next)),
                       .init(title: "Discard the Results?",
                             message: "Loading next.h5 loses the strain map. Results you saved to the session stay.",
                             goAhead: "Discard and Load"))
        state.dismissRunInterruption()
        XCTAssertNotNil(state.promotionRun.pendingLoad, "Cancel goes back to the sheet")

        let save = state.beginCancellableOperation(try XCTUnwrap(SessionSidecarLocator.saveOperationNames.first), status: "Saving…")
        state.loadPending()
        XCTAssertNil(state.pendingRunInterruption)
        XCTAssertNotNil(state.promotionRun.pendingLoad, "a save is not cut off")
        state.finishCancellableOperation(save)

        state.loadPending()
        state.confirmRunInterruption()
        XCTAssertNil(state.promotionRun.pendingLoad, "loading")
        try await until { !state.datasetSession.isLoading && state.hasDataset }
        XCTAssertEqual(state.unsavedResults, [])
    }

    /// The real runs report their results, and another dataset starts with none (that the load itself forgets the disks of the
    /// dataset before is `LegacySessionDiskRestoreTests`). Mutation: a run's `landed` line removed - red.
    func testTheRunsReportTheirResultsAndAnotherDatasetStartsClean() async throws {
        let state = AppState()
        state.recoveryRecord = nil   // never touch the host's real recovery record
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

    /// The same for the two orientation runs that no other test drives: a preview is a trial, a full scan counts, and so does a
    /// grains map. Mutation: either `landed` line removed - red. (That a preview does not count is said twice, by the run and by
    /// `AppState.unsavedResults`: a full map that a preview replaced on screen is gone too.)
    func testAFullOrientationMapAndAGrainsMapCount() async throws {
        let state = AppState()
        state.recoveryRecord = nil   // never touch the host's real recovery record
        var corner = LoadSpecification()
        corner.scanCrop = AxisCrop(yOffset: 0, xOffset: 0, height: 4, width: 4)
        await state.openDemoFixture(specification: corner)
        let d = try XCTUnwrap(state.descriptor, state.statusText)
        state.navigation.analysisMode = .disks
        await state.runDiskDetection()
        let beam = state.calibrationSession.calibration.referenceOrigin(detectorQX: d.qx, detectorQY: d.qy).point
        let x = Array(repeating: beam.x, count: d.rx * d.ry), y = Array(repeating: beam.y, count: d.rx * d.ry)
        state.calibrationSession.calibration.origin = OriginMaps(
            width: d.rx, height: d.ry, measuredX: x, measuredY: y, fittedX: x, fittedY: y)
        state.calibrationSession.calibration.originProvenance = .fitted

        state.acomSession.modelSelection = .library("al_fcc")
        state.acomSession.quality = .fast
        state.acomSession.backend = .cpu
        state.acomSession.scope = .preview
        let preview = await state.runACOM()
        XCTAssertEqual(preview, .published, state.statusText)
        XCTAssertEqual(state.unsavedResults, [.disks], "a preview is a trial")
        state.acomSession.scope = .fullScan
        let full = await state.runACOM()
        XCTAssertEqual(full, .published, state.statusText)
        XCTAssertEqual(state.unsavedResults, [.disks, .orientation])

        state.phaseMapping.add(try XCTUnwrap(CrystalModelLibrary.model(id: "al_fcc")))
        state.phaseMapping.add(try XCTUnwrap(CrystalModelLibrary.model(id: "mg_hcp")))
        state.phaseMapping.method = .grainsAndPhases
        state.navigation.analysisMode = .phaseMapping
        let grains = await state.runPhaseMapping()
        XCTAssertEqual(grains, .published, state.statusText)
        XCTAssertEqual(state.unsavedResults, [.disks, .orientation, .phase])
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
        XCTAssertEqual(RunInterruptionWording.question(open, running: false, operation: nil, unsaved: []),
                       .init(title: "Open next.h5?", message: "Nothing would be lost now.", goAhead: "Open"),
                       "the run ended while the question stood")
    }
}
