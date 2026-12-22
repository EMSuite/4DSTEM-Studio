//
//  PaneOverlays.swift
//  Role: everything UI draws ON TOP of a scientific image — the pane footer
//        that carries the scale bar and the colour legend, the interactive
//        virtual-detector overlay, the Bragg-disk and fit-verification marks,
//        and the two inverse-pole-figure keys.
//
//  This is the ONE UI file where custom drawing is expected. Every number in
//  it is DRAWING GEOMETRY, not layout: the length of a quantized scale bar,
//  the 132 x 9 pt colour strip, the 116 x 62 pt IPF triangle, a 12 pt drag
//  handle, a 4 pt cross arm. None of it is chrome, and none of it sizes text
//  for a form — LayoutPolicy still owns every layout number in UI.
//
//  Geometry is science. The detector-coordinate map (pixel CENTRES, the
//  `dx = Float(x) - centerX` convention `VirtualDetector`'s mask uses) is
//  `PeakOverlayGeometry`, shared verbatim with the old panes; the drag
//  handles, their hit targets, the snap-and-clamp chokepoint and the fit
//  overlay's colour vocabulary (orange prediction / red calibration /
//  green measured) are ported without re-derivation.
//

import ShellControls
import ShellInspector
import ShellLayout
import SwiftUI
import simd
import ShellMetal
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
import DiffractoCore
import DiffractoOrientation
#endif

// MARK: - Pane footer and scale bar

// `PaneFooter`, `ScaleBar` and `Colorbar` are ShellControls' (suite task 8, MacEMUI). What stays here is the one function that needs
// the app's unit conversion.
extension ScaleBar {
    /// What the bar measures for a displayed product: the physical sampling
    /// along the SCREEN horizontal and its unit, or pixels when the product
    /// carries no unit. A sampling with no unit is not a physical sampling —
    /// printing it under "px" would mislabel it.
    static func footerSampling(
        row: Double?, column: Double?, units: String?, swapsAxes: Bool
    ) -> (perPixel: Double, label: String) {
        let along = swapsAxes ? (row ?? column) : (column ?? row)
        guard let units, !units.isEmpty, let along, along.isFinite, along > 0 else {
            return (1, "px")
        }
        return (along, CalibrationUnitConversion.displayLabel(units))
    }
}

// MARK: - Origin robust-trim wash

/// The real-space wash for scan positions the origin fit's robust trim
/// excluded (S23). Draws exactly the runs Core hands it - no rule of its own -
/// in the neutral gray the colorbar's masked swatch already uses, translucent
/// so the image underneath stays readable.
struct OriginTrimWash: View {
    let overlay: FitOverlays.OriginTrimOverlay

    /// Shared with `OriginTrimLegend`'s swatch: one colour, one meaning.
    static let washColor = Color(red: 0.32, green: 0.32, blue: 0.34)
    static let washOpacity = 0.6

    var body: some View {
        Canvas { context, size in
            let cell = CGSize(width: size.width / CGFloat(overlay.width),
                              height: size.height / CGFloat(overlay.height))
            var path = Path()
            for run in overlay.runs {
                path.addRect(CGRect(x: CGFloat(run.x) * cell.width,
                                    y: CGFloat(run.y) * cell.height,
                                    width: CGFloat(run.length) * cell.width,
                                    height: cell.height))
            }
            context.fill(path, with: .color(Self.washColor.opacity(Self.washOpacity)))
        }
        .accessibilityHidden(true)
    }
}

/// The one line that says what the wash is, on the same legibility plate as
/// the colorbar (an overlay, no layout row).
struct OriginTrimLegend: View {
    let caption: String

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            RoundedRectangle(cornerRadius: 1)
                .fill(OriginTrimWash.washColor)
                .frame(width: 10, height: 7)
                .overlay(RoundedRectangle(cornerRadius: 1)
                    .stroke(Color.white.opacity(0.45), lineWidth: 0.5))
                .padding(.top, 2)
            Text(caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 176, alignment: .leading)
        .font(.caption2)
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(Color.black.opacity(0.48), in: RoundedRectangle(cornerRadius: 4))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption)
        .accessibilityIdentifier("result.originTrimLegend")
    }
}

// MARK: - Colormap chip

/// Colormap choice lives ON the colorbar chip in each pane (owner decision D3). The button, its help and VoiceOver text and the popover's
/// shell are ShellControls' `ColormapChip`; what this wrapper adds is the popover's CONTENT: the swatch picker, the histogram, gamma,
/// the ACOM confidence gate and the diffraction display options, which read `AppState`.
struct PaneColormapChip<Chip: View>: View {
    @Environment(AppState.self) private var appState

    enum Pane { case diffraction, result }

    let pane: Pane
    private let chip: Chip

    init(pane: Pane, @ViewBuilder chip: () -> Chip) {
        self.pane = pane
        self.chip = chip()
    }

    var body: some View {
        ColormapChip(
            help: pane == .diffraction
                ? "Colormap and display options for the diffraction pattern"
                : "Colormap for the result image",
            accessibilityText: pane == .diffraction
                ? "Diffraction colormap and display options"
                : "Result colormap",
            identifier: pane == .diffraction ? "pane.colormap.diffraction" : "pane.colormap.result",
            popoverWidth: LayoutPolicy.popoverWidth,
            chip: { chip },
            popover: { popoverContent })
    }

    /// The chip's popover as a grouped Form: the swatch rows (D3), the
    /// histogram this pane's image carries (owned here, not in the
    /// inspector's "Display" section — owner decision), the IPF confidence
    /// gate, and the diffraction display options, as system rows.
    @ViewBuilder
    private var popoverContent: some View {
        @Bindable var appState = appState
        @Bindable var resultPresentation = appState.resultPresentation
        let selection = pane == .diffraction
            ? $appState.patternColormap : $resultPresentation.resultColormap
        Form {
            // One menu row, not a four-row list: the popover also holds the
            // histogram and gamma, and a full list would push them out of view.
            Section {
                Picker("Colormap", selection: selection) {
                    ForEach(ColormapKind.allCases) { kind in
                        Label {
                            Text(kind.displayName)
                        } icon: {
                            swatch(kind)
                        }
                        .tag(kind)
                    }
                }
                .pickerStyle(.menu)
                // In this Form the menu reached the AX tree with no name of its own (drive 7: value "Viridis" only).
                .accessibilityLabel("Colormap")
            }
            if pane == .diffraction, let pattern = appState.displayedPattern {
                Section("Histogram") {
                    HistogramView(
                        pixels: pattern.contrastPixels(useLog: appState.logScale),
                        version: appState.patternVersion,
                        rangeLo: $appState.patternDisplayRangeLo,
                        rangeHi: $appState.patternDisplayRangeHi
                    )
                    // The how-to lives on hover: the popover opens upward from
                    // the colour bar, and a line of prose here pushed its last
                    // rows out of view.
                    .help(appState.logScale
                         ? "Contrast is selected on the log10(1 + intensity) axis."
                         : "Drag the handles to set the CBED intensity window.")
                    AdjustmentSlider(
                        "Gamma", value: $appState.patternGamma.asDouble,
                        in: 0.2...3, defaultValue: 1.0
                    )
                }
            }
            if pane == .result, let image = appState.resultPresentation.resultImage {
                Section("Histogram") {
                    HistogramView(
                        pixels: image.pixels, version: appState.resultPresentation.resultVersion,
                        rangeLo: $resultPresentation.displayRangeLo,
                        rangeHi: $resultPresentation.displayRangeHi
                    )
                    .help("Drag the handles to clip which intensities map into the image.")
                    AdjustmentSlider(
                        "Gamma", value: $resultPresentation.resultGamma.asDouble,
                        in: 0.2...3, defaultValue: 1.0
                    )
                }
            }
            if pane == .result, appState.navigation.analysisMode == .acom,
               appState.acomSession.display == .ipfZ, appState.acomSession.orientationMap != nil {
                // The IPF map's confidence gate lives with the map's colours.
                // Nil = automatic (10th percentile).
                let effective = appState.acomSession.effectiveReliabilityThreshold ?? 0
                let kept = appState.acomSession.orientationMap?
                    .fractionOfMatchedPositions(withReliabilityAtLeast: effective)
                Section("Confidence gate") {
                    Slider(
                        value: Binding(
                            get: { Double(effective) },
                            set: { appState.acomSession.reliabilityThreshold = Float($0) }),
                        in: 0...1
                    ) {
                        Text("Threshold, \(Num.fixed(Double(effective), 2))")
                    }
                    .accessibilityLabel("Reliability threshold")
                    .accessibilityIdentifier("pane.acom.reliabilityThreshold")
                    if let kept {
                        Text("\(Num.fixed(Double(kept) * 100, 0)) % of matched positions kept")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if appState.acomSession.reliabilityThreshold != nil {
                        Button("Automatic") { appState.acomSession.reliabilityThreshold = nil }
                    }
                }
            }
            if pane == .diffraction {
                Section("Display") {
                    Toggle("Log display", isOn: $appState.logScale)
                    if appState.patternScaleMradAvailable {
                        Picker("Q-scale units", selection: $appState.patternScaleUnit) {
                            ForEach(PatternScaleUnit.allCases) { unit in
                                Text(unit.rawValue).tag(unit)
                            }
                        }
                    }
                }
            }
        }
    }

    /// `Colormaps.swatch` returns a SwiftUI `Image` built from the LUT.
    private func swatch(_ kind: ColormapKind) -> some View {
        Colormaps.swatch(kind)
            .clipShape(RoundedRectangle(cornerRadius: 2))
    }
}

/// `AdjustmentSlider` is written against `Double`; the app's own gamma
/// values are `Float` (`ResultPresentation.resultGamma`,
/// `AppState.patternGamma`). The round trip changes no science — gamma is a
/// display-only exponent, never written to a saved product — so a
/// `Binding<Float>` is bridged to `Binding<Double>` here rather than
/// widening either stored property.
private extension Binding where Value == Float {
    var asDouble: Binding<Double> {
        Binding<Double>(get: { Double(wrappedValue) }, set: { wrappedValue = Float($0) })
    }
}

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
    /// the cyan handle exactly touching the centre ⊕, so the two read as one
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

    /// The dark under-stroke beneath every outline (its width) and the line on top (width, opacity); the inner edge's dash.
    static let haloWidth: CGFloat = 3.5
    static let haloOpacity = 0.6
    static let lineWidth: CGFloat = 1.5
    static let lineOpacity = 0.9
    static let innerDash: [CGFloat] = [4, 3]
    /// The outer edge (and a square or crosshair) and the inner edge of an annulus: the SwiftUI colours the overlay strokes and the
    /// export resolves in the app's appearance (`FigureColors.scheme`), so a figure carries the variant the pane showed when it was made.
    static let outerColor = Color.yellow
    static let innerColor = Color.cyan
    /// A point detector's crosshair arm, in view points.
    static let crossArm: CGFloat = 8
    /// A handle's diameter, in view points.
    static let handleDiameter: CGFloat = 12

    /// The outline's view-space sizes in the pane's zoomed layer. The overlay sits inside the pane's `scaleEffect`, so a width
    /// drawn there is multiplied by the zoom on screen; dividing by it keeps the outline, its dash and its handles the same size on
    /// screen at any zoom (drive 15, 2026-10-14: at ×4 the 1.5 pt line drew 6 pt), as `EllipseFitAnnulusOverlay` already does.
    /// Exports draw at zoom 1 and use the constants above.
    struct Strokes: Equatable {
        let halo: CGFloat, line: CGFloat, dash: [CGFloat], handle: CGFloat, crossArm: CGFloat
        init(zoom: CGFloat) {
            let z = zoom.isFinite && zoom > 0 ? zoom : 1
            halo = ApertureOutline.haloWidth / z
            line = ApertureOutline.lineWidth / z
            dash = ApertureOutline.innerDash.map { $0 / z }
            handle = ApertureOutline.handleDiameter / z
            crossArm = ApertureOutline.crossArm / z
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

    /// A dark under-stroke beneath every detector outline: a bare yellow line
    /// vanishes over a bright disk (polish drive 2026-10-01); the halo keeps
    /// it readable on bright and dark alike. Same hue on top, so nothing about
    /// the outline's meaning changes.
    private static let haloColor = Color.black.opacity(ApertureOutline.haloOpacity)

    @ViewBuilder
    private func circle(center: CGPoint, scaleX: CGFloat, scaleY: CGFloat, radiusScale: CGFloat) -> some View {
        let outer = CGFloat(aperture.outer) * radiusScale
        Circle()
            .stroke(Self.haloColor, lineWidth: strokes.halo)
            .frame(width: outer * 2, height: outer * 2)
            .position(center)
        Circle()
            .stroke(ApertureOutline.outerColor.opacity(ApertureOutline.lineOpacity), lineWidth: strokes.line)
            .frame(width: outer * 2, height: outer * 2)
            .position(center)
        centerHandle(center: center, scaleX: scaleX, scaleY: scaleY)
        handle(color: .yellow)
            .position(x: center.x + outer, y: center.y)
            .gesture(circleRadiusDrag(center: center, scale: radiusScale))
    }

    @ViewBuilder
    private func annulus(center: CGPoint, scaleX: CGFloat, scaleY: CGFloat, radiusScale: CGFloat) -> some View {
        let inner = CGFloat(aperture.inner) * radiusScale
        let outer = CGFloat(aperture.outer) * radiusScale
        Circle()
            .stroke(Self.haloColor, lineWidth: strokes.halo)
            .frame(width: outer * 2, height: outer * 2)
            .position(center)
        Circle()
            .stroke(ApertureOutline.outerColor.opacity(ApertureOutline.lineOpacity), lineWidth: strokes.line)
            .frame(width: outer * 2, height: outer * 2)
            .position(center)
        Circle()
            .stroke(Self.haloColor, lineWidth: strokes.halo)
            .frame(width: inner * 2, height: inner * 2)
            .position(center)
            .opacity(aperture.inner > 0 ? 1 : 0.35)
        Circle()
            .stroke(ApertureOutline.innerColor.opacity(ApertureOutline.lineOpacity), style: StrokeStyle(lineWidth: strokes.line, dash: strokes.dash))
            .frame(width: inner * 2, height: inner * 2)
            .position(center)
            .opacity(aperture.inner > 0 ? 1 : 0.35)
        handle(color: .yellow)
            .position(x: center.x + outer, y: center.y)
            .gesture(radiusDrag(center: center, scale: radiusScale, isInner: false))
        // The inner handle at radius 0 sat exactly on the centre handle and
        // took its drag (drive 2A, 2026-09-30). It is parked 1.5 handle
        // diameters out while the radius is smaller (still draggable, so the
        // radius can be raised again) and the centre handle is drawn last, so
        // it stays on top where the two meet.
        let parked = CGFloat(ApertureHandleRules.innerHandleOffset(
            inner: aperture.inner,
            minimum: ApertureHandleRules.parkedMinimum(
                handleDiameter: strokes.handle, radiusScale: radiusScale))) * radiusScale
        handle(color: .cyan)
            .position(x: center.x + parked, y: center.y)
            .gesture(radiusDrag(center: center, scale: radiusScale, isInner: true))
        centerHandle(center: center, scaleX: scaleX, scaleY: scaleY)
    }

    @ViewBuilder
    private func rectangle(center: CGPoint, scaleX: CGFloat, scaleY: CGFloat, radiusScale: CGFloat) -> some View {
        // The mask kernel uses `outer` as the half-extent of a square detector.
        let half = CGFloat(aperture.outer) * radiusScale
        Rectangle()
            .stroke(Self.haloColor, lineWidth: strokes.halo)
            .frame(width: half * 2, height: half * 2)
            .position(center)
        Rectangle()
            .stroke(ApertureOutline.outerColor.opacity(ApertureOutline.lineOpacity), lineWidth: strokes.line)
            .frame(width: half * 2, height: half * 2)
            .position(center)
        centerHandle(center: center, scaleX: scaleX, scaleY: scaleY)
        handle(color: .yellow)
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
        // Crosshair marking the single detector pixel.
        let arm = strokes.crossArm
        let cross = Path { p in
            p.move(to: CGPoint(x: center.x - arm, y: center.y)); p.addLine(to: CGPoint(x: center.x + arm, y: center.y))
            p.move(to: CGPoint(x: center.x, y: center.y - arm)); p.addLine(to: CGPoint(x: center.x, y: center.y + arm))
        }
        cross.stroke(Self.haloColor, lineWidth: strokes.halo)
        cross.stroke(ApertureOutline.outerColor.opacity(ApertureOutline.lineOpacity), lineWidth: strokes.line)
        centerHandle(center: center, scaleX: scaleX, scaleY: scaleY)
    }

    // MARK: Handles

    private func centerHandle(center: CGPoint, scaleX: CGFloat, scaleY: CGFloat) -> some View {
        handle(color: .white)
            .position(center)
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
            .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: strokes.line / ApertureOutline.lineWidth))
            .shadow(radius: strokes.line / ApertureOutline.lineWidth)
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

// MARK: - Bragg-disk overlay

/// Circles at the detected disk positions, sized to the probe radius. Lifted
/// verbatim out of the old `DiffractionView.peakOverlay(box:qx:qy:)`, which
/// is where this drawing lived; the caller passes the peaks and the drawn box
/// so the overlay never reaches into `AppState` itself.
struct PeakOverlay: View {
    let peaks: [BraggPeak]
    /// nil when no probe kernel exists: peaks are then marked, not circled.
    let probeRadius: Float?
    let patternWidth: Int
    let patternHeight: Int
    let box: CGSize

    /// Half-size of the marker drawn without a kernel, in view points — a
    /// screen-space cross, so it cannot be read as a disk radius.
    static let markerHalfSize: CGFloat = 4
    /// The stroke of a disk's circle or cross: the pane and the drawn copy (`FigureRendering.drawPeaks`) take the same two.
    static let color = Color.green
    static let lineWidth: CGFloat = 1.2

    var body: some View {
        let r = PeakOverlayGeometry.radius(
            probeRadius: probeRadius,
            patternWidth: patternWidth,
            patternHeight: patternHeight,
            box: box
        )
        ZStack {
            ForEach(Array(peaks.enumerated()), id: \.offset) { _, p in
                let center = PeakOverlayGeometry.center(
                    x: p.x, y: p.y,
                    patternWidth: patternWidth, patternHeight: patternHeight, box: box
                )
                if let r {
                    Circle()
                        .stroke(Self.color, lineWidth: Self.lineWidth)
                        .frame(width: 2 * r, height: 2 * r)
                        .position(center)
                } else {
                    Path { path in
                        let h = Self.markerHalfSize
                        path.move(to: CGPoint(x: center.x - h, y: center.y))
                        path.addLine(to: CGPoint(x: center.x + h, y: center.y))
                        path.move(to: CGPoint(x: center.x, y: center.y - h))
                        path.addLine(to: CGPoint(x: center.x, y: center.y + h))
                    }
                    .stroke(Self.color, lineWidth: Self.lineWidth)
                }
            }
        }
        .accessibilityLabel(r == nil
            ? "\(peaks.count) detected peaks, marked at their centres; no probe kernel, so no disk radius is drawn"
            : "\(peaks.count) detected disks at the probe radius")
    }
}

/// Hand-clicked disk-centre labels — one cyan cross per centre, in a colour
/// distinct from `PeakOverlay`'s green rings so a labelled and a detected
/// centre are never mistaken for each other. Uses the same
/// `PeakOverlayGeometry` box map as `PeakOverlay`; centres are stored as
/// (row, col) = (y, x) in detector pixels.
struct CentreLabelOverlay: View {
    let centres: [DiskCentreLabelStore.Centre]
    let patternWidth: Int
    let patternHeight: Int
    let box: CGSize

    private static let halfSize: CGFloat = 5

    var body: some View {
        Path { path in
            for c in centres {
                let center = PeakOverlayGeometry.center(
                    x: c.col, y: c.row,
                    patternWidth: patternWidth, patternHeight: patternHeight, box: box
                )
                let h = Self.halfSize
                path.move(to: CGPoint(x: center.x - h, y: center.y))
                path.addLine(to: CGPoint(x: center.x + h, y: center.y))
                path.move(to: CGPoint(x: center.x, y: center.y - h))
                path.addLine(to: CGPoint(x: center.x, y: center.y + h))
            }
        }
        .stroke(Color.cyan, lineWidth: 1.5)
        .accessibilityLabel("\(centres.count) hand-clicked disk-centre labels at this scan position")
    }
}

// MARK: - Fit-verification overlay

/// Draws fit-verification overlays on the diffraction pane — measured peaks vs
/// the model the app fitted (strain lattice, matched ACOM template, calibrated
/// origin/ellipse). Rendering only; the geometry comes from `FitOverlays` (raw
/// detector px) and is mapped to view points with the same fitted-box math as
/// the disk-peak overlay, so marks stay pixel-accurate at any zoom.
///
/// Visual vocabulary (kept consistent across modes):
///   green circle  = measured Bragg peak (same as Disks mode)
///   orange cross  = model prediction (local lattice point / template spot)
///   orange arrow  = fitted local lattice vector
///   dashed white  = reference lattice vector
///   red           = calibration (origin marker, fitted ellipse)
struct PatternFitOverlay: View {
    let strain: FitOverlays.StrainOverlay?
    let template: FitOverlays.TemplateOverlay?
    let originPoint: (x: Float, y: Float)?
    let ellipse: [FitOverlays.Marker]
    let measuredPeaks: [BraggPeak]
    /// nil when no probe kernel exists; measured peaks are then marked, not circled.
    let probeRadius: Float?
    let patternWidth: Int
    let patternHeight: Int
    let box: CGSize
    /// The origin in force is a flagged centre of mass (`CalibrationReadinessReport.originIsFlagged`, #511): the key says so.
    var originFlagged = false

    private static let predictionColor = Color.orange
    private static let calibrationColor = Color.red
    private static let measuredColor = Color.green

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                drawEllipse(context)
                drawMeasuredPeaks(context)
                if let strain { drawStrain(strain, context) }
                if let template { drawTemplate(template, context) }
                if let originPoint {
                    drawOriginMarker(at: point(originPoint.x, originPoint.y),
                                     context)
                }
            }
            .frame(width: box.width, height: box.height)
        }
        .frame(width: box.width, height: box.height)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Fit overlay")
        .accessibilityValue(Self.legendText(
            strain: strain, template: template, originPoint: originPoint, ellipse: ellipse, originFlagged: originFlagged))
    }

    // MARK: - Coordinate mapping

    private func point(_ x: Float, _ y: Float) -> CGPoint {
        PeakOverlayGeometry.center(
            x: x, y: y,
            patternWidth: patternWidth, patternHeight: patternHeight, box: box
        )
    }

    // MARK: - Marks

    private func drawMeasuredPeaks(_ context: GraphicsContext) {
        guard !measuredPeaks.isEmpty else { return }
        let radius: CGFloat? = PeakOverlayGeometry.radius(
            probeRadius: probeRadius,
            patternWidth: patternWidth, patternHeight: patternHeight, box: box
        )
        for peak in measuredPeaks {
            let c = point(peak.x, peak.y)
            if let r = radius {
                let rect = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
                context.stroke(Path(ellipseIn: rect),
                               with: .color(Self.measuredColor), lineWidth: 1.2)
            } else {
                // No kernel, no radius: the same cross `PeakOverlay` draws.
                let h = PeakOverlay.markerHalfSize
                var path = Path()
                path.move(to: CGPoint(x: c.x - h, y: c.y))
                path.addLine(to: CGPoint(x: c.x + h, y: c.y))
                path.move(to: CGPoint(x: c.x, y: c.y - h))
                path.addLine(to: CGPoint(x: c.x, y: c.y + h))
                context.stroke(path, with: .color(Self.measuredColor), lineWidth: 1.2)
            }
        }
    }

    private func drawStrain(_ overlay: FitOverlays.StrainOverlay,
                            _ context: GraphicsContext) {
        drawVector(overlay.referenceG1, context,
                   color: .white.opacity(0.7), dash: [4, 3])
        drawVector(overlay.referenceG2, context,
                   color: .white.opacity(0.7), dash: [4, 3])
        if let g1 = overlay.localG1 {
            drawVector(g1, context, color: Self.predictionColor)
        }
        if let g2 = overlay.localG2 {
            drawVector(g2, context, color: Self.predictionColor)
        }
        for marker in overlay.predicted {
            drawCross(at: point(marker.x, marker.y), context,
                      color: Self.predictionColor, opacity: 1)
        }
        drawOriginMarker(at: point(overlay.originX, overlay.originY), context)
    }

    private func drawTemplate(_ overlay: FitOverlays.TemplateOverlay,
                              _ context: GraphicsContext) {
        for marker in overlay.predicted {
            drawCross(at: point(marker.x, marker.y), context,
                      color: Self.predictionColor,
                      opacity: 0.35 + 0.65 * Double(marker.weight))
        }
        drawOriginMarker(at: point(overlay.originX, overlay.originY), context)
    }

    private func drawEllipse(_ context: GraphicsContext) {
        guard ellipse.count > 2 else { return }
        var path = Path()
        path.move(to: point(ellipse[0].x, ellipse[0].y))
        for marker in ellipse.dropFirst() {
            path.addLine(to: point(marker.x, marker.y))
        }
        context.stroke(path, with: .color(Self.calibrationColor.opacity(0.85)),
                       style: StrokeStyle(lineWidth: 1.2, dash: [5, 3]))
    }

    private func drawCross(at c: CGPoint, _ context: GraphicsContext,
                           color: Color, opacity: Double) {
        let arm: CGFloat = 4
        var path = Path()
        path.move(to: CGPoint(x: c.x - arm, y: c.y - arm))
        path.addLine(to: CGPoint(x: c.x + arm, y: c.y + arm))
        path.move(to: CGPoint(x: c.x - arm, y: c.y + arm))
        path.addLine(to: CGPoint(x: c.x + arm, y: c.y - arm))
        context.stroke(path, with: .color(color.opacity(opacity)), lineWidth: 1.4)
    }

    private func drawOriginMarker(at c: CGPoint, _ context: GraphicsContext) {
        let arm: CGFloat = 6
        var path = Path()
        path.move(to: CGPoint(x: c.x - arm, y: c.y))
        path.addLine(to: CGPoint(x: c.x + arm, y: c.y))
        path.move(to: CGPoint(x: c.x, y: c.y - arm))
        path.addLine(to: CGPoint(x: c.x, y: c.y + arm))
        // Black halo first, so the marker reads on any colormap.
        context.stroke(path, with: .color(.black.opacity(0.7)), lineWidth: 3)
        context.stroke(path, with: .color(Self.calibrationColor), lineWidth: 1.2)
    }

    private func drawVector(_ vector: FitOverlays.Vector,
                            _ context: GraphicsContext,
                            color: Color, dash: [CGFloat] = []) {
        let from = point(vector.fromX, vector.fromY)
        let to = point(vector.toX, vector.toY)
        var path = Path()
        path.move(to: from)
        path.addLine(to: to)

        // Arrowhead: two short strokes back from the tip.
        let angle = atan2(to.y - from.y, to.x - from.x)
        let headLength: CGFloat = 7
        for side in [CGFloat(1), -1] {
            let a = angle + .pi + side * 0.45
            path.move(to: to)
            path.addLine(to: CGPoint(x: to.x + headLength * cos(a),
                                     y: to.y + headLength * sin(a)))
        }
        context.stroke(path, with: .color(color),
                       style: StrokeStyle(lineWidth: 1.3, dash: dash))
    }

    // MARK: - Legend

    /// The key to what the overlay draws; empty when it draws nothing. Static and
    /// pure so the chip (`PatternFitLegend`, placed by the pane OUTSIDE the zoom)
    /// and this overlay's accessibility value read the one string.
    static func legendText(
        strain: FitOverlays.StrainOverlay?,
        template: FitOverlays.TemplateOverlay?,
        originPoint: (x: Float, y: Float)?,
        ellipse: [FitOverlays.Marker],
        originFlagged: Bool = false,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        if let strain {
            if let residual = strain.localResidualPixels {
                return "● measured  ✕ local fit  ⇢ reference · residual \(Num.sig(Double(residual), 3, locale: locale)) px"
            }
            return "● measured · no local fit at this position"
        }
        if let template {
            return "● measured  ✕ template · reliability \(Num.fixed(Double(template.reliability), 2, locale: locale))"
        }
        var parts: [String] = []
        // A flagged centre of mass is not a fitted origin to trust: the key says so, as the Origin & probe row does (#511).
        if originPoint != nil { parts.append(originFlagged ? "✚ origin flagged (centre of mass scattered)" : "✚ fitted origin") }
        if !ellipse.isEmpty { parts.append("◌ fitted ellipse") }
        return parts.joined(separator: " · ")
    }
}

/// The fit overlay's key chip. Screen-space chrome, like the scale bar and the
/// colorbar: the pane places it at its top-leading corner OUTSIDE the zoomed,
/// clipped layer (P7b), so it stays put and keeps its size at any zoom. The
/// overlay's own accessibility value carries the same text, so it is hidden here.
struct PatternFitLegend: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            // Legibility plate over the pattern, as on the scale bar: this
            // key is read against arbitrary diffraction intensity.
            .background(Color.black.opacity(0.48), in: Capsule())
            .accessibilityHidden(true)
    }
}

// MARK: - IPF legends

/// Shared barycentric triangle key behind `CubicIPFLegend` and
/// `HexagonalIPFLegend`: same drawing, differing only in the corner
/// directions, the color function and the corner labels.
///
/// The three corner directions are kept as separate stored properties rather
/// than inlined into the blend expression below: the single-expression form
/// (three vectors normalized and combined inline) exceeded Xcode 26.6's
/// type-checker budget (CI run #1) even though Xcode 27 accepts it.
private struct IPFTriangleLegend: View {
    let leftDirection: SIMD3<Double>
    let rightDirection: SIMD3<Double>
    let topDirection: SIMD3<Double>
    let leftLabel: String
    let topLabel: String
    let rightLabel: String
    let colorFunction: (SIMD3<Double>) -> SIMD3<Float>
    let labelRowWidth: CGFloat
    let accessibilityLabelText: String

    var body: some View {
        VStack(spacing: 1) {
            Canvas { context, size in
                let left = SIMD2<Double>(4, Double(size.height - 3))
                let right = SIMD2<Double>(Double(size.width - 4), Double(size.height - 3))
                let top = SIMD2<Double>(Double(size.width / 2), 3)
                let steps = 36
                let radius = max(1.4, Double(size.width) / Double(steps) * 0.65)
                for topIndex in 0...steps {
                    for rightIndex in 0...(steps - topIndex) {
                        let wt = Double(topIndex) / Double(steps)
                        let wr = Double(rightIndex) / Double(steps)
                        let wl = 1 - wt - wr
                        let point = left * wl + right * wr + top * wt
                        let blended = leftDirection * wl + rightDirection * wr + topDirection * wt
                        let direction = simd_normalize(blended)
                        let rgb = colorFunction(direction)
                        let rect = CGRect(x: point.x - radius, y: point.y - radius,
                                          width: radius * 2, height: radius * 2)
                        context.fill(Path(ellipseIn: rect), with: .color(Color(
                            red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z)
                        )))
                    }
                }
            }
            .frame(width: Self.triangleSize.width, height: Self.triangleSize.height)
            HStack {
                Text(leftLabel)
                Spacer()
                Text(topLabel)
                Spacer()
                Text(rightLabel)
            }
            .font(.caption2.monospacedDigit())
            // Drawing geometry, not a text layout: the corner labels are part
            // of the key and must sit under the triangle's corners.
            .frame(width: labelRowWidth)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabelText)
    }

    private static let triangleSize = CGSize(width: 116, height: 62)
}

/// Compact sampled m-3m inverse-pole-figure key. The map and legend share the
/// same color function, keeping the on-screen key aligned with exported pixels.
struct CubicIPFLegend: View {
    var body: some View {
        IPFTriangleLegend(
            leftDirection: SIMD3<Double>(0, 0, 1),
            rightDirection: simd_normalize(SIMD3<Double>(1, 0, 1)),
            topDirection: simd_normalize(SIMD3<Double>(1, 1, 1)),
            leftLabel: "001",
            topLabel: "111",
            rightLabel: "101",
            colorFunction: ACOMCrystalSymmetry.cubic.ipfColor(direction:),
            labelRowWidth: 132,
            accessibilityLabelText: "Cubic inverse pole figure color key: 001 red, 101 green, 111 blue"
        )
    }
}

/// Native 6/mmm key sharing the production hexagonal color function. Corner
/// directions, labels and colours come from `ACOMCrystalSymmetry.hexagonalKeyCorners`.
struct HexagonalIPFLegend: View {
    var body: some View {
        let corners = ACOMCrystalSymmetry.hexagonalKeyCorners
        IPFTriangleLegend(
            leftDirection: corners[0].direction,
            rightDirection: corners[1].direction,
            topDirection: corners[2].direction,
            leftLabel: corners[0].label,
            topLabel: corners[2].label,
            rightLabel: corners[1].label,
            colorFunction: ACOMCrystalSymmetry.hexagonal.ipfColor(direction:),
            // Wider than the cubic key because the hexagonal indices are four
            // characters.
            labelRowWidth: 142,
            accessibilityLabelText: "Hexagonal inverse pole figure color key: "
                + "\(corners[0].label) red, \(corners[1].label) green, \(corners[2].label) blue"
        )
    }
}

/// Which IPF key a map shows: a pure function of the symmetry so the choice is tested.
/// `.identity` (unreduced) keeps the cubic key it always had.
enum IPFLegendKind: Equatable {
    case cubic, hexagonal, monoclinic
    /// A Laue class without a drawn key of its own: its fundamental zone, coloured by the kit's key (#293).
    case other(LaueClass)

    static func kind(for symmetry: ACOMCrystalSymmetry?) -> IPFLegendKind {
        switch symmetry {
        case .hexagonal: return .hexagonal
        case .monoclinic: return .monoclinic
        case .cubic, .identity, .none: return .cubic
        }
    }

    /// The key of a phase's own symmetry: the three drawn keys for m-3m, 6/mmm and 2/m (the same native colours), the
    /// fundamental zone for the other eight; nil (not known) keeps the cubic key, as for ACOM.
    static func kind(forLaueClass laueClass: LaueClass?) -> IPFLegendKind {
        switch laueClass {
        case .mThreeBarM?, nil: return .cubic
        case .sixOverMmm?: return .hexagonal
        case .twoOverM?: return .monoclinic
        case let laue?: return .other(laue)
        }
    }
}

/// The IPF key of a Laue class with no drawn key: the kit's sample of its fundamental zone in stereographic projection along
/// the zone's own mean direction, each dot coloured by the kit's key for that class, so the key and the map cannot disagree.
/// No corner labels: the zone's corners differ per class; the class's symbol names it.
struct FundamentalZoneIPFLegend: View {
    let laueClass: LaueClass
    /// Sampled and coloured once per key, not on every draw.
    private let dots: [(x: Double, y: Double, rgb: SIMD3<Float>)]

    init(laueClass: LaueClass) {
        self.laueClass = laueClass
        dots = Self.dots(laueClass)
    }

    private static func dots(_ laue: LaueClass) -> [(x: Double, y: Double, rgb: SIMD3<Float>)] {
        let symmetry = CrystalOrientationSymmetry(laueClass: laue)
        guard let poles = try? symmetry.sampleFundamentalZone(count: 1500), !poles.isEmpty else { return [] }
        let mean = simd_normalize(poles.reduce(SIMD3<Double>(repeating: 0), +))
        let helper = abs(mean.z) < 0.9 ? SIMD3<Double>(0, 0, 1) : SIMD3<Double>(1, 0, 0)
        let u = simd_normalize(simd_cross(helper, mean)), v = simd_cross(mean, u)
        return poles.compactMap { p in
            let d = simd_normalize(p), w = simd_dot(d, mean)
            guard w > -0.999, let c = try? symmetry.ipfColor(direction: d, key: .native) else { return nil }
            return (simd_dot(d, u) / (1 + w), simd_dot(d, v) / (1 + w), c)
        }
    }

    var body: some View {
        VStack(spacing: 1) {
            Canvas { context, size in
                guard let minX = dots.map(\.x).min(), let maxX = dots.map(\.x).max(),
                      let minY = dots.map(\.y).min(), let maxY = dots.map(\.y).max() else { return }
                let scale = min((size.width - 6) / max(1e-6, maxX - minX), (size.height - 6) / max(1e-6, maxY - minY))
                let ox = (size.width - (maxX - minX) * scale) / 2, oy = (size.height - (maxY - minY) * scale) / 2
                for dot in dots {
                    let x = ox + (dot.x - minX) * scale, y = oy + (maxY - dot.y) * scale
                    context.fill(Path(ellipseIn: CGRect(x: x - 1.8, y: y - 1.8, width: 3.6, height: 3.6)),
                                 with: .color(Color(red: Double(dot.rgb.x), green: Double(dot.rgb.y), blue: Double(dot.rgb.z))))
                }
            }
            .frame(width: 96, height: 72)
            Text(laueClass.symbol)
                .font(.caption2.monospacedDigit())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Inverse pole figure color key of Laue class \(laueClass.symbol): its fundamental zone, "
                            + "each direction in its colour")
    }
}

/// Native 2/m key: the half-disk of the fundamental zone, b at the centre of the flat edge,
/// polar angle from b as radius (0 to 90 degrees), azimuth about b from a (right) round the
/// top (z) to -a (left, the same direction as a, hence the same colour). Every dot is coloured
/// by `ACOMCrystalSymmetry.monoclinic.ipfColor`, so key and map cannot disagree.
struct MonoclinicIPFLegend: View {
    var body: some View {
        VStack(spacing: 1) {
            Canvas { context, size in
                let centre = CGPoint(x: size.width / 2, y: size.height - 3)
                let outer = Double(min(size.width / 2 - 4, size.height - 6))
                let rings = 20, spokes = 72
                for ring in 0...rings {
                    let tilt = Double(ring) / Double(rings) * .pi / 2
                    let count = ring == 0 ? 1 : spokes
                    for spoke in 0..<count {
                        // Azimuth 0 at the right, rising anticlockwise over the top.
                        let azimuth = ring == 0 ? 0 : Double(spoke) / Double(spokes) * .pi
                        let direction = SIMD3<Double>(sin(tilt) * cos(azimuth), cos(tilt),
                                                      sin(tilt) * sin(azimuth))
                        let rgb = ACOMCrystalSymmetry.monoclinic.ipfColor(direction: direction)
                        let radius = Double(ring) / Double(rings) * outer
                        let x = Double(centre.x) + radius * cos(azimuth)
                        let y = Double(centre.y) - radius * sin(azimuth)
                        let dot = max(1.6, outer / Double(rings) * 0.9)
                        context.fill(Path(ellipseIn: CGRect(x: x - dot, y: y - dot,
                                                            width: dot * 2, height: dot * 2)),
                                     with: .color(Color(red: Double(rgb.x), green: Double(rgb.y),
                                                        blue: Double(rgb.z))))
                    }
                }
            }
            .frame(width: 116, height: 62)
            HStack {
                Text("a")
                Spacer()
                Text("b")
                Spacer()
                Text("a")
            }
            .font(.caption2.monospacedDigit())
            .frame(width: 132)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Monoclinic inverse pole figure color key: half disk, b white at the centre, "
                            + "saturation grows with the angle from b, hue turns with the azimuth, "
                            + "a green at both ends")
    }
}

// MARK: - Categorical legend

/// What a categorical map's colours mean, as swatch rows: the phase map (one
/// row per phase plus the hatched "Not indexed") and the diffraction-group map
/// (one swatch per group). A continuous colorbar says nothing for either —
/// the numbers are labels, not quantities (polish drive 2026-10-01).
///
/// Pure rows, so the data path is unit-tested; the view only draws them.
struct CategoricalLegendRow {
    let label: String
    let color: PhaseMapPresentation.RGB
    /// The second tone of a hatched swatch; nil = solid.
    let stripe: PhaseMapPresentation.RGB?
}

enum CategoricalLegendRows {
    /// The map's own legend minus the sub-rows: "of which challenged" is a
    /// subset of the matrix row and a reason one of the not-indexed row, counts
    /// for the inspector, not colours a reader needs to decode the map.
    static func phaseMap(_ map: PhaseMap, detail: PhaseMapPresentation.RunDetail? = nil) -> [CategoricalLegendRow] {
        PhaseMapPresentation.legend(map, detail: detail)
            .filter { !$0.label.hasPrefix("of which") }
            .map { CategoricalLegendRow(label: $0.label, color: $0.color, stripe: $0.stripe) }
    }

    /// Group `g` (0-based) as the group map paints it: the displayed
    /// colormap at the value's place in the displayed range, through the
    /// same gamma the colorbar uses. Labels are 1-based, as the inspector's
    /// group sizes read.
    static func groups(count: Int, colormap: ColormapKind, low: Double, high: Double,
                       gamma: Float) -> [CategoricalLegendRow] {
        guard count > 0 else { return [] }
        let lut = Colormaps.lutRGBA(colormap, count: 256)
        return (0..<count).map { group in
            let t = high > low ? min(1, max(0, (Double(group) - low) / (high - low))) : 0
            let mapped = pow(Float(t), 1 / max(gamma, 0.05))
            let offset = min(255, Int((mapped * 255).rounded())) * 4
            return CategoricalLegendRow(
                label: "\(group + 1)", color: (lut[offset], lut[offset + 1], lut[offset + 2]), stripe: nil)
        }
    }
}

/// The swatch legend itself, on the same dark plate the IPF key and the scale
/// bar use (it sits on scientific image data).
struct CategoricalLegend: View {
    let title: String?
    let rows: [CategoricalLegendRow]
    /// Group keys are short numbers and flow into a grid; phase names are
    /// words and stack, one per line.
    var compactColumns: Int?

    /// A phase name truncates rather than widening the legend over the map.
    private static let nameWidth: CGFloat = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let title {
                Text(title).foregroundStyle(.white.opacity(0.75))
            }
            if let columns = compactColumns {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .leading),
                                         count: max(1, min(columns, rows.count))),
                          alignment: .leading, spacing: 3) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 3) {
                            LegendSwatch(color: row.color, stripe: row.stripe)
                            Text(row.label).monospacedDigit()
                        }
                    }
                }
            } else {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 5) {
                        LegendSwatch(color: row.color, stripe: row.stripe)
                        Text(row.label)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: Self.nameWidth, alignment: .leading)
                            .help(row.label)
                    }
                }
            }
        }
        .font(.caption2)
        .foregroundStyle(.white)
        .padding(7)
        .background(Color.black.opacity(0.48), in: RoundedRectangle(cornerRadius: 4))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((title.map { $0 + ": " } ?? "")
                            + rows.map(\.label).joined(separator: ", "))
    }
}
