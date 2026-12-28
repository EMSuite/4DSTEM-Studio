//
//  PaneSelection.swift
//  Which of the two panes the Direction control drives: chosen by a click, shown by an outline.
//

import ShellControls
import ShellLayout
import ShellMetal
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DiffractoCore
import DSTEMCore
import DSTEMSession
#endif

// MARK: - Which pane the Direction control drives

/// An accent outline on the pane the Imaging Direction currently drives.
///
/// This is NOT the retired pane focus model — it routes nothing and writes
/// nothing. It draws the answer to one question the Settings tab already
/// asks: which of the two panes does dragging act on. It therefore appears
/// only in Imaging, the one workspace where that choice exists; elsewhere
/// `activePane` decides nothing and an outline would be noise. Click a pane
/// to select it — the outline moves and the Settings tab follows.
///
/// Owner decision, reversing an earlier retirement of this click path: a
/// picture doing nothing on click is not how a Mac app behaves, and the
/// accent outline already looks exactly like a selection. Selection driving
/// the inspector is the Xcode/Keynote idiom, not a violation of it — what
/// made the earlier behaviour confusing was that nothing showed WHAT had
/// been selected, and `ActivePaneOutline` now does.
///
/// `simultaneousGesture` so it composes with the detector drag, the scan
/// scrub and the ROI handles rather than swallowing them; `TapGesture` so a
/// drag that merely passes over a pane does not steal the selection. Writing
/// `activePane` directly is the same idiom the ROI handles already use, and
/// keeps this out of `AppState`, whose line budget `inventory` measures.
private struct SelectsPaneOnClick: ViewModifier {
    @Environment(AppState.self) private var appState
    let pane: ActivePane

    func body(content: Content) -> some View {
        content.simultaneousGesture(TapGesture().onEnded {
            guard appState.hasDataset, appState.activePane != pane else { return }
            appState.activePane = pane
        })
    }
}

extension View {
    func selectsPaneOnClick(_ pane: ActivePane) -> some View {
        modifier(SelectsPaneOnClick(pane: pane))
    }
}

struct ActivePaneOutline: View {
    @Environment(AppState.self) private var appState
    let pane: ActivePane

    var body: some View {
        if appState.navigation.analysisMode == .virtualDetector,
           appState.navigation.workspaceArea == .image,
           appState.hasDataset,
           appState.activePane == pane {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
