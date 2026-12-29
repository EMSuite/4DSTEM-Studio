//
//  BookmarkResolutionTests.swift
//  A recent dataset on a volume that is not mounted: it must not freeze the window while macOS tries to mount the volume, and it stays
//  in the list. On a disk image of the test's own, never on the recent datasets of the person whose Mac runs the tests.
//

import DSTEMCore
import DSTEMSession
import XCTest
@testable import FourDSTEMStudio

@MainActor
final class BookmarkResolutionTests: XCTestCase {

    /// Mutation: `.withoutMounting` dropped - red. With an unreachable network drive each click then froze the window for 30 s.
    func testResolvingABookmarkNeverMountsItsVolume() {
        XCTAssertTrue(WorkspaceRecoveryStore.resolutionOptions.isSuperset(of: [.withSecurityScope, .withoutUI, .withoutMounting]))
    }

    /// The entry once went from the list with its volume, and the message advised to renew a permission. Mutations: `openRecent` treating
    /// every failed bookmark as a dead one, or the volume's name read from the file system - red.
    func testARecentOnAnUnmountedVolumeStaysInTheList() throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("bookmark-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: scratch) }
        let name = "EMS" + UUID().uuidString.prefix(8)   // an exFAT name has at most 11 characters
        let volume = URL(fileURLWithPath: "/Volumes/\(name)")
        let image = scratch.appendingPathComponent("volume.dmg").path
        let made = try hdiutil(["create", "-size", "32m", "-fs", "ExFAT", "-volname", name, "-o", image])
        try XCTSkipIf(made.status != 0, "hdiutil create: \(made.output)")
        let attached = try hdiutil(["attach", image, "-nobrowse", "-noverify"])
        try XCTSkipIf(attached.status != 0, "hdiutil attach: \(attached.output)")
        addTeardownBlock { _ = try? hdiutil(["detach", volume.path, "-force"]) }

        let file = volume.appendingPathComponent("scan.h5")
        try Data("not a scan".utf8).write(to: file)
        let recent = RecentDataset(id: file.path, displayName: "scan.h5", bookmark: try WorkspaceRecoveryStore.bookmark(for: file),
                                   lastOpened: Date())
        XCTAssertNil(WorkspaceRecoveryStore.unmountedVolumeName(forBookmark: recent.bookmark), "precondition: mounted")
        let detached = try hdiutil(["detach", volume.path, "-force"])
        XCTAssertEqual(detached.status, 0, detached.output)

        let started = Date()
        XCTAssertThrowsError(try WorkspaceRecoveryStore.resolve(recent.bookmark))
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: volume.path), "resolving the bookmark mounted the volume")

        let state = AppState(sessionSidecar: SessionSidecarLocator(defaults: MemoryDefaults()),
                             recents: RecentDatasets(entries: [recent], persist: { _ in }))
        state.recoveryRecord = nil
        state.openRecent(recent)
        XCTAssertNotNil(state.recents.entry(withID: recent.id), "a volume that is away must not cost the person the entry")
        XCTAssertEqual(state.errorMessage, "The volume “\(name)” is not mounted. Connect it in Finder, then open the dataset again.")
    }
}
