//
//  UnsavedWorkTests.swift
//  #576: closing the window, opening another file or quitting asks when finished results are not in the session file, and Save first
//  is one of the answers. The question of a running analysis alone (#313) stays as `RunInterruptionTests` has it.
//

import XCTest
import AppKit
import DiffractoOrientation
import DSTEMCore
import DSTEMSession
@testable import FourDSTEMStudio

@MainActor
final class UnsavedWorkTests: XCTestCase {

    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("UnsavedWork-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    /// A window with a strain map that no session file holds. `place` is where its session file goes.
    private func window(_ name: String, place: String? = nil, unsaved: Bool = true) throws -> AppState {
        let locator = SessionSidecarLocator(defaults: MemoryDefaults())
        let state = AppState(sessionSidecar: locator)
        state.recoveryRecord = nil
        let descriptor = DatasetDescriptor(filePath: folder.appendingPathComponent(name).path, datasetPath: "/data", shape: [2, 3, 16, 16],
                                           dtypeDescription: "float32", chunkShape: nil)
        state.descriptor = descriptor
        locator.adopt(folder.appendingPathComponent(place ?? "\(name).mac4dstem.h5"), for: descriptor)
        guard unsaved else { return state }
        state.strain.publish(try XCTUnwrap(SyntheticStrain.map()))
        state.unsavedWork.landed(.strain)
        XCTAssertEqual(state.unsavedResults, [.strain], "precondition")
        return state
    }

    private func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), what)
    }

    // MARK: Which results count

    /// Mutations: a run that lands during a save counted as saved; clear() leaving the last dataset's results.
    func testAResultIsUnsavedUntilASaveThatCarriedItIsWritten() {
        let work = UnsavedWork()
        XCTAssertFalse(work.isUnsaved(.strain))
        work.landed(.strain)
        work.landed(.phase)
        let stamp = work.stamp(for: [.strain, .orientation])
        work.landed(.strain)   // again, while the file is written
        work.saved(stamp)
        XCTAssertTrue(work.isUnsaved(.strain), "the newer map is not in the file")
        XCTAssertTrue(work.isUnsaved(.phase), "the save did not carry it")
        work.saved(work.stamp(for: [.strain]))
        XCTAssertFalse(work.isUnsaved(.strain))
        work.clear()
        XCTAssertFalse(work.isUnsaved(.phase))
    }

    /// Which disks a map was made from, and what a removal and a save change. Mutations: a restored map counted as unsaved; a removed one
    /// that the window no longer holds counted; the reason of a map that was replaced kept; `clear()` leaving either.
    func testTheLedgerKnowsWhereAMapCameFrom() {
        let work = UnsavedWork()
        work.landed(.strain, disks: 3)
        XCTAssertTrue(work.isMade(.strain, fromDisks: 3))
        XCTAssertFalse(work.isMade(.strain, fromDisks: 4), "disks detected since are not its own")
        work.restored(.strain, disks: 5)
        XCTAssertFalse(work.isUnsaved(.strain))
        XCTAssertTrue(work.isMade(.strain, fromDisks: 5))
        work.leftTheFile(.strain, stillHeld: true)
        XCTAssertTrue(work.isUnsaved(.strain))

        work.cannotUse(.phase, because: "it is damaged")
        work.cannotUse(.orientation, because: "it is damaged")
        work.leftTheFile(.phase, stillHeld: false)
        XCTAssertFalse(work.isUnsaved(.phase))
        XCTAssertEqual(work.notUsed, [.orientation: "it is damaged"])
        work.landed(.orientation)
        XCTAssertEqual(work.notUsed.count, 1, "the file still has the old one")
        work.saved(work.stamp(for: [.orientation]))
        XCTAssertEqual(work.notUsed, [:])
        work.cannotUse(.phase, because: "it is damaged")
        work.clear()
        XCTAssertEqual(work.notUsed, [:])
        XCTAssertFalse(work.isMade(.strain, fromDisks: 5))
    }

    /// Mutations: a result that was there when the stamp was taken counted; one that landed again since not counted.
    func testOnlyWhatLandedLaterIsNew() {
        let work = UnsavedWork()
        work.landed(.strain)
        let stamp = work.stamp(for: UnsavedWork.Item.allCases)
        XCTAssertEqual(work.landed(since: stamp, among: UnsavedWork.Item.allCases), [])
        work.landed(.phase)
        work.landed(.strain)
        XCTAssertEqual(work.landed(since: stamp, among: UnsavedWork.Item.allCases), [.strain, .phase])
        XCTAssertEqual(work.landed(since: stamp, among: [.phase]), [.phase])
        XCTAssertEqual(work.landed(since: .none, among: UnsavedWork.Item.allCases), [.strain, .phase])
    }

    /// Mutation: the ledger read without asking whether the result is still held.
    func testAResultThatIsGoneIsNotAskedAbout() throws {
        let state = try window("scan.h5")
        state.strain.clear()
        XCTAssertEqual(state.unsavedResults, [])
        XCTAssertTrue(state.windowShouldClose())
    }

    // MARK: The question

    /// Don't Save closes and writes nothing. Mutations: the close not asked about; the question saving on its own.
    func testClosingWithAnUnsavedMapAsks() throws {
        let state = try window("scan.h5")
        var closed = 0
        state.closeWindowWithoutAsking = { closed += 1 }
        XCTAssertFalse(state.windowShouldClose())
        XCTAssertEqual(state.pendingRunInterruption, .close)
        XCTAssertEqual(state.interruptionQuestion(.close), .init(
            title: "Save the Session?", message: "The strain map is not in the session file, and closing the window loses it.",
            save: "Save Session", goAhead: "Don’t Save"))
        state.dismissRunInterruption()
        XCTAssertEqual(closed, 0)
        XCTAssertEqual(state.unsavedResults, [.strain])

        _ = state.windowShouldClose()
        state.confirmRunInterruption()
        XCTAssertEqual(closed, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    /// Mutations: closing before the file is written; closing although the save failed.
    func testSaveClosesOnlyOnceTheFileIsWritten() async throws {
        let state = try window("scan.h5")
        let file = folder.appendingPathComponent("scan.h5.mac4dstem.h5")
        var written: Bool?
        state.closeWindowWithoutAsking = { written = FileManager.default.fileExists(atPath: file.path) }
        _ = state.windowShouldClose()
        state.confirmRunInterruption(saving: true)
        try await waitUntil("the window closes") { written != nil }
        XCTAssertEqual(written, true)
        XCTAssertEqual(try BraggVectorEMDWriter.loadWorkingMaps(from: file).count, 1)

        let failing = try window("other.h5", place: "no/such/folder/other.mac4dstem.h5")
        var closed = false
        failing.closeWindowWithoutAsking = { closed = true }
        _ = failing.windowShouldClose()
        failing.confirmRunInterruption(saving: true)
        try await waitUntil("the failure is said") { failing.errorMessage != nil }
        XCTAssertFalse(closed, "a failed save must not lose the map")
        XCTAssertEqual(failing.unsavedResults, [.strain])
    }

    /// An orientation map whose crystal the window no longer has cannot be written. Save was the answer, so what the save left out is asked
    /// about again, and an app that was to quit stays and says why. Mutations: closing, or quitting, after any save that did not fail.
    func testWhatASaveLeavesOutIsAskedAboutAgain() async throws {
        func hold(_ state: AppState) throws {
            state.acomSession.orientationMap = try WorkingMapCodec.orientation(from: WorkingMapCodecTests.orientation()).0
            state.acomSession.lastRunScope = .fullScan
            state.unsavedWork.landed(.orientation)
            XCTAssertEqual(state.unsavedResults, [.strain, .orientation], "precondition")
        }
        let state = try window("scan.h5")
        try hold(state)
        var closed = 0
        state.closeWindowWithoutAsking = { closed += 1 }
        _ = state.windowShouldClose()
        state.confirmRunInterruption(saving: true)
        try await waitUntil("asked again") { state.pendingRunInterruption == .close }
        XCTAssertEqual(state.unsavedResults, [.orientation], state.statusText)
        XCTAssertEqual(state.askedInterruption?.question.message,
                       "The orientation map is not in the session file, and closing the window loses it.")
        XCTAssertEqual(closed, 0)
        state.confirmRunInterruption()
        XCTAssertEqual(closed, 1)

        let quitting = try window("other.h5")
        try hold(quitting)
        RunGuard.enroll(quitting)
        defer { RunGuard.withdraw(quitting) }
        var replies: [Bool] = []
        XCTAssertEqual(RunGuard.shouldTerminate { replies.append($0) }, .terminateLater)
        quitting.confirmRunInterruption(saving: true)
        try await waitUntil("an answer") { !replies.isEmpty }
        XCTAssertEqual(replies, [false])
        XCTAssertEqual(quitting.statusText, "\(AppName.display) did not quit: the orientation map is still not in the session file")
    }

    /// The file can keep a picture of a grain map, not the map. The question said so, and Save does not ask about it a second time.
    /// Mutation: every result asked about again, so that a window with a reconstruction never closes on Save.
    func testWhatTheFileCannotKeepIsAskedAboutOnce() async throws {
        func hold(_ state: AppState) throws {
            state.phaseMapping.publish(try WorkingMapCodecTests.structureRun().map, ranWith: PhaseMappingProduct.RunRecord(
                phaseSignature: "", reference: PhaseReferenceSettings(), matching: PhaseVectorSettings(), libraryEntryCount: 0,
                matrixEntryIndex: -1, matrixInPlaneDegrees: .nan, worstChanceMatchPercent: 0, invAngstromPerPixel: 0.02,
                qScaleIsPhysical: true, peakCount: 5, calibration: .init(calibration: Calibration(), referenceOrigin: (8, 8)),
                orientationSource: .grains))
            state.unsavedWork.landed(.grains)
            XCTAssertEqual(state.unsavedResults, [.strain, .grains], "precondition")
        }
        let state = try window("scan.h5")
        try hold(state)
        var closed = 0
        state.closeWindowWithoutAsking = { closed += 1 }
        _ = state.windowShouldClose()
        XCTAssertNotNil(state.askedInterruption?.question.save)
        state.confirmRunInterruption(saving: true)
        try await waitUntil("the window closes") { closed == 1 }
        XCTAssertNil(state.pendingRunInterruption)
        XCTAssertEqual(state.unsavedResults, [.grains])

        let quitting = try window("other.h5")
        try hold(quitting)
        RunGuard.enroll(quitting)
        defer { RunGuard.withdraw(quitting) }
        var replies: [Bool] = []
        XCTAssertEqual(RunGuard.shouldTerminate { replies.append($0) }, .terminateLater)
        quitting.confirmRunInterruption(saving: true)
        try await waitUntil("an answer") { !replies.isEmpty }
        XCTAssertEqual(replies, [true], quitting.statusText)
    }

    /// Load in the Open with Options sheet (#606) can be answered with a save too: the map is in the file before the other dataset comes. A
    /// sheet that went while the file was written loads nothing. Mutations: loading before the save; loading without its sheet.
    func testSaveAnswersLoadToo() async throws {
        let reader = DemoFourDDataSource(), next = folder.appendingPathComponent("next.h5")
        func sheet() async throws -> PendingLoad {
            PendingLoad(source: try await reader.discoverPrimaryDataset(), reader: reader, url: next, accessedSecurityScope: false, fileByteCount: nil)
        }
        let state = try window("scan.h5"), file = folder.appendingPathComponent("scan.h5.mac4dstem.h5")
        state.promotionRun.replace(with: try await sheet())
        state.loadPending()
        XCTAssertEqual(state.pendingRunInterruption, .load(next))
        state.confirmRunInterruption(saving: true)
        XCTAssertNotNil(state.promotionRun.pendingLoad, "the file is written first")
        try await waitUntil("the load begins") { state.promotionRun.pendingLoad == nil }
        XCTAssertEqual(try BraggVectorEMDWriter.loadWorkingMaps(from: file).count, 1)
        try await waitUntil("the other dataset is in") { !state.datasetSession.isLoading && state.descriptor?.filePath != folder.appendingPathComponent("scan.h5").path }

        let left = try window("left.h5")
        left.promotionRun.replace(with: try await sheet())
        left.loadPending()
        left.confirmRunInterruption(saving: true)
        left.discardPendingLoad()
        try await waitUntil("the map is saved") { left.unsavedResults.isEmpty && !left.isBusy }
        XCTAssertEqual(left.descriptor?.fileName, "left.h5")
        XCTAssertNotNil(left.strain.map)

        // The same with another map that comes while the file is written: no question about a sheet that is not there.
        let late = try window("late.h5")
        late.promotionRun.replace(with: try await sheet())
        late.loadPending()
        late.confirmRunInterruption(saving: true)
        for _ in 0..<1000 where !late.isBusy { await Task.yield() }
        late.unsavedWork.landed(.strain)
        late.discardPendingLoad()
        try await waitUntil("the file is written") { !late.isBusy }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(late.unsavedResults, [.strain], "precondition: it is not in the file")
        XCTAssertNil(late.pendingRunInterruption)
    }

    /// "Ignore Session…" says that the session file stays as it is: this window's work goes into a file of its own, which is the
    /// dataset's session from then on. (That Save Session asks where, instead of writing into the old one, is seen through the door:
    /// `AgentDoorSaveSessionTests`.) Mutations: the file not remembered; a damaged one that keeps saving off; Reopen at Full Extent
    /// reading the session after all; Change Session File copying the old results into the new file; the name of a file that is there.
    func testASessionLeftAsideStaysAsItIs() async throws {
        let first = try window("scan.h5"), old = folder.appendingPathComponent("scan.h5.mac4dstem.h5")
        let written = await first.saveSession()
        XCTAssertTrue(written, first.statusText)
        let before = try Data(contentsOf: old)

        let state = try window("scan.h5"), descriptor = try XCTUnwrap(state.descriptor), sidecar = state.sessionSidecar
        state.ignoreSessionForDatasetID = URL(fileURLWithPath: descriptor.filePath).standardizedFileURL.path
        // A file that could not be read is a reason to leave it aside, and none to refuse a save that goes elsewhere.
        sidecar.noteUnreadable("damaged")
        state.gates.noteSidecarRestoreFailed(.unreadable, message: "damaged")
        state.diskCentreLabels.noteSidecarLabelsNotRestored()
        XCTAssertFalse(state.gates.mayWriteSidecar, "precondition")
        for open in ["the open", "Reopen at Full Extent"] {
            let snapshot = await state.loadSessionSnapshot(for: descriptor)
            XCTAssertNil(snapshot, open)
            XCTAssertNil(state.ignoreSessionForDatasetID, open)
            XCTAssertTrue(sidecar.isSetAside(sidecar.location(for: descriptor)), open)
        }
        XCTAssertFalse(sidecar.mayClaimNothingSaved(hasSidecar: false))
        XCTAssertTrue(state.gates.mayWriteSidecar)
        XCTAssertNil(sidecar.unreadableReason)
        XCTAssertFalse(state.diskCentreLabels.sidecarHoldsUnrestoredLabels)

        let fresh = sidecar.freeLocation(forSourcePath: descriptor.filePath)
        XCTAssertEqual(fresh.lastPathComponent, "scan session 2.mac4dstem.h5")
        state.adoptSessionSidecar(at: fresh, movingFrom: old, for: descriptor)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fresh.path), "the old results do not come along")
        XCTAssertFalse(sidecar.isSetAside(sidecar.location(for: descriptor)))
        let saved = await state.saveSession()
        XCTAssertTrue(saved, state.statusText)
        XCTAssertEqual(try BraggVectorEMDWriter.loadWorkingMaps(from: fresh).count, 1)
        XCTAssertEqual(try Data(contentsOf: old), before)
        XCTAssertNil(sidecar.setAside)
        XCTAssertEqual(sidecar.freeLocation(forSourcePath: descriptor.filePath).lastPathComponent, "scan session 3.mac4dstem.h5")

        // A plain open reads the session again, and without a file there is nothing to leave aside.
        sidecar.leaveAside(old)
        sidecar.release()
        XCTAssertNil(sidecar.setAside)
        sidecar.leaveAside(folder.appendingPathComponent("missing.mac4dstem.h5"))
        XCTAssertNil(sidecar.setAside)
    }

    /// Whatever would replace the dataset waits for a save that is being written: going ahead would cancel it.
    /// Mutation: the save counted as an idle window.
    func testNothingReplacesTheDatasetDuringASave() async throws {
        let state = try window("scan.h5", unsaved: false)
        let token = state.beginCancellableOperation("Session file", status: "Saving the session…")
        for action in [RunInterruption.open(folder.appendingPathComponent("next.h5"), configure: true), .reopenWhole] {
            XCTAssertTrue(state.askBeforeInterruptingRun(action), "\(action)")
            XCTAssertNil(state.pendingRunInterruption, "\(action)")
            XCTAssertTrue(state.statusText.hasPrefix("Still saving the session file — "), state.statusText)
        }
        state.finishCancellableOperation(token)
        XCTAssertFalse(state.askBeforeInterruptingRun(.reopenWhole))
    }

    /// Opening another file: asked once, and going ahead does not ask again. Mutation: the open's own guard not waived.
    func testOpeningAnotherFileAsksOnce() throws {
        let state = try window("scan.h5")
        let next = URL(fileURLWithPath: "/nonexistent/next.h5")
        state.openFile(url: next)
        XCTAssertEqual(state.pendingRunInterruption, .open(next, configure: false))
        XCTAssertEqual(state.interruptionQuestion(.open(next, configure: false)).message,
                       "The strain map is not in the session file, and opening next.h5 loses it.")
        state.confirmRunInterruption()
        XCTAssertNil(state.pendingRunInterruption)
        XCTAssertFalse(state.unsavedWork.isWaived, "only this open was confirmed")
    }

    /// The window that has the file already says so before anything is asked: Save, or losing the map, would be for nothing.
    /// Mutation: the question first.
    func testAFileAnotherWindowHoldsIsRefusedBeforeTheQuestion() async throws {
        let state = try window("scan.h5"), other = try window("next.h5", unsaved: false)
        defer { for state in [state, other] { OpenDatasetRegistry.withdraw(state) } }
        let next = folder.appendingPathComponent("next.h5")
        for configure in [false, true] {
            state.errorMessage = nil
            if configure { state.openFileForConfiguration(url: next) } else { state.openFile(url: next) }
            XCTAssertNil(state.pendingRunInterruption, "configure \(configure)")
            try await waitUntil("refused, configure \(configure)") { state.errorMessage != nil && !state.openInFlight }
            XCTAssertNotNil(state.strain.map)
        }
    }

    /// Reopen at Full Extent runs the recipe on the whole file; the maps of the loaded part go. Mutations: the reopen not asked about;
    /// going ahead asking again; the answer to an open's question given here.
    func testReopeningTheWholeFileAsks() async throws {
        let state = try window("scan.h5")
        await state.reopenAtFullExtent()
        XCTAssertEqual(state.pendingRunInterruption, .reopenWhole)
        XCTAssertEqual(state.askedInterruption?.question, .init(
            title: "Save the Session?",
            message: "The strain map is not in the session file, and reopening the whole file loses it. "
                + "If you save, remove it in Results again before you save the whole file’s maps.",
            save: "Save Session", goAhead: "Don’t Save"))
        state.dismissRunInterruption()
        XCTAssertEqual(state.unsavedResults, [.strain])

        state.unsavedWork.landed(.disks)
        XCTAssertEqual(state.resultsLost(by: .reopenWhole), [.strain], "the window holds no disks")
        let clean = try window("clean.h5", unsaved: false)
        XCTAssertFalse(clean.askBeforeInterruptingRun(.reopenWhole))
    }

    /// The dialog fades out after its button was pressed: by then the map is saved or gone, and the words must not change under it.
    /// Mutation: the question made afresh for every drawing.
    func testTheWordsStayWhileTheDialogCloses() throws {
        let state = try window("scan.h5")
        state.closeWindowWithoutAsking = {}
        _ = state.windowShouldClose()
        let asked = try XCTUnwrap(state.askedInterruption?.question)
        XCTAssertEqual(asked.title, "Save the Session?")
        state.confirmRunInterruption()
        state.strain.clear()
        state.unsavedWork.clear()
        XCTAssertNil(state.pendingRunInterruption)
        XCTAssertEqual(state.askedInterruption?.question, asked)
    }

    /// Two answers to one dialog could not be told apart. Mutation: the later action taking the place of the one asked about.
    func testOneQuestionAtATime() throws {
        let state = try window("scan.h5")
        XCTAssertFalse(state.windowShouldClose())
        state.openFile(url: URL(fileURLWithPath: "/nonexistent/next.h5"))
        XCTAssertEqual(state.pendingRunInterruption, .close)
        XCTAssertEqual(state.statusText, "Answer the question in this window first")

        RunGuard.enroll(state)
        defer { RunGuard.withdraw(state) }
        XCTAssertEqual(RunGuard.shouldTerminate { _ in XCTFail("nothing to answer") }, .terminateCancel)
        XCTAssertEqual(state.pendingRunInterruption, .close)
    }

    /// A phase map that finishes while the question about the strain map is on screen was not answered for.
    /// Mutation: going ahead with the answer to the older question.
    func testAResultThatLandsMeanwhileIsAskedAbout() async throws {
        let state = try window("scan.h5")
        var closed = 0
        state.closeWindowWithoutAsking = { closed += 1 }
        _ = state.windowShouldClose()
        state.resultPresentation.setBraggVectors(BraggVectors(scanWidth: 3, scanHeight: 2, peaks: Array(repeating: [], count: 6)))
        state.unsavedWork.landed(.disks)
        state.confirmRunInterruption()
        XCTAssertEqual(closed, 0)
        try await waitUntil("asked again") { state.pendingRunInterruption == .close }
        XCTAssertEqual(state.askedInterruption?.question.message,
                       "The detected disks and the strain map are not in the session file, and closing the window loses them.")
        state.confirmRunInterruption()
        XCTAssertEqual(closed, 1)
    }

    /// The close button of a window with something to lose carries the dot, as a document's does, and that button asks. Mutations:
    /// `isDocumentEdited` set only when the value changes, so a window that opens with it set never shows it; the delegate not put in.
    func testTheWindowsCloseButtonShowsTheDotAndAsks() throws {
        let state = try window("scan.h5")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = WindowCloseGuard.GuardView(appState: state)
        view.isEdited = true
        XCTAssertFalse(window.isDocumentEdited)
        window.contentView?.addSubview(view)
        XCTAssertTrue(window.isDocumentEdited)
        view.isEdited = false
        XCTAssertFalse(window.isDocumentEdited)

        XCTAssertEqual(window.delegate?.windowShouldClose?(window), false)
        XCTAssertEqual(state.pendingRunInterruption, .close)
        state.dismissRunInterruption()
        state.strain.clear()
        XCTAssertEqual(window.delegate?.windowShouldClose?(window), true)
    }

    /// While one open is under way a second one is told so, not asked about the results the first already answered for.
    /// Mutation: `unsavedResults` ignoring the load.
    func testNothingIsAskedWhileADatasetLoads() throws {
        let state = try window("scan.h5")
        XCTAssertTrue(state.claimOpen())
        XCTAssertEqual(state.unsavedResults, [])
        state.releaseOpenClaim()
        XCTAssertEqual(state.unsavedResults, [.strain], "an open that failed leaves the map unsaved")
    }

    /// The sentences are English on a Mac of any language. Mutation: `ListFormatter.localizedString`, which a German Mac joins with "und".
    func testTheListIsEnglish() {
        XCTAssertEqual(UnsavedWork.list([.strain, .phase]), "the strain map and the phase map")
        XCTAssertEqual(SentenceList.and(["a", "b", "c"]), "a, b, and c")
        XCTAssertEqual(SentenceList.and(["a"]), "a")
    }

    /// Mutations: a running analysis dropped from the sentence; Save offered where the file cannot be written.
    func testTheQuestionSaysWhatWouldBeLost() {
        let both = RunInterruptionWording.question(.quit, running: true, operation: "Phase mapping", unsaved: [.disks, .strain], mayBeSaved: true)
        XCTAssertEqual(both.title, "Stop Phase mapping and Save the Session?")
        XCTAssertEqual(both.message, "Phase mapping is still running. Quitting \(AppName.display) stops it, and what it has computed so far is lost. "
            + "The detected disks and the strain map are not in the session file, and quitting \(AppName.display) loses them.")
        XCTAssertEqual(both.save, "Stop, Save and Quit")
        XCTAssertEqual(both.goAhead, "Stop and Quit Without Saving")

        let refused = RunInterruptionWording.question(.close, running: false, operation: nil, unsaved: [.phase], mayBeSaved: false)
        XCTAssertEqual(refused.title, "Close Without Saving?")
        XCTAssertNil(refused.save)
        XCTAssertEqual(refused.goAhead, "Close Without Saving")
        XCTAssertEqual(refused.message, "The phase map is not in the session file, and closing the window loses it. "
            + "The session file cannot be written now: Cancel, and the Session section of the sidebar says why.")

        let picture = RunInterruptionWording.question(.close, running: false, operation: nil, unsaved: [.ptychography], mayBeSaved: true)
        XCTAssertEqual(picture, .init(
            title: "Discard the Results?",
            message: "The ptychography reconstruction is not in the session file, and closing the window loses it. "
                + "The session file can only keep a picture of it (Save Current Result to Session).",
            save: nil, goAhead: "Discard and Close"), "Save would not keep it")
        let noPicture = RunInterruptionWording.question(.close, running: false, operation: nil, unsaved: [.ptychography], mayBeSaved: false)
        XCTAssertEqual(noPicture.message, "The ptychography reconstruction is not in the session file, and closing the window loses it. "
            + "The session file cannot be written now: Cancel, and the Session section of the sidebar says why.",
                       "Save Current Result to Session would be refused too")
        let mixed = RunInterruptionWording.question(.quit, running: false, operation: nil, unsaved: [.strain, .parallax], mayBeSaved: true)
        XCTAssertEqual(mixed.message, "The strain map and the parallax reconstruction are not in the session file, and quitting "
            + "\(AppName.display) loses them. Saving keeps the strain map. Of the parallax reconstruction the session file can only keep a "
            + "picture (Save Current Result to Session).")
        XCTAssertEqual(mixed.save, "Save Session")

        let run = RunInterruptionWording.question(.close, running: true, operation: "Phase mapping", unsaved: [], mayBeSaved: true)
        XCTAssertEqual(run, .init(title: "Stop Phase mapping?", message: RunInterruptionWording.message(.close, operation: "Phase mapping"),
                                  save: nil, goAhead: "Stop and Close"), "a run alone is asked about as before")
    }

    // MARK: Quit

    /// Every window with unsaved results is asked, one after the other, and nothing is written or quit before the last answer.
    /// Mutations: quitting on the first answer; saving at once; a Cancel at the second window after the first was saved.
    func testQuitAsksEachWindowAndActsAfterTheLast() async throws {
        let first = try window("a.h5"), second = try window("b.h5"), clean = try window("c.h5", unsaved: false)
        for state in [first, second, clean] { RunGuard.enroll(state) }
        defer { for state in [first, second, clean] { RunGuard.withdraw(state) } }
        var replies: [Bool] = []
        XCTAssertEqual(RunGuard.shouldTerminate { replies.append($0) }, .terminateLater)
        XCTAssertEqual(first.pendingRunInterruption, .quit)
        XCTAssertNil(second.pendingRunInterruption, "one question at a time")
        first.confirmRunInterruption(saving: true)
        XCTAssertEqual(second.pendingRunInterruption, .quit)
        XCTAssertNil(clean.pendingRunInterruption)
        second.dismissRunInterruption()
        XCTAssertEqual(replies, [false])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [], "Cancel: nothing was written")
        XCTAssertEqual(first.unsavedResults, [.strain])

        XCTAssertEqual(RunGuard.shouldTerminate { replies.append($0) }, .terminateLater)
        first.confirmRunInterruption(saving: true)
        second.confirmRunInterruption()
        try await waitUntil("the app quits") { replies.count == 2 }
        XCTAssertEqual(replies, [false, true])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["a.h5.mac4dstem.h5"], "the one that said Save")
    }

    /// A map that lands in the first window after its Don't Save, while the second one is asked, is asked about before the app quits; so is
    /// one in a window that had nothing to ask about. Mutation: quitting on the answers alone.
    func testQuitAsksAgainAboutWhatLandedMeanwhile() async throws {
        let first = try window("a.h5"), second = try window("b.h5"), clean = try window("c.h5", unsaved: false)
        for state in [first, second, clean] { RunGuard.enroll(state) }
        defer { for state in [first, second, clean] { RunGuard.withdraw(state) } }
        var replies: [Bool] = []
        XCTAssertEqual(RunGuard.shouldTerminate { replies.append($0) }, .terminateLater)
        first.confirmRunInterruption()
        XCTAssertEqual(second.pendingRunInterruption, .quit)
        first.unsavedWork.landed(.strain)
        clean.strain.publish(try XCTUnwrap(SyntheticStrain.map()))
        clean.unsavedWork.landed(.strain)
        second.confirmRunInterruption()
        XCTAssertEqual(replies, [])
        XCTAssertEqual(first.pendingRunInterruption, .quit)
        first.confirmRunInterruption()
        XCTAssertEqual(clean.pendingRunInterruption, .quit)
        clean.confirmRunInterruption()
        try await waitUntil("the app quits") { !replies.isEmpty }
        XCTAssertEqual(replies, [true])
    }

    /// A run that an agent starts in a window after its answer, or in one that had nothing to ask about, was not named by any question; the
    /// runs that were there when the quit began were. Mutations: the last answer stopping every run; an old run asked about again.
    func testQuitAsksAboutARunThatBeganMeanwhile() async throws {
        let first = try window("a.h5"), second = try window("b.h5"), clean = try window("c.h5", unsaved: false)
        for state in [first, second, clean] { RunGuard.enroll(state) }
        defer { for state in [first, second, clean] { RunGuard.withdraw(state) } }
        let old = second.beginCancellableOperation("Phase mapping", status: "Mapping…")
        var replies: [Bool] = []
        XCTAssertEqual(RunGuard.shouldTerminate { replies.append($0) }, .terminateLater)
        first.confirmRunInterruption()
        XCTAssertEqual(second.pendingRunInterruption, .quit)
        let inFirst = first.beginCancellableOperation("Strain mapping", status: "Mapping…")
        let inClean = clean.beginCancellableOperation("Orientation mapping", status: "Mapping…")
        second.confirmRunInterruption()
        XCTAssertEqual(first.pendingRunInterruption, .quit)
        XCTAssertEqual(first.askedInterruption?.question.message.contains("Strain mapping is still running"), true)
        XCTAssertFalse(inFirst.isCancelled || inClean.isCancelled || old.isCancelled, "nothing stops before the last answer")
        first.confirmRunInterruption()
        XCTAssertEqual(clean.pendingRunInterruption, .quit)
        clean.confirmRunInterruption()
        XCTAssertEqual(replies, [true])
        XCTAssertFalse(first.isBusy || second.isBusy || clean.isBusy)
    }

    /// While Quit writes the sessions a window that did not say Save can still get a result. Mutation: the app quitting on the save alone.
    func testAResultThatLandsWhileQuitSavesKeepsTheApp() async throws {
        let saves = try window("a.h5"), clean = try window("b.h5", unsaved: false)
        for state in [saves, clean] { RunGuard.enroll(state) }
        defer { for state in [saves, clean] { RunGuard.withdraw(state) } }
        var replies: [Bool] = []
        XCTAssertEqual(RunGuard.shouldTerminate { replies.append($0) }, .terminateLater)
        saves.confirmRunInterruption(saving: true)
        clean.strain.publish(try XCTUnwrap(SyntheticStrain.map()))
        clean.unsavedWork.landed(.strain)
        try await waitUntil("an answer") { !replies.isEmpty }
        XCTAssertEqual(replies, [false])
        XCTAssertEqual(clean.statusText, "\(AppName.display) did not quit: a result has come in that is not in the session file")
    }

    /// Mutation: the reply sent although a save failed.
    func testAFailedSaveKeepsTheApp() async throws {
        let state = try window("a.h5", place: "no/such/folder/a.mac4dstem.h5")
        RunGuard.enroll(state)
        defer { RunGuard.withdraw(state) }
        var replies: [Bool] = []
        XCTAssertEqual(RunGuard.shouldTerminate { replies.append($0) }, .terminateLater)
        state.confirmRunInterruption(saving: true)
        try await waitUntil("an answer") { !replies.isEmpty }
        XCTAssertEqual(replies, [false])
    }

    // MARK: Agents

    /// An agent's open neither raises the question nor loses the results. Mutation: `openRefusal` asking about the run alone.
    func testAnAgentsOpenIsRefusedUntilItSaysSo() throws {
        let state = try window("scan.h5")
        XCTAssertNotNil(Mac4DSTEMAgentDoor.openRefusal(state, discardUnsaved: false))
        XCTAssertNil(Mac4DSTEMAgentDoor.openRefusal(state, discardUnsaved: true))
        XCTAssertNil(state.pendingRunInterruption)
        XCTAssertNil(Mac4DSTEMAgentDoor.openRefusal(try window("clean.h5", unsaved: false), discardUnsaved: false))

        // The person is being asked about this dataset: another one must not come under the answer.
        _ = state.windowShouldClose()
        XCTAssertNotNil(Mac4DSTEMAgentDoor.openRefusal(state, discardUnsaved: true))
        state.dismissRunInterruption()
        XCTAssertNil(Mac4DSTEMAgentDoor.openRefusal(state, discardUnsaved: true))
        let sentence = RunInterruptionWording.doorRefusal(unsaved: [.strain, .phase])
        for part in ["the strain map and the phase map", "save_session", "discard_unsaved"] { XCTAssertTrue(sentence.contains(part), sentence) }
        let pictures = RunInterruptionWording.doorRefusal(unsaved: [.ptychography])
        XCTAssertFalse(pictures.contains("save_session"), "it would not keep it: \(pictures)")
        XCTAssertTrue(pictures.contains("export_result, then pass discard_unsaved true"), "an export alone does not open the way: \(pictures)")
        let mixed = RunInterruptionWording.doorRefusal(unsaved: [.strain, .grains])
        XCTAssertTrue(mixed.contains("save_session first, which keeps the strain map. It cannot keep the grain map"), mixed)
    }

    /// An open in two steps: what the first was told to discard is not refused again at the second, what landed between them is.
    /// Mutations: the second step not asking; the second step asking about everything again.
    func testTheSecondStepOfAnOpenAsksAboutWhatIsNew() throws {
        let state = try window("scan.h5")
        XCTAssertEqual(state.unsavedWork.waived, .none, "nothing was agreed to yet")
        var answered = UnsavedWork.Stamp.none
        state.unsavedWork.withoutAsking { answered = state.unsavedWork.waived }
        XCTAssertNil(Mac4DSTEMAgentDoor.openRefusal(state, discardUnsaved: false, answered: answered))
        state.unsavedWork.landed(.strain)
        let refusal = Mac4DSTEMAgentDoor.openRefusal(state, discardUnsaved: false, answered: answered)
        XCTAssertNotNil(refusal)
        XCTAssertNil(Mac4DSTEMAgentDoor.openRefusal(state, discardUnsaved: true, answered: answered))
        XCTAssertNotNil(Mac4DSTEMAgentDoor.openRefusal(state, discardUnsaved: false, by: .reopenWhole))
    }
}
