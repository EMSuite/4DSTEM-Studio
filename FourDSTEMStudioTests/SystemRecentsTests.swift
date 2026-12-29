import AppKit
import XCTest
import DSTEMSession
@testable import FourDSTEMStudio

/// The Dock's recent files follow the app's list (#306).
@MainActor
final class SystemRecentsTests: XCTestCase {

    /// Records what reaches macOS instead of sending it.
    private final class Recorder: NSDocumentController {
        var noted: [URL] = []
        var clears = 0
        override func noteNewRecentDocumentURL(_ url: URL) { noted.append(url) }
        override func clearRecentDocuments(_: Any?) { clears += 1 }
    }

    private func opened(_ path: String, at seconds: TimeInterval) -> RecentDataset {
        RecentDataset(id: path, displayName: "scan", bookmark: Data(), lastOpened: Date(timeIntervalSince1970: seconds))
    }

    /// Every open is noted, that of the file already in first place too; a cleared list is cleared; taking the newest file off the
    /// list opens nothing. Mutation: the dates not asked - red; `follow` clears where it should note, or notes nothing - red.
    func testEveryOpenIsNotedAndAClearedListIsCleared() {
        _ = NSDocumentController.shared   // the app's own first: the first controller made becomes the shared one
        let recorder = Recorder()
        let one = opened("/data/scan 1.h5", at: 10), two = opened("/data/scan 2.h5", at: 20)

        SystemRecents.follow(from: nil, to: one, in: recorder)
        SystemRecents.follow(from: one, to: two, in: recorder)
        SystemRecents.follow(from: two, to: opened(two.id, at: 30), in: recorder)
        XCTAssertEqual(recorder.noted.map(\.path), [one.id, two.id, two.id])

        SystemRecents.follow(from: two, to: one, in: recorder)
        XCTAssertEqual(recorder.noted.count, 3)
        XCTAssertEqual(recorder.clears, 0)

        SystemRecents.follow(from: one, to: nil, in: recorder)
        XCTAssertEqual(recorder.noted.count, 3)
        XCTAssertEqual(recorder.clears, 1)
    }

    /// The value the scene watches changes when the first file is opened again. Mutation: only its path watched - red.
    func testOpeningTheNewestFileAgainChangesTheFirstEntry() {
        let recents = RecentDatasets(entries: [opened("/data/scan 1.h5", at: 10)], persist: { _ in })
        let before = recents.entries.first
        recents.remember(opened("/data/scan 1.h5", at: 20))
        XCTAssertNotEqual(recents.entries.first, before)
    }
}
