//
//  AppAppearance+App.swift
//  Role: the person's light or dark (Settings > Appearance) on everything the app shows (#592).
//
//  AppKit: SwiftUI's `preferredColorScheme` reaches the one window it is written on. The file panels, the alerts and the Settings
//  window took the system's appearance instead, so a dark Open panel stood over a light app. `NSApplication.appearance` is the
//  one place every window without an appearance of its own looks up to.
//

import AppKit
import DSTEMSession
import SwiftUI

extension AppAppearance {
    /// `nil` for `.system`: the app follows the Mac, also when that changes while it runs.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    /// Gives the whole app this appearance: the open windows at once, and every window and panel after them.
    @MainActor func applyToApp() {
        NSApplication.shared.appearance = nsAppearance
    }
}

extension View {
    /// Keeps the app in the appearance the person chose. On the root of every scene: any of them can be the only one open.
    func appAppearance(_ appearance: AppAppearance) -> some View {
        onChange(of: appearance, initial: true) { appearance.applyToApp() }
    }
}
