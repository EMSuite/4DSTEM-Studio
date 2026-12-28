//
//  UnsavedWorkTests.swift
//  #576: closing the window, opening another file or quitting asks when finished results are not in the session file, and Save first
//  is one of the answers. The question of a running analysis alone (#313) stays as `RunInterruptionTests` has it.
//

import XCTest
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
        let suite = "mac4dstem.tests.\(UUID().uuidString)"
        let locator = SessionSidecarLocator(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let state = AppState(sessionSidecar: locator)
        state.recoveryRecord = nil
        let descriptor = DatasetDescriptor(filePath: folder.appendingPathComponent(name).path, datasetPath: "/data", shape: [2, 3, 16, 16],
                                           dtypeDescription: "float32", chunkShape: nil)
        state.descriptor = descriptor
        locator.adopt(folder.appendingPathComponent(place ?? "\(name).mac4dstem.h5"), for: descriptor)
        guard unsaved else { return state }
        state.strain.publish(try XCTUnwrap(StrainFrameTests.syntheticStrainMap()))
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
        let both = RunInterruptionWording.question(.quit, running: true, operation: "Phase mapping", unsaved: [.disks, .strain], saveRefusal: nil)
        XCTAssertEqual(both.title, "Stop Phase mapping and Save the Session?")
        XCTAssertEqual(both.message, "Phase mapping is still running. Quitting \(AppName.display) stops it, and what it has computed so far is lost. "
            + "The detected disks and the strain map are not in the session file, and quitting \(AppName.display) loses them.")
        XCTAssertEqual(both.save, "Stop, Save and Quit")
        XCTAssertEqual(both.goAhead, "Stop and Quit Without Saving")

        let refused = RunInterruptionWording.question(.close, running: false, operation: nil, unsaved: [.phase], saveRefusal: "The file is damaged.")
        XCTAssertEqual(refused.title, "Close Without Saving?")
        XCTAssertNil(refused.save)
        XCTAssertEqual(refused.goAhead, "Close Without Saving")
        XCTAssertTrue(refused.message.hasSuffix("The session cannot be saved now. The file is damaged."), refused.message)

        let run = RunInterruptionWording.question(.close, running: true, operation: "Phase mapping", unsaved: [], saveRefusal: nil)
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
        let sentence = RunInterruptionWording.doorRefusal(unsaved: [.strain, .phase])
        for part in ["the strain map and the phase map", "save_session", "discard_unsaved"] { XCTAssertTrue(sentence.contains(part), sentence) }
    }
}
