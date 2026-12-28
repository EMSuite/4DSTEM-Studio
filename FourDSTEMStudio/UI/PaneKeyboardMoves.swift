//
//  PaneKeyboardMoves.swift
//  Moving through the scan and over the pattern without a pointer: arrow keys and the matching VoiceOver actions.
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

/// A small map of the scan with the selected position marked, to click or drag
/// in: a detector-domain or reconstruction result cannot be clicked to pick a
/// scan position, so the scan gets one of its own (`ScanNavigatorPlacement`
/// decides when). Drawn by `DiffractionPane`, at its top-trailing corner, beside
/// the pattern it drives; in the real-space pane it covered the result's data
/// (the lattice of a reconstruction, the upper right of a Bragg-vector map:
/// polish drive 2026-10-01; owner card Q3 a, 2026-10-04).
///
/// One step of the scan position, by name: the accessibility twin of a click on the scan image (the marker handle in the
/// real-space pane and the navigator inset both offer it; `AppState.scrubTo` clamps to the scan).
nonisolated enum ScanMove: CaseIterable {
    case left, right, up, down
    var delta: (dx: Int, dy: Int) {
        switch self {
        case .left: (-1, 0)
        case .right: (1, 0)
        case .up: (0, -1)
        case .down: (0, 1)
        }
    }
    var actionName: String {
        switch self {
        case .left: "Move scan left"
        case .right: "Move scan right"
        case .up: "Move scan up"
        case .down: "Move scan down"
        }
    }
}

/// The adjustable action (increment = right, decrement = left) and the four "Move scan …" actions, for any element that stands
/// for the scan position.
struct ScanMoveAccessibilityActions: ViewModifier {
    @Environment(AppState.self) private var appState

    private func move(_ m: ScanMove) {
        appState.scrubTo(x: appState.selectedScan.x + m.delta.dx, y: appState.selectedScan.y + m.delta.dy)
    }

    func body(content: Content) -> some View {
        content
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: move(.right)
                case .decrement: move(.left)
                @unknown default: break
                }
            }
            .accessibilityAction(named: ScanMove.left.actionName) { move(.left) }
            .accessibilityAction(named: ScanMove.right.actionName) { move(.right) }
            .accessibilityAction(named: ScanMove.up.actionName) { move(.up) }
            .accessibilityAction(named: ScanMove.down.actionName) { move(.down) }
    }
}

/// The VoiceOver cursor for "Label centres on click" (audit 3.1). The click catcher that labels a
/// disk centre is a pointer-only route; this is its keyboard and VoiceOver twin: a pattern pixel the
/// named actions move, and "Label centre here" passes to the SAME `AppState.toggleDiskCentre` a click
/// calls. Pure, so the step and the clamp are unit-tested. The cursor is drawn nowhere.
///
/// `toggleDiskCentre` is a toggle (add, or remove the centre within 3 px), so "Label centre here" also
/// removes a label that is already there, exactly as a click does; there is no separate removal action.
enum DiskLabelCursor {
    struct Pixel: Equatable {
        var x: Int
        var y: Int
    }

    /// One cursor step: 1/50 of the pattern side, at least one pixel.
    nonisolated static func step(extent: Int) -> Int { max(1, extent / 50) }

    /// Clamp to the pattern's pixels, 0 ... extent - 1 (a click's own bounds check).
    nonisolated static func clamped(_ p: Pixel, patternWidth: Int, patternHeight: Int) -> Pixel {
        Pixel(x: min(max(0, p.x), max(0, patternWidth - 1)),
              y: min(max(0, p.y), max(0, patternHeight - 1)))
    }

    /// The cursor where it is, or the pattern centre before it has been moved.
    nonisolated static func resolved(_ stored: Pixel?, patternWidth: Int, patternHeight: Int) -> Pixel {
        clamped(stored ?? Pixel(x: max(0, patternWidth - 1) / 2, y: max(0, patternHeight - 1) / 2),
                patternWidth: patternWidth, patternHeight: patternHeight)
    }

    /// One named step from `p`, clamped to the pattern. Up is y - 1, as the pane draws it.
    nonisolated static func moved(_ p: Pixel, by move: ScanMove,
                                  patternWidth: Int, patternHeight: Int) -> Pixel {
        let sx = step(extent: patternWidth), sy = step(extent: patternHeight)
        return clamped(Pixel(x: p.x + move.delta.dx * sx, y: p.y + move.delta.dy * sy),
                       patternWidth: patternWidth, patternHeight: patternHeight)
    }

    /// The cursor's spoken position, shown as the diffraction pane's accessibility value.
    nonisolated static func spokenValue(_ p: Pixel) -> String {
        "Label cursor x \(p.x), y \(p.y) px"
    }
}

/// The four "Move label cursor …" actions and "Label centre here", present only while labelling is on in
/// Disks mode: the same condition that draws the click catcher. "Label centre here" calls the same
/// `toggleDiskCentre(atPatternRow:col:)` the tap calls, with the cursor's pixel.
struct LabelCursorAccessibilityActions: ViewModifier {
    @Environment(AppState.self) private var appState
    @Binding var cursor: DiskLabelCursor.Pixel?
    let active: Bool
    let patternWidth: Int
    let patternHeight: Int

    private var current: DiskLabelCursor.Pixel {
        DiskLabelCursor.resolved(cursor, patternWidth: patternWidth, patternHeight: patternHeight)
    }

    private func move(_ m: ScanMove) {
        cursor = DiskLabelCursor.moved(current, by: m, patternWidth: patternWidth, patternHeight: patternHeight)
    }

    private func label() {
        let p = current
        _ = appState.toggleDiskCentre(atPatternRow: Float(p.y), col: Float(p.x))
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if active {
            content
                .accessibilityAction(named: "Move label cursor left") { move(.left) }
                .accessibilityAction(named: "Move label cursor right") { move(.right) }
                .accessibilityAction(named: "Move label cursor up") { move(.up) }
                .accessibilityAction(named: "Move label cursor down") { move(.down) }
                .accessibilityAction(named: "Label centre here") { label() }
        } else {
            content
        }
    }
}
