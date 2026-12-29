//
//  SystemRecents.swift
//  Role: tells macOS which dataset was opened last, for the recent files in the Dock menu (#306).
//
//  AppKit: SwiftUI keeps this list for a `DocumentGroup` only. A file chosen there comes back through the window's `onOpenURL`,
//  as one double-clicked in Finder does. The app's own list (`RecentDatasets`) stays the one File > Open Recent shows; the scene
//  follows it, not `RecentDatasets` itself, so a unit test that opens a file leaves the person's lists alone.
//

import AppKit
import DSTEMSession

enum SystemRecents {
    /// `old` and `new` are the first entry of the app's list before and after a change; none after it means the list was cleared.
    /// An older entry in first place means the newest was taken off the list: nothing was opened, and macOS cannot forget one file.
    @MainActor static func follow(from old: RecentDataset?, to new: RecentDataset?, in controller: NSDocumentController) {
        guard let new else { return controller.clearRecentDocuments(nil) }
        if let old, new.lastOpened < old.lastOpened { return }
        controller.noteNewRecentDocumentURL(URL(fileURLWithPath: new.id))
    }
}
