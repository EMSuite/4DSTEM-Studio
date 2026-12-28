//
//  PaneOverlays.swift
//  Drawn on or beside a scientific image: the scale bar, the colour strip in the footer, the origin's outliers, detected disks and
//  labelled disk centres. The virtual detector is in `ApertureOverlay.swift`, the fit marks in `PatternFitOverlay.swift`, the
//  legends of orientation and phase maps in `MapLegends.swift`.
//
//  In these four files custom drawing is expected. Every number in them is drawing geometry, not layout: the length of a scale
//  bar, the size of the colour strip or of a legend's triangle, a drag handle, a cross arm. Layout numbers are in `LayoutPolicy`.
//
//  Geometry is science: detector coordinates are pixel centres (`dx = Float(x) - centerX`, as in `VirtualDetector`'s mask), mapped
//  by `PeakOverlayGeometry`.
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
        .picturePlate()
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
            ? $appState.patternColormap
            : Binding(get: { resultPresentation.resultColormap }, set: { resultPresentation.chooseColormap($0) })
        Form {
            // One menu row, not a four-row list: the popover also holds the
            // histogram and gamma, and a full list would push them out of view.
            Section {
                Picker("Colormap", selection: selection) {
                    // Twilight closes on itself: it is offered only where the values do.
                    ForEach(pane == .diffraction ? ColormapKind.nonCyclic : resultPresentation.fittingColormaps) { kind in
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
            // A map that closes on itself spans its whole turn: there is no window to set.
            if pane == .result, let image = appState.resultPresentation.resultImage, !resultPresentation.resultColormap.isCyclic {
                Section("Histogram") {
                    contrastRow(resultPresentation)
                    HistogramView(
                        pixels: image.pixels, version: appState.resultPresentation.resultVersion,
                        rangeLo: Binding(get: { resultPresentation.handle(\.low) }, set: { resultPresentation.moveHandle(\.low, to: $0) }),
                        rangeHi: Binding(get: { resultPresentation.handle(\.high) }, set: { resultPresentation.moveHandle(\.high, to: $0) })
                    )
                    .help("Drag the handles to choose which values take the colors. Display only.")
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

    /// The window's three states, in the words Electron Microscopy Studio has for its images.
    private func contrastRow(_ presentation: ResultPresentation) -> some View {
        let part = presentation.opensWithAPart, contrast = presentation.contrast
        let signed = presentation.look.family != .intensity
        return Picker("Contrast", selection: Binding(get: { contrast }, set: { presentation.setContrast($0) })) {
            Text(part ? "Auto" : "Full Range").tag(ResultContrast.automatic)
            if part { Text("Full Range").tag(ResultContrast.fullRange) }
            if contrast == .byHand { Text("Set by Hand").tag(ResultContrast.byHand) }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("pane.result.contrast")
        .help((!part ? "" : signed
                ? "Auto spans 99.8 % of the points, the same distance on both sides of zero, so a few bad fits do not take the colors. "
                : "Auto leaves out the darkest and the brightest 0.5 % of the pixels, so a few hot or dead ones do not take the contrast. ")
            + "Full Range shows every value. The histogram's handles set the window by hand. Display only.")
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
    static let color = MarkInk.spot.color
    static let lineWidth = PictureLook.markWidth

    var body: some View {
        let r = PeakOverlayGeometry.radius(
            probeRadius: probeRadius,
            patternWidth: patternWidth,
            patternHeight: patternHeight,
            box: box
        )
        // One path for all disks, not a view for each: a pattern can hold hundreds (#304).
        Path { path in
            for p in peaks {
                let center = PeakOverlayGeometry.center(
                    x: p.x, y: p.y,
                    patternWidth: patternWidth, patternHeight: patternHeight, box: box
                )
                if let r {
                    path.addEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
                } else {
                    let h = Self.markerHalfSize
                    path.move(to: CGPoint(x: center.x - h, y: center.y))
                    path.addLine(to: CGPoint(x: center.x + h, y: center.y))
                    path.move(to: CGPoint(x: center.x, y: center.y - h))
                    path.addLine(to: CGPoint(x: center.x, y: center.y + h))
                }
            }
        }
        .strokedOnPicture(Self.color, width: Self.lineWidth)
        .accessibilityLabel(r == nil
            ? "\(peaks.count) detected peaks, marked at their centres; no probe kernel, so no disk radius is drawn"
            : "\(peaks.count) detected disks at the probe radius")
    }
}

/// Hand-clicked disk-centre labels: one yellow cross per centre, the mark of a place a person points at, beside the blue rings of
/// `PeakOverlay` for what was found, so the two are never mistaken for each other. Uses the same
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
        .strokedOnPicture(MarkInk.measure.color)
        .accessibilityLabel("\(centres.count) hand-clicked disk-centre labels at this scan position")
    }
}
