//
//  OpeningNoteTests.swift
//  How a file was read (a scan taken as a square, pixel sizes that were not taken over) is still on screen when the open is done:
//  the note travels with the dataset's description, and the status line shows it after the first analysis.
//  Red before: the note was set in `activate` and replaced by the load's next stage line before anyone could read it.
//  Nothing here completes `openFileAsync` (it writes the host's real Recents); the calls are the ones it makes.
//

import XCTest
import DSTEMCore
import DSTEMSession
import ShellLayout
@testable import FourDSTEMStudio

@MainActor
final class OpeningNoteTests: XCTestCase {

    private func openedState(_ reader: any FourDDataSource, initialScan: ScanPos? = nil) async throws -> AppState {
        let suite = "mac4dstem.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let state = AppState(sessionSidecar: SessionSidecarLocator(defaults: defaults), recents: RecentDatasets(entries: [], persist: { _ in }))
        state.recoveryRecord = nil   // never restamp the host's real recovery record
        addTeardownBlock { @MainActor in OpenDatasetRegistry.withdraw(state) }
        let descriptor = try await reader.discoverPrimaryDataset()
        let load = state.beginDatasetLoading("Opening…")
        state.datasetSession.prepare(reader: reader, datasets: [descriptor])
        await state.activate(descriptor: descriptor, reader: reader, runInitialAnalysis: false, initialScan: initialScan)
        await state.runOpeningAnalysis()
        state.finishDatasetLoading(owner: load)
        return state
    }

    /// Mutation: leave the note to `activate`, or drop it from the loaded view's descriptor - red.
    func testTheNoteIsReadableOnceTheScanIsOpen() async throws {
        let master = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/DetectorScan/square_master.h5")
        let note = "The file does not state the scan's shape: its 9 patterns were read as a square of 3 x 3."
        let state = try await openedState(try DetectorScanReader(arinaMaster: master.path))
        XCTAssertNotNil(state.resultPresentation.product, state.statusText)
        XCTAssertEqual(state.statusText, note)
        XCTAssertEqual(state.descriptor?.openingNote, note, "the Dataset section and get_window read it here")
        XCTAssertEqual(state.activityLog.messages.filter { $0.hasSuffix(note) }.count, 1, "one line in the log: \(state.activityLog.messages)")

        // A reopen that carries the person's place ends on that place, as for every other file; the note stays in the Dataset section.
        let promoted = try await openedState(try DetectorScanReader(arinaMaster: master.path), initialScan: ScanPos(x: 2, y: 1))
        XCTAssertEqual(promoted.statusText, OpeningAnalysis.patternReadout(ScanPos(x: 2, y: 1)))
    }

    /// Mutation: show the line of a file that has nothing to say - red.
    func testAnyOtherFileEndsOnItsAnalysis() async throws {
        let state = try await openedState(DemoFourDDataSource())
        XCTAssertNil(state.descriptor?.openingNote)
        XCTAssertTrue(state.statusText.hasPrefix("Virtual detector"), state.statusText)
    }
}
