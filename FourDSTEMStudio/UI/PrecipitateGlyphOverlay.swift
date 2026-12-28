//
//  PrecipitateGlyphOverlay.swift
//  Role: draws a `PrecipitateGlyphSet` over a scan-grid pane in one Canvas of the pane's size, through the transform the shader
//        draws the image with (`MetalDisplayTransform`): counted objects in their phase colour, edge and small ones
//        dimmed, the table-selected ones in a bright outline, labels when asked. It reads only values (the set, the switches, the selection), so a pane redraws on zoom or a switch and
//        not on anything else.
//

import SwiftUI
import ShellControls
import ShellMetal
import DSTEMCore
import DSTEMSession

struct PrecipitateGlyphOverlay: View {
    let set: PrecipitateGlyphSet
    let settings: PrecipitateOverlaySettings
    let selected: Set<Int>
    /// The object under the pointer (readout drawn beside it); nil: none.
    var hover: Int? = nil
    let colour: @Sendable (Int32) -> Color
    /// Where the image sits in the pane. The Canvas stands outside the pane's scaled layer: a Canvas is a bitmap of its own size, and
    /// scaling it up blurred the outlines and labels (#340).
    let transform: MetalDisplayTransform

    /// The glyph's stroke colour for the chosen scheme: the phase's, or the direction's / variant's hue (grey when the object has none).
    private func glyphColour(_ g: PrecipitateGlyph) -> Color {
        guard let c = VariantPalette.rgb(scheme: settings.colourBy, direction: g.direction, variant: g.variant, directions: set.variantDirections)
        else { return colour(g.phaseLabel) }
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    var body: some View {
        let imageToPane = transform.imageToPane
        let zoom = max(transform.zoom, 0.001)
        Canvas { context, _ in
            typealias Label = (words: Text, corner: CGPoint, anchor: UnitPoint)
            var labels: [Label] = [], reading: [Label] = []
            for g in set.shown(settings) {
                let p = PrecipitateGlyphGeometry.place(g, gridWidth: set.width, gridHeight: set.height, paneSize: transform.imageBox)
                // Never smaller than a visible dot: a one-pixel object is a speck at fit zoom.
                let a = max(p.semiMajor, 2 / zoom), b = max(p.semiMinor, 2 / zoom)
                var path = Path(ellipseIn: CGRect(x: -a, y: -b, width: 2 * a, height: 2 * b))
                path = path.applying(CGAffineTransform(rotationAngle: CGFloat(p.angleDegrees * .pi / 180))
                    .concatenating(CGAffineTransform(translationX: p.centre.x, y: p.centre.y))
                    .concatenating(imageToPane))
                let bounds = path.boundingRect
                let base = glyphColour(g).opacity(g.counted ? 1 : 0.35)
                let isSelected = selected.contains(g.id)
                if isSelected {
                    context.strokeOnPicture(path, with: .white, width: PictureLook.selectedMarkWidth)
                } else {
                    context.strokeOnPicture(path, with: base, width: 1.25)
                }
                if g.id == hover {
                    let text = Text(g.readout).font(PictureLook.labelFont.weight(.semibold)).foregroundStyle(.white)
                    reading = [(text, CGPoint(x: bounds.maxX, y: bounds.maxY), .topLeading)]
                } else if settings.labels {
                    let text = Text("#\(g.id)").font(.system(size: 10)).foregroundStyle(.white)
                    labels.append((text, CGPoint(x: bounds.maxX, y: bounds.minY), .bottomLeading))
                }
            }
            // One layer for all of them (each runs its shadows over the whole pane), over every outline, the one under the pointer on top.
            if !(labels + reading).isEmpty {
                context.labelsOnPicture { layer in
                    for label in labels + reading { layer.draw(layer.resolve(label.words), at: label.corner, anchor: label.anchor) }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension MetalDisplayTransform {
    /// Image-box points (origin top-left) to pane points: the inverse of `uv(atPanePoint:)`, for overlays drawn at screen size.
    nonisolated var imageToPane: CGAffineTransform {
        CGAffineTransform(translationX: -imageBox.width / 2, y: -imageBox.height / 2)
            .concatenating(CGAffineTransform(rotationAngle: CGFloat(rotationDegrees * .pi / 180)))
            .concatenating(CGAffineTransform(scaleX: mirrored ? -zoom : zoom, y: zoom))
            .concatenating(CGAffineTransform(translationX: offset.width + paneSize.width / 2, y: offset.height + paneSize.height / 2))
    }
}

extension PrecipitateGlyphOverlay {
    /// The class's colour on the phase map, as the object table's swatch has it.
    static func phaseColour(report: PrecipitateObjectReport?, label: Int32) -> Color {
        let c = report?.color(of: label) ?? PhaseMapPresentation.color(phaseIndex: Int(label), matrixPhaseIndex: -1)
        return Color(red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255)
    }
}
