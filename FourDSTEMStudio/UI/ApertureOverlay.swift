//
//  ApertureOverlay.swift
//  The virtual detector drawn over the pattern, with the handles that move and resize it.
//

import ShellControls
import ShellInspector
import ShellLayout
import ShellMetal
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DiffractoCore
import DiffractoOrientation
import DSTEMCore
import DSTEMSession
#endif

// MARK: - Virtual detector overlay

/// Where the annulus's inner-radius handle is drawn. Pure, so the rule that
/// keeps the centre handle draggable at inner radius 0 is unit-tested rather
/// than left to the draw order of a ZStack.
enum ApertureHandleRules {
    /// The inner handle is drawn at `centre + inner`; at radius 0 it is the
    /// centre handle's twin and took its drag (drive 2A, 2026-09-30). It is
    /// PARKED at least `minimum` (`parkedMinimum`: 1.5 handle diameters, in
    /// detector pixels) from the centre instead of hidden, because dragging it is the only way to
    /// raise the inner radius again from 0. Draw position only: `radiusDrag`
    /// still sets the true radius from the pointer distance.
    static func innerHandleOffset(inner: Float, minimum: Float) -> Float {
        max(inner, minimum)
    }

    /// How far out the parked handle sits, in handle diameters. One diameter put
    /// the handle exactly touching the centre ⊕, so the two read as one
    /// control; 1.5 leaves a half-diameter (6 pt) gap (owner, 2026-10-04).
    static let parkingDiameters: CGFloat = 1.5

    /// The `minimum` handed to `innerHandleOffset`, in detector pixels: the
    /// parking distance in points over the pane's points-per-pixel.
    static func parkedMinimum(handleDiameter: CGFloat, radiusScale: CGFloat) -> Float {
        Float(parkingDiameters * handleDiameter / max(radiusScale, .leastNonzeroMagnitude))
    }
}

/// Where the active virtual detector is drawn, and how its outline looks: the ONE definition the on-screen
/// `ApertureOverlay` and the exported figures (`Support/FigureRendering.swift`) both take, so an exported detector sits
/// where the pane draws it. Pure: view points inside `box`, no drawing.
enum ApertureOutline {
    struct Metrics: Equatable {
        /// The detector centre in view points (pixel centres: `PeakOverlayGeometry`'s half-pixel convention).
        var center: CGPoint
        var scaleX: CGFloat, scaleY: CGFloat
        /// View points per detector pixel along a radius (the mean of the two axis scales, as the pane draws it).
        var radiusScale: CGFloat
        /// Outer radius (or a square's half-extent) and inner radius, in view points.
        var outer: CGFloat, inner: CGFloat
    }

    static func metrics(aperture: Aperture, patternWidth: Int, patternHeight: Int, box: CGSize) -> Metrics {
        let scaleX = box.width / CGFloat(max(patternWidth, 1))
        let scaleY = box.height / CGFloat(max(patternHeight, 1))
        let radiusScale = (scaleX + scaleY) / 2
        let center = PeakOverlayGeometry.center(
            x: aperture.centerX, y: aperture.centerY,
            patternWidth: patternWidth, patternHeight: patternHeight, box: box)
        return Metrics(center: center, scaleX: scaleX, scaleY: scaleY, radiusScale: radiusScale,
                       outer: CGFloat(aperture.outer) * radiusScale, inner: CGFloat(aperture.inner) * radiusScale)
    }

    /// The inner edge of an annulus is dashed, which tells it from the outer one. Every edge has the width and the dark edge of a mark on a
    /// picture (`PictureLook`).
    static let innerDash: [CGFloat] = [4, 3]
    /// Both edges, a square and a crosshair: the ink of what the reader measures with. The inner edge was cyan, which is the colour of a
    /// detected disk now; its dash and its place say which edge it is, without a second colour.
    static let color = MarkInk.measure.color
    /// A handle's diameter, in view points.
    static let handleDiameter: CGFloat = 12

    /// The outline's view-space sizes in the pane's zoomed layer. The overlay sits inside the pane's `scaleEffect`, so a width
    /// drawn there is multiplied by the zoom on screen; dividing by it keeps the outline, its dash and its handles the same size on
    /// screen at any zoom (drive 15, 2026-10-14: at ×4 the 1.5 pt line drew 6 pt). Exports draw at zoom 1.
    struct Strokes: Equatable {
        /// One point: the handles' own thin edge, and the measure of the centre's cross. The outline's widths are divided by
        /// `strokedOnPicture(zoom:)`.
        let line: CGFloat
        let handle: CGFloat
        /// The radius of the disc that takes the centre's drag: the reach of its cross, and so clear of the parked inner handle.
        let centre: CGFloat
        init(zoom: CGFloat) {
            let z = zoom.isFinite && zoom > 0 ? zoom : 1
            line = 1 / z
            handle = ApertureOutline.handleDiameter / z
            centre = PatternMarks.centreReach / z
        }
    }
}

/// Interactive detector overlay on the CBED view. Renders and lets you drag the
/// active virtual-detector geometry: an annulus (inner/outer radius), a square
/// (half-extent = outer), or a single point. The shape matches the selected
/// `VirtualShapeMode` so what you see is what the kernel integrates.
struct ApertureOverlay: View, Equatable {
    let aperture: Aperture
    let shape: VirtualShapeMode
    let patternWidth: Int
    let patternHeight: Int
    /// The pane's draw zoom: the outline divides its view-space widths by it (`ApertureOutline.Strokes`).
    var zoom: CGFloat = 1
    var onEdited: (Aperture) -> Void
    var onCommit: () -> Void

    private var strokes: ApertureOutline.Strokes { ApertureOutline.Strokes(zoom: zoom) }

    /// Value inputs only, so `.equatable()` skips the body while the aperture,
    /// shape and detector size are unchanged (every zoom tick re-evaluates the
    /// pane, and two closures made this view never compare equal). The closures
    /// are deliberately NOT compared: the one call site passes
    /// `{ appState.updateAperture($0) }` and `{ appState.commitApertureChange() }`,
    /// which capture only the environment's `AppState` reference — the same
    /// object for the life of the window — so a "new" closure is never a
    /// different one. A caller that captured changing state would have to leave
    /// `.equatable()` off.
    /// Main-actor isolated like the view: `Aperture`'s own `Equatable` is (Core's default isolation), and SwiftUI's
    /// `EquatableView` compares on the main actor.
    static func == (lhs: ApertureOverlay, rhs: ApertureOverlay) -> Bool {
        lhs.aperture == rhs.aperture && lhs.shape == rhs.shape
            && lhs.patternWidth == rhs.patternWidth && lhs.patternHeight == rhs.patternHeight
            && lhs.zoom == rhs.zoom
    }

    var body: some View {
        GeometryReader { geometry in
            // Detector coordinates name pixel CENTRES — `VirtualDetector`'s
            // mask computes `dx = Float(x) - centerX` over integer pixel
            // indices. A bare `centerX * scaleX` draws the aperture at the
            // pixel's top-left corner, visibly off-axis on a small detector.
            // `ApertureOutline.metrics` routes it through PeakOverlayGeometry
            // so the half-pixel convention has one definition shared with the
            // Bragg-peak overlay AND with the exported figures.
            let metrics = ApertureOutline.metrics(
                aperture: aperture, patternWidth: patternWidth,
                patternHeight: patternHeight, box: geometry.size)
            let scaleX = metrics.scaleX, scaleY = metrics.scaleY
            let radiusScale = metrics.radiusScale
            let center = metrics.center

            ZStack {
                switch shape {
                case .circle:    circle(center: center, scaleX: scaleX, scaleY: scaleY, radiusScale: radiusScale)
                case .annulus:   annulus(center: center, scaleX: scaleX, scaleY: scaleY, radiusScale: radiusScale)
                case .rectangle: rectangle(center: center, scaleX: scaleX, scaleY: scaleY, radiusScale: radiusScale)
                case .point:     point(center: center, scaleX: scaleX, scaleY: scaleY)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Virtual detector \(shape.rawValue.lowercased())")
        .accessibilityValue(String(
            format: "center X %.0f, Y %.0f, inner radius %.0f, outer radius %.0f pixels",
            aperture.centerX, aperture.centerY, aperture.inner, aperture.outer
        ))
        .accessibilityRepresentation {
            VStack {
                accessibleSlider("Aperture center X", value: aperture.centerX,
                                 range: 0...Float(max(0, patternWidth - 1))) { $0.centerX = $1 }
                accessibleSlider("Aperture center Y", value: aperture.centerY,
                                 range: 0...Float(max(0, patternHeight - 1))) { $0.centerY = $1 }
                if shape == .annulus {
                    accessibleSlider("Aperture inner radius", value: aperture.inner,
                                     range: 0...max(0, aperture.outer)) { $0.inner = $1 }
                }
                if shape != .point {
                    accessibleSlider("Aperture outer radius", value: aperture.outer,
                                     range: max(1, aperture.inner)...Float(max(patternWidth, patternHeight))) { $0.outer = $1 }
                }
            }
        }
    }

    // MARK: Shapes

    /// One edge of the detector over the dark edge every mark has: a bare yellow
    /// line vanishes over a bright disk (polish drive 2026-10-01).
    private func edge(_ shape: some Shape, halfWidth: CGFloat, center: CGPoint, dash: [CGFloat] = []) -> some View {
        shape.strokedOnPicture(ApertureOutline.color, dash: dash, zoom: zoom)
            .frame(width: halfWidth * 2, height: halfWidth * 2)
            .position(center)
    }

    @ViewBuilder
    private func circle(center: CGPoint, scaleX: CGFloat, scaleY: CGFloat, radiusScale: CGFloat) -> some View {
        let outer = CGFloat(aperture.outer) * radiusScale
        edge(Circle(), halfWidth: outer, center: center)
        centerHandle(center: center, scaleX: scaleX, scaleY: scaleY)
        handle(color: ApertureOutline.color)
            .position(x: center.x + outer, y: center.y)
            .gesture(circleRadiusDrag(center: center, scale: radiusScale))
    }

    @ViewBuilder
    private func annulus(center: CGPoint, scaleX: CGFloat, scaleY: CGFloat, radiusScale: CGFloat) -> some View {
        let inner = CGFloat(aperture.inner) * radiusScale
        let outer = CGFloat(aperture.outer) * radiusScale
        edge(Circle(), halfWidth: outer, center: center)
        edge(Circle(), halfWidth: inner, center: center, dash: ApertureOutline.innerDash)
            .opacity(aperture.inner > 0 ? 1 : 0.35)
        // Under the radius handles: over them the disc that takes its drag
        // covered the outer handle of a small detector.
        centerHandle(center: center, scaleX: scaleX, scaleY: scaleY)
        handle(color: ApertureOutline.color)
            .position(x: center.x + outer, y: center.y)
            .gesture(radiusDrag(center: center, scale: radiusScale, isInner: false))
        // The inner handle at radius 0 sat exactly on the centre handle and
        // took its drag (drive 2A, 2026-09-30). It is parked 1.5 handle
        // diameters out while the radius is smaller (still draggable, so the
        // radius can be raised again), clear of the centre's disc.
        let parked = CGFloat(ApertureHandleRules.innerHandleOffset(
            inner: aperture.inner,
            minimum: ApertureHandleRules.parkedMinimum(
                handleDiameter: strokes.handle, radiusScale: radiusScale))) * radiusScale
        handle(color: ApertureOutline.color)
            .position(x: center.x + parked, y: center.y)
            .gesture(radiusDrag(center: center, scale: radiusScale, isInner: true))
    }

    @ViewBuilder
    private func rectangle(center: CGPoint, scaleX: CGFloat, scaleY: CGFloat, radiusScale: CGFloat) -> some View {
        // The mask kernel uses `outer` as the half-extent of a square detector.
        let half = CGFloat(aperture.outer) * radiusScale
        edge(Rectangle(), halfWidth: half, center: center)
        centerHandle(center: center, scaleX: scaleX, scaleY: scaleY)
        handle(color: ApertureOutline.color)
            .position(x: center.x + half, y: center.y + half)
            .gesture(
                DragGesture(coordinateSpace: .local)
                    .onChanged { value in
                        let dx = abs(value.location.x - center.x)
                        let dy = abs(value.location.y - center.y)
                        var updated = aperture
                        updated.outer = max(1, Float(max(dx, dy) / radiusScale))
                        emit(updated)
                    }
                    .onEnded { _ in onCommit() }
            )
    }

    @ViewBuilder
    private func point(center: CGPoint, scaleX: CGFloat, scaleY: CGFloat) -> some View {
        // The cross of a reading marks the single detector pixel, which stays in sight in its free middle, and is its own handle.
        centerHandle(center: center, scaleX: scaleX, scaleY: scaleY)
    }

    // MARK: Handles

    /// The centre is the cross every centre on a pattern has, with a free middle: a filled handle covered the direct beam it is set on. It has
    /// the detector's own colour, so it is never taken for the fitted origin, which is white. The disc round it takes the drag.
    private func centerHandle(center: CGPoint, scaleX: CGFloat, scaleY: CGFloat) -> some View {
        PatternMarks.outline(at: [.zero], radius: nil)
            .applying(CGAffineTransform(translationX: center.x, y: center.y).scaledBy(x: strokes.line, y: strokes.line))
            .strokedOnPicture(ApertureOutline.color, zoom: zoom)
            .contentShape(Path(ellipseIn: CGRect(x: center.x - strokes.centre, y: center.y - strokes.centre,
                                                 width: 2 * strokes.centre, height: 2 * strokes.centre)))
            .gesture(
                DragGesture(coordinateSpace: .local)
                    .onChanged { value in
                        var updated = aperture
                        // Exact inverse of the draw map, so a drag puts the
                        // centre under the cursor rather than half a pixel up
                        // and to the left of it.
                        let p = PeakOverlayGeometry.pixel(
                            at: value.location,
                            patternWidth: patternWidth, patternHeight: patternHeight,
                            box: CGSize(width: CGFloat(patternWidth) * scaleX,
                                        height: CGFloat(patternHeight) * scaleY)
                        )
                        updated.centerX = min(max(0, p.x), Float(patternWidth))
                        updated.centerY = min(max(0, p.y), Float(patternHeight))
                        emit(updated)
                    }
                    .onEnded { _ in onCommit() }
            )
    }

    /// Snap the geometry to whole detector pixels before publishing — a
    /// virtual detector sums whole pixels, so fractional edges are meaningless.
    ///
    /// **Every handle drag goes through here.** One chokepoint keeps every
    /// route (drag or accessibility slider) reporting the same published
    /// values, instead of each control snapping independently and disagreeing.
    private func emit(_ a: Aperture) {
        // The decision (which fields to snap) is `Aperture.snappedEdit`, pure
        // and unit-tested: a radius-only drag must not re-round a fractional
        // fitted centre into a "centre change".
        onEdited(a.snappedEdit(from: aperture,
                               patternWidth: patternWidth, patternHeight: patternHeight))
    }

    private func handle(color: Color) -> some View {
        Circle()
            .fill(color)
            .frame(width: strokes.handle, height: strokes.handle)
            .overlay(Circle().stroke(Color.black.opacity(PictureLook.edgeOpacity), lineWidth: strokes.line))
            .shadow(radius: strokes.line)
    }

    private func accessibleSlider(
        _ label: String, value: Float, range: ClosedRange<Float>,
        update: @escaping (inout Aperture, Float) -> Void
    ) -> some View {
        Slider(value: Binding(
            get: { value },
            set: { newValue in
                var changed = aperture
                update(&changed, newValue.rounded())
                onEdited(changed)
                onCommit()
            }
        ), in: range, step: 1)
        .accessibilityLabel(label)
        .accessibilityValue("\(Int(value.rounded())) pixels")
    }

    private func radiusDrag(center: CGPoint, scale: CGFloat, isInner: Bool) -> some Gesture {
        DragGesture(coordinateSpace: .local)
            .onChanged { value in
                let dx = value.location.x - center.x
                let dy = value.location.y - center.y
                let radius = Float(hypot(dx, dy) / scale)
                var updated = aperture
                if isInner {
                    updated.inner = max(0, min(radius, updated.outer))
                } else {
                    updated.outer = max(updated.inner, radius)
                }
                emit(updated)
            }
            .onEnded { _ in onCommit() }
    }

    private func circleRadiusDrag(center: CGPoint, scale: CGFloat) -> some Gesture {
        DragGesture(coordinateSpace: .local)
            .onChanged { value in
                let dx = value.location.x - center.x
                let dy = value.location.y - center.y
                var updated = aperture
                updated.outer = max(1, Float(hypot(dx, dy) / scale))
                emit(updated)
            }
            .onEnded { _ in onCommit() }
    }
}
