//
//  AgentFolderPanel.swift
//  Settings > Agents > Folder > Choose… (mac4DSTEM#457). AppKit's open panel, because SwiftUI's `.fileImporter` on a Section of
//  the Settings scene's Form never presented: the button did nothing, so the agent folder could not be set.
//

#if canImport(AppKit)
import AppKit
#endif

@MainActor
enum AgentFolderPanel {
    /// The panel the button opens: one folder, nothing else.
    static func make() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "The one folder an agent may list, open and, with saving on, save into."
        return panel
    }

    /// The bookmark of the folder the person chose, or nil when they cancelled.
    static func choose() async -> Data? {
        let panel = make()
        let response = await withCheckedContinuation { continuation in
            panel.begin { continuation.resume(returning: $0) }
        }
        guard response == .OK, let folder = panel.url else { return nil }
        return AgentFolder.bookmark(for: folder)
    }
}
