//
//  FourDSTEMStudioPadApp.swift
//  Role: the iPad app's entry point. Empty for now: it builds, launches and names itself. The shared rooms come from the Mac app's own
//        folders (App, UI, Support, Resources) once they build for iPadOS; what only the iPad has lives in this folder, which the Mac
//        app does not see.
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

@main
struct FourDSTEMStudioPadApp: App {
    var body: some Scene {
        WindowGroup {
            ContentUnavailableView("4DSTEM Studio", systemImage: "square.grid.3x3", description: Text("This iPad version opens no scans yet."))
                .accessibilityIdentifier("pad.empty")
        }
    }
}
