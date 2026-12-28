//
//  ScanNavigatorInset.swift
//  The small scan image inside the diffraction pane, for choosing a position while a result fills the other pane.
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
/// A scientific thumbnail of the scan, not a control: it stays small and out of
/// the pattern's way, at the scan's aspect ratio inside one fixed box (its longer
/// side is `ScanNavigatorPlacement.maxSide`; a 17 x 77 scan once drew 534 pt tall).
struct ScanNavigatorInset: View {
    @Environment(AppState.self) private var appState
    let image: FloatImage

    var body: some View {
        let size = ScanNavigatorPlacement.size(rx: image.width, ry: image.height)
        let width = size.width, height = size.height
        ZStack {
            MetalImageView(
                pixels: appState.normalizedScanNavigationPixels(of: image),
                width: image.width, height: image.height,
                contentVersion: appState.scanNavigationVersion,
                colormap: .gray   // a small picture to point in: its colours would compete with the pattern beside it
            )
            .frame(width: width, height: height)
            let x = (CGFloat(appState.selectedScan.x) + 0.5) / CGFloat(image.width) * width
            let y = (CGFloat(appState.selectedScan.y) + 0.5) / CGFloat(image.height) * height
            // The scan position is what the reader points at: the cross with a free middle, as on the result maps.
            Canvas { context, _ in context.drawPoint(at: CGPoint(x: x, y: y), reach: 7) }
                .pictureMarks()
        }
        .frame(width: width, height: height)
        .background(.black)
        .overlay(alignment: .topLeading) {
            Text("SCAN")
                // Fixed, not Dynamic Type: the navigator it labels is a fixed
                // scientific thumbnail, so a growing label would overrun it.
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .padding(3)
                .background {
                    RoundedRectangle(cornerRadius: PictureLook.labelRadius).fill(.black.opacity(PictureLook.plateOpacity))
                }
        }
        .border(.white.opacity(0.55))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            let at = ScanNavigatorPlacement.scanPosition(at: value.location, in: size,
                                                         rx: image.width, ry: image.height)
            appState.scrubTo(x: at.x, y: at.y)
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scan navigator")
        .accessibilityValue("Selected scan X \(appState.selectedScan.x), Y \(appState.selectedScan.y)")
        .accessibilityHint("Click or drag to update the diffraction pattern")
        // Clicking is the pointer's way; the same adjustable and Move-scan actions as the main pane's marker are the other.
        .modifier(ScanMoveAccessibilityActions())
        .accessibilityIdentifier("result.scanNavigator")
    }
}
