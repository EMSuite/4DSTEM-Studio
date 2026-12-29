import ShellControls
import ShellLayout
import SwiftUI
import ShellMetal
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DiffractoCore
import DSTEMSession
#endif

// MARK: - Diffraction (CBED)

/// The noun for the pattern on screen, shared by the diffraction pane and the
/// inspector's statistics rows, so "Pattern min" can never silently describe a
/// mean, a max or a region sum.
enum PatternSourceLabel {
    static func noun(mode: PatternDisplayMode, roiSummed: Bool) -> String {
        switch mode {
        case .current: roiSummed ? "ROI-sum pattern" : "Pattern"
        case .mean: "Mean pattern"
        case .max: "Max pattern"
        }
    }
}

/// The live CBED pane: the pattern at the selected scan position (or the ROI
/// sum, or the mean/max pattern), with the aperture, disk and fit overlays.
///
/// **Structure**, unchanged from the view this replaces: a compact single-line
/// header, a `GeometryReader` letterboxing the pattern with
/// `LayoutPolicy.fitted(in:aspect:)`, the image and every overlay in ONE
/// transformed container so SwiftUI maps hit-testing through the transform
/// (overlay handles stay pixel-accurate at any zoom), and a `PaneFooter`
/// carrying the scale bar and the colorbar chip.
///
/// **Two migration fixes** (owner findings):
/// - The fitted image is pinned to the TOP of the available space rather than
///   centred, so the header sits directly above the image instead of across a
///   band of slack.
/// - Zoom is SwiftUI's `scaleEffect`/`offset` for the overlays, and the SAME
///   map for the image, applied by the vertex shader (`MetalDisplayTransform`,
///   built from the same zoom and offset). The image is not inside the scaled
///   layer because a scaled `MTKView` grows its drawable with the zoom
///   (measured 2026-10-12: 914² px at 1x, 14656² at 16x, ~1.3 GB resident).
struct DiffractionPane: View {
    @Environment(AppState.self) private var appState
    /// "Show scale bar" (session S21, `Session/AppPreferences.swift`) — read
    /// directly from the environment rather than through `AppState`, since
    /// nothing but this pane's own footer (and `RealSpacePane`'s) needs it.
    @Environment(AppPreferences.self) private var preferences
    /// The pane's zoom, a reference so View > Zoom can act on it (`ZoomCommands`); `zp` is its state.
    @State private var zoomModel = PaneZoomModel()
    private var zp: ZoomPan { zoomModel.state }
    /// The pointer's sample, in a reference holder this view never reads (as `RealSpacePane.cursor`): a hover tick writes it and
    /// only `DiffractionCursorReadout` and `DiffractionCursorAccessibilityValue` re-evaluate.
    @State private var cursor = DiffractionCursorModel()
    /// The VoiceOver label cursor (audit 3.1): VoiceOver-only state, drawn nowhere. nil until first used (starts at the centre).
    @State private var labelCursor: DiskLabelCursor.Pixel?
    /// "Show claimed disks" (phase-mapping task): a per-viewer display
    /// preference, so it lives with the view and not in `AppState`.
    @AppStorage("phaseMapping.showClaimedDisks") private var showClaimedDisks = true
    /// Whether Prepare's "Ellipse correction" section is open: the same remembered state that section stores
    /// (`EllipseFitAnnulus.sectionStorageKey`), so the pane draws the fit annulus exactly while the section is on screen.
    @SceneStorage(EllipseFitAnnulus.sectionStorageKey) private var ellipseSectionIsOpen = false

    /// The claimed-disks overlay exists once a phase map has run.
    private var claimedDisksAvailable: Bool {
        appState.navigation.analysisMode == .phaseMapping && appState.phaseMapping.offersClaims
    }

    var body: some View {
        VStack(spacing: 6) {
            header
            GeometryReader { geometry in
                content(in: geometry.size)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(8)
        // `PaneSplit` hands a pane an explicit width rather than refusing
        // to go below its minimum the way `HSplitView` did, so the header
        // is compressible (`ViewThatFits`) and the clip is the backstop:
        // whatever still does not fit stays inside the pane instead of
        // overprinting the divider and its neighbour.
        .clipped()
        .contentShape(Rectangle())
        .overlay { ActivePaneOutline(pane: .diffraction) }
        .selectsPaneOnClick(.diffraction)
        // View > Zoom acts on the pane the reader last clicked (the default is this one).
        .zoomCommandTarget(zoomModel, isTarget: appState.activePane == .diffraction && appState.displayedPattern != nil)
        .onAppear { appState.paneZooms.pattern = zoomModel }   // lent to the agent door's set_view (#297)
    }

    /// Everything here is single-line on purpose: a wrapping title or readout
    /// changes the header's height, which moves the image below it. The title
    /// yields first — the window title already names the task.
    ///
    /// Two layouts, the first that fits wins (`PaneSplit` residual (a)): the
    /// full row, or — below the width its `.fixedSize()` controls need — the
    /// title, the ROI badge and one overflow menu holding the same controls.
    /// Neither announces a minimum width upward, which is the constraint-loop
    /// rule (`open-items.md`).
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            fullHeader
            compactHeader
        }
        // One constant height for both panes' headers: the diffraction
        // header's regular-size picker made it taller than the real-space
        // one, so the two images, each centred below its header, sat a few
        // points apart (observed on a real cube).
        .frame(height: LayoutPolicy.paneHeaderHeight)
    }

    private var title: some View {
        Text("Diffraction (CBED)")
            .font(.headline)
            .lineLimit(1)
            .layoutPriority(-1)
    }

    /// A summed pattern must never look like a single-position one: the ROI
    /// sum silently drives the probe kernel and the current-CBED peak count
    /// (#24).
    @ViewBuilder
    private var roiSumBadge: some View {
        if appState.patternDisplayMode == .current,
           appState.realSpaceShape != .point,
           appState.resultPresentation.virtualDiffractionPattern != nil {
            Text("ROI sum")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
                .fixedSize()
                .help("This pattern is the sum over the real-space region, "
                      + "not the pattern at one scan position. Set the "
                      + "region shape to Point to see a single position.")
                .accessibilityLabel("Showing a region-summed pattern, not a single scan position")
                .accessibilityIdentifier("pattern.roiSumBadge")
        }
    }

    /// The pane's zoom, once it is not 1×: a zoom nobody can see is just confusing, and View > Zoom changes it without a gesture
    /// to show it (as `RealSpacePane.zoomModeBadge`).
    @ViewBuilder
    private var zoomBadge: some View {
        if let text = ZoomPan.badgeText(zoom: zp.effectiveZoom),
           let spoken = ZoomPan.badgeSpoken(zoom: zp.effectiveZoom) {
            Text(text)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(Color.accentColor)
                .fixedSize()
                .help("\(spoken). Drag to pan; double-click, or View \u{203A} Zoom to Fit, to see the whole pattern.")
                .accessibilityLabel(spoken)
                .accessibilityIdentifier("pattern.zoomBadge")
        }
    }

    /// The header's flexible gap, which also holds the pointer readout. The readout is an OVERLAY of the gap, so it adds nothing
    /// to the header's ideal width: which of the two header layouts fits never depends on the pointer, and moving into the pane
    /// cannot collapse the controls into the overflow menu. It takes whatever the controls leave, shortening (and finally
    /// disappearing) rather than truncating a number.
    private var readoutSlot: some View {
        Color.clear
            .frame(minWidth: 8, idealWidth: 8, maxWidth: .infinity)
            .overlay(alignment: .trailing) { DiffractionCursorReadout(model: cursor) }
            .allowsHitTesting(false)
    }

    private var compactHeader: some View {
        @Bindable var appState = appState
        return HStack {
            title
            roiSumBadge
            zoomBadge
            readoutSlot
            if appState.meanPattern != nil || appState.fitOverlays.isAvailable
                || claimedDisksAvailable {
                Menu {
                    if appState.meanPattern != nil {
                        Picker("Pattern source", selection: $appState.patternDisplayMode) {
                            ForEach(PatternDisplayMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.inline)
                    }
                    if appState.fitOverlays.isAvailable {
                        Toggle("Fit overlay", isOn: $appState.showFitOverlay)
                    }
                    if claimedDisksAvailable {
                        Toggle("Show claimed disks", isOn: $showClaimedDisks)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .controlSize(.small)
                .fixedSize()
                .help("Pattern source and overlay controls — the pane is too narrow to show them in the header")
                .accessibilityLabel("Pattern display controls")
                .accessibilityIdentifier("pattern.compactControls")
            }
        }
    }

    private var fullHeader: some View {
        @Bindable var appState = appState
        return HStack {
            title
            roiSumBadge
            zoomBadge

            readoutSlot

            // Mean/max become meaningful once calibration computes them.
            if appState.meanPattern != nil {
                Picker("Pattern source", selection: $appState.patternDisplayMode) {
                    ForEach(PatternDisplayMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("pattern.displayMode")   // spoken name = the hidden title (a label would double it)
            }

            if appState.fitOverlays.isAvailable {
                Toggle("Fit overlay", isOn: $appState.showFitOverlay)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .fixedSize()
                    .accessibilityLabel("Fit overlay")
                    .help("Draw the fitted model (origin/ellipse, strain lattice, or matched template) over the pattern. In Prepare it also greys, in the real-space image, the scan positions the origin fit's robust trim excluded.")
            }

            if claimedDisksAvailable {
                Toggle("Show claimed disks", isOn: $showClaimedDisks)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .fixedSize()
                    .accessibilityLabel("Show claimed disks")
                    .help("Ring each detected disk at this scan position in the colour of the phase that claimed it: the matrix, a precipitate phase, or unexplained.")
                    .accessibilityIdentifier("pattern.showClaimedDisks")
            }

            if let pattern = appState.displayedPattern {
                Text("\(pattern.qx) × \(pattern.qy)")
                    .help("Detector Qx × Qy — columns × rows.")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
    }

    @ViewBuilder
    private func content(in size: CGSize) -> some View {
        if let pattern = appState.displayedPattern {
            let qx = pattern.qx, qy = pattern.qy
            // The same condition that draws the click catcher for labelling below (Disks mode, toggle on).
            let labelActive = appState.navigation.analysisMode == .disks && appState.diskCentreLabels.labelling
            let box = LayoutPolicy.fitted(in: size, aspect: CGFloat(qx) / CGFloat(qy))
            let norm = appState.normalizedPatternPixels()   // cached per patternVersion
            // Fit verification: read once for the overlay (in the zoomed layer) and its key chip (outside it).
            let fit = appState.fitOverlays
            // Each of these is computed on read (geometry is rebuilt), so they
            // are read ONCE per body and shared by the overlay and its key.
            let fitStrain = fit.strain
            let fitTemplate = fit.template
            let fitOrigin = fit.originPoint
            let fitEllipse = fit.ellipse
            let originFlagged = CalibrationReadinessReport.originIsFlagged(
                calibration: appState.calibrationSession.calibration, provenance: appState.calibrationSession.provenance)
            let fitLegend = PatternFitOverlay.legendText(
                strain: fitStrain, template: fitTemplate,
                originPoint: fitOrigin, ellipse: fitEllipse, originFlagged: originFlagged)

            ZStack {
                ZStack {
                    // The image itself is drawn BEHIND this layer, by the shader (see
                    // the `.background` below); this layer carries the overlays.
                    Color.clear.frame(width: box.width, height: box.height)

                    // Interactive annular aperture (Virtual Detector only).
                    if appState.navigation.analysisMode == .virtualDetector {
                        ApertureOverlay(
                            aperture: appState.aperture,
                            shape: appState.resultPresentation.virtualShape,
                            patternWidth: qx, patternHeight: qy,
                            zoom: zp.drawZoom,
                            onEdited: { appState.updateAperture($0) },
                            onCommit: { appState.commitApertureChange() }
                        )
                        .equatable()
                    }

                    // Detected Bragg disks for the current pattern (Disks mode).
                    if appState.navigation.analysisMode == .disks,
                       !appState.currentPeaks.isEmpty {
                        PeakOverlay(
                            peaks: appState.currentPeaks,
                            probeRadius: appState.probeKernel?.probeRadius,
                            patternWidth: qx, patternHeight: qy,
                            box: box
                        )
                        .allowsHitTesting(false)
                    }

                    // Hand-clicked disk-centre labels (Disks mode only —
                    // labelling is one scan position at a time). Shown once
                    // there is something to show, or while the click-mode
                    // toggle is on so the user can see where a click would
                    // land.
                    if appState.navigation.analysisMode == .disks {
                        let labels = appState.diskCentreLabels
                        let centres = labels.centres(
                            ry: appState.selectedScan.y, rx: appState.selectedScan.x
                        )
                        if labels.labelling || !centres.isEmpty {
                            CentreLabelOverlay(
                                centres: centres, patternWidth: qx, patternHeight: qy, box: box
                            )
                            .allowsHitTesting(false)
                        }
                        if labels.labelling {
                            // `.simultaneousGesture`, not `.gesture`: this
                            // view sits inside the same ZStack `.zoomPan`
                            // attaches to (pinch/pan/double-tap-to-reset),
                            // so labelling must coexist with those gestures.
                            Color.clear
                                .frame(width: box.width, height: box.height)
                                .contentShape(Rectangle())
                                .simultaneousGesture(
                                    SpatialTapGesture().onEnded { value in
                                        let px = PeakOverlayGeometry.pixel(
                                            at: value.location,
                                            patternWidth: qx, patternHeight: qy, box: box
                                        )
                                        _ = appState.toggleDiskCentre(atPatternRow: px.y, col: px.x)
                                    }
                                )
                        }
                    }

                    // Phase mapping: which phase claimed each detected disk here.
                    if claimedDisksAvailable, showClaimedDisks {
                        PhaseClaimLayer(patternWidth: qx, patternHeight: qy, box: box, part: .rings)
                    }

                    // The annulus Fit Ellipse samples, around the centre the fit takes (the aperture's), while its section is open.
                    if EllipseFitAnnulus.isShown(
                        workspace: appState.navigation.workspaceArea, sectionIsOpen: ellipseSectionIsOpen,
                        inspectorIsVisible: appState.navigation.panels.inspectorIsVisible),
                       let annulus = EllipseFitAnnulus.metrics(
                        centerX: appState.aperture.centerX, centerY: appState.aperture.centerY,
                        inner: appState.calibrationSession.ellipseFitInnerRadius,
                        outer: appState.calibrationSession.ellipseFitOuterRadius,
                        patternWidth: qx, patternHeight: qy, box: box) {
                        EllipseFitAnnulusOverlay(
                            metrics: annulus, zoom: zp.drawZoom,
                            spoken: EllipseFitAnnulus.spoken(
                                centerX: appState.aperture.centerX, centerY: appState.aperture.centerY,
                                inner: appState.calibrationSession.ellipseFitInnerRadius,
                                outer: appState.calibrationSession.ellipseFitOuterRadius))
                            .frame(width: box.width, height: box.height)
                    }

                    // Fit verification: measured peaks against the fitted model
                    // (strain lattice / ACOM template / origin + ellipse).
                    if fitStrain != nil || fitTemplate != nil
                        || fitOrigin != nil || !fitEllipse.isEmpty {
                        PatternFitOverlay(
                            strain: fitStrain,
                            template: fitTemplate,
                            originPoint: fitOrigin,
                            ellipse: fitEllipse,
                            measuredPeaks: (fitStrain != nil || fitTemplate != nil)
                                ? fit.storedPeaksAtSelection : [],
                            probeRadius: appState.probeKernel?.probeRadius,
                            patternWidth: qx, patternHeight: qy,
                            box: box,
                            originFlagged: originFlagged
                        )
                    }
                }
                .frame(width: box.width, height: box.height)
                // The pointer's pixel, read in the UNZOOMED container (SwiftUI maps the hover through the zoom and pan below,
                // as it maps the aperture handles' drags), so the same pixel is named at any zoom.
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location): readPointer(at: location, pattern: pattern, box: box)
                    case .ended: cursor.clear()
                    }
                }
                .scaleEffect(zp.drawZoom)
                .offset(zp.effectiveOffset)
                .frame(width: box.width, height: box.height)
                .background {
                    // Pane-sized and untransformed: the shader applies the zoom and
                    // offset (`MetalDisplayTransform`) so the drawable stays pane-sized
                    // at any zoom. Inside the clip, behind the overlays.
                    MetalImageView(
                        pixels: norm,
                        width: qx, height: qy,
                        contentVersion: appState.patternVersion,
                        colormap: appState.patternColormap,
                        displayLo: appState.patternDisplayRangeLo,
                        displayHi: appState.patternDisplayRangeHi,
                        gamma: appState.patternGamma
                    )
                    .displayTransform(MetalDisplayTransform(
                        paneSize: box, imageBox: box,
                        zoom: zp.drawZoom, offset: zp.effectiveOffset))
                    .frame(width: box.width, height: box.height)
                    .allowsHitTesting(false)
                }
                .clipped()
                .contentShape(Rectangle())
                .border(Color.primary.opacity(0.08))
                .zoomPan(zoomModel, box: box)

                // The scan navigator, for a result whose pixels cannot be clicked to choose a
                // scan position (a Bragg-vector map, a reconstruction): top-trailing, beside the
                // pattern it drives, and OUTSIDE the zoomed, clipped layer so it keeps its size
                // and its corner at any zoom and a drag on it never pans the pattern. It used to
                // cover the result map (owner card Q3 a, 2026-10-04).
                if ScanNavigatorPlacement.isShown(domain: appState.displayedProduct?.domain,
                                                  hasImage: appState.scanNavigationImage != nil),
                   let navigator = appState.scanNavigationImage {
                    ScanNavigatorInset(image: navigator)
                        .padding(8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity,
                               alignment: .topTrailing)
                }

                // Calibrated q-space scale bar (px fallback), zoom-aware, and
                // the intensity legend — one bottom row so they cannot collide
                // on a narrow pane.
                //
                // mrad shows the direct scattering angle, but falls back to the
                // reciprocal/px behaviour automatically if the Q calibration or
                // the voltage it needs disappears.
                PaneFooter {
                    if preferences.showScaleBar {
                        if appState.patternScaleUnit == .milliradians,
                           let mradPerPixel = appState.dpcMilliradiansPerDetectorPixel {
                            ScaleBar(
                                unitsPerPoint: Double(mradPerPixel) * Double(qx)
                                    / Double(box.width) / Double(zp.drawZoom),
                                unitLabel: "mrad")
                        } else {
                            let bar = appState.calibrationSession.calibration.diffractionScaleBar
                            ScaleBar(
                                unitsPerPoint: bar.perPixel * Double(qx)
                                    / Double(box.width) / Double(zp.drawZoom),
                                unitLabel: CalibrationUnitConversion.displayLabel(bar.unitLabel))
                        }
                    }
                } trailing: {
                    if let range = appState.patternDisplayedValueRange {
                        // The chip IS the colormap control — click it.
                        PaneColormapChip(pane: .diffraction) {
                            Colorbar(
                                colormap: appState.patternColormap,
                                low: range.low,
                                high: range.high,
                                unitLabel: logScaleLabel,
                                gamma: appState.patternGamma
                            )
                        }
                    }
                }

                // The fit overlay's key, at the pane's top-leading corner and OUTSIDE the zoomed, clipped
                // layer: drawn in image space it was scaled and clipped away when zoomed (P7b). The
                // diffraction pane has nothing else in this corner (the scale bar and colorbar are at the
                // bottom; the SCAN navigator, when shown, is at the opposite, top-trailing corner).
                if !fitLegend.isEmpty {
                    PatternFitLegend(text: fitLegend)
                        .padding(6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .allowsHitTesting(false)
                }

                // The claimed-disk legend and note: the same unzoomed slot, so they keep their size
                // and corner at any zoom (P2c). Drawn inside the zoom transform they scaled with it.
                if claimedDisksAvailable, showClaimedDisks {
                    PhaseClaimLayer(patternWidth: qx, patternHeight: qy, box: box, part: .legend)
                }
            }
            .frame(width: box.width, height: box.height)
            // Centred, as Preview centres a photo. Top-pinning was tried
            // first (a review note about the header sitting far from the
            // image) and looked broken on screen: a square pattern in a tall,
            // narrow pane left ~400 pt of dead space below it (measured in a
            // 1470 pt window).
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Diffraction pattern")
            .modifier(DiffractionCursorAccessibilityValue(
                model: cursor,
                fallback: "Scan X \(appState.selectedScan.x), Y \(appState.selectedScan.y); \(qx) by \(qy) detector pixels"
                    + (labelActive
                        ? "; " + DiskLabelCursor.spokenValue(DiskLabelCursor.resolved(labelCursor, patternWidth: qx, patternHeight: qy))
                        : "")))
            // A readout never outlives its basis. A new pattern under a resting pointer (arrow-key scan stepping, mean or max,
            // a new load) re-reads the same pixel; a zoom or pan under it moves the pixel the pointer is on without a hover
            // event, so the readout clears until the pointer moves.
            .onChange(of: appState.patternVersion) { refreshPointer(pattern: pattern) }
            // A new Q scale, origin or ellipse, or the mrad mode, changes the q of the pixel the resting pointer is on.
            .onChange(of: readoutBasis(for: pattern)?.key) { refreshPointer(pattern: pattern) }
            .onChange(of: zp.drawZoom) { cursor.clear() }
            .onChange(of: zp.effectiveOffset) { cursor.clear() }
            .accessibilityHint(ZoomPan.accessibilityHint)
            .zoomPanAccessibilityActions(zoomModel, box: box)
            .modifier(LabelCursorAccessibilityActions(
                cursor: $labelCursor, active: labelActive, patternWidth: qx, patternHeight: qy
            ))
        } else {
            ContentUnavailableView(
                "No Diffraction Pattern",
                systemImage: "circle.dashed",
                description: Text("Open a 4DSTEM .h5 file to view diffraction patterns")
            )
        }
    }

    private var logScaleLabel: String {
        appState.logScale ? "intensity · log display" : "intensity"
    }

    // MARK: Pointer readout

    /// What a q needs from the session (`DiffractionPointerReadout.Basis`): read at the hover tick, not in the body.
    private func readoutBasis(for pattern: DiffractionPattern) -> DiffractionPointerReadout.Basis? {
        guard let d = appState.descriptor else { return nil }
        return .make(
            calibration: appState.calibrationSession.calibration, descriptor: d, selectedScan: appState.selectedScan,
            patternMode: appState.patternDisplayMode, regionShape: appState.realSpaceShape,
            scaleUnit: appState.patternScaleUnit, mradPerPixel: appState.dpcMilliradiansPerDetectorPixel)
    }

    private func readPointer(at location: CGPoint, pattern: DiffractionPattern, box: CGSize) {
        let pixel = DiffractionPointerReadout.pixel(
            at: location, patternWidth: pattern.qx, patternHeight: pattern.qy, box: box)
        // The same pixel as the last tick, same pattern: nothing to recompute (the origin work is O(scan)).
        if pixel == cursor.pixel, cursor.sample != nil { return }
        cursor.pixel = pixel
        cursor.sample = pixel.flatMap { readSample(at: $0, pattern: pattern) }
    }

    private func refreshPointer(pattern: DiffractionPattern) {
        cursor.refresh(pattern: pattern, basis: readoutBasis(for: pattern))
    }

    private func readSample(at pixel: DiffractionPointerReadout.Pixel,
                            pattern: DiffractionPattern) -> DiffractionPointerReadout.Sample? {
        guard let basis = readoutBasis(for: pattern) else { return nil }
        return DiffractionPointerReadout.sample(at: pixel, in: pattern, basis: basis)
    }
}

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
private struct ScanMoveAccessibilityActions: ViewModifier {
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
private struct LabelCursorAccessibilityActions: ViewModifier {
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
                colormap: .viridis
            )
            .frame(width: width, height: height)
            let x = (CGFloat(appState.selectedScan.x) + 0.5) / CGFloat(image.width) * width
            let y = (CGFloat(appState.selectedScan.y) + 0.5) / CGFloat(image.height) * height
            Circle().stroke(.white, lineWidth: 1.5)
                .background(Circle().stroke(.black, lineWidth: 3))
                .frame(width: 9, height: 9)
                .position(x: x, y: y)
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

// MARK: - Real space (the result viewer)

/// The real-space pane: whatever the current analysis produced — a virtual
/// detector image, a DPC map, a Bragg-vector map, strain, an IPF map — with
/// the scan-position selection, the ROI, and the legends the result calls for.
///
/// Same structure and the same two migration fixes as `DiffractionPane`.
struct RealSpacePane: View {
    /// Whether this pane offers the scan-position marker and click-to-scrub.
    ///
    /// False in Results: the marker moves the position the DIFFRACTION pane
    /// reads, and Results has no diffraction pane, so it drew a control
    /// whose effect was invisible from where it was drawn.
    var allowsScanSelection = true

    @Environment(AppState.self) private var appState
    /// "Show scale bar" (session S21, `Session/AppPreferences.swift`).
    @Environment(AppPreferences.self) private var preferences
    /// The object table's selection (nil where no app scene provides it).
    @Environment(PrecipitateTableSelection.self) private var tableSelection: PrecipitateTableSelection?
    /// The pane's zoom, a reference so View > Zoom can act on it (`ZoomCommands`); `zp` is its state.
    @State private var zoomModel = PaneZoomModel()
    private var zp: ZoomPan { zoomModel.state }
    /// The pointer's sample lives in a reference holder that THIS view never
    /// reads: a hover tick writes it, and only `CursorReadout` and
    /// `CursorAccessibilityValue` (which read it) re-evaluate. As `@State`
    /// value it re-ran the whole pane body — overlays, caches, legend — on
    /// every pointer move (review 2026-10-07, F1).
    @State private var cursor = CursorSampleModel()
    @State private var showingStatus = false

    /// Name of the image+overlay container's coordinate space. The scan-marker
    /// handle reads its drag here rather than in `.local`, which for a
    /// `.position`ed view is that view's own frame, not the image's.
    private static let imageSpace = "realSpaceImage"

    /// The DPC colour wheel is scientific drawing, and a legend that is not
    /// round is not this legend — so it takes a size, as the pane's other
    /// scientific overlays do. Same size as the view this replaces.
    private static let colorWheelLegendSize: CGFloat = 54

    /// Zoomed in means pan owns a plain drag and the marker owns its handle
    /// (backlog #35). See `RealSpacePointerPolicy` for why zooming *out* is
    /// deliberately still the scrub mode.
    private var isZoomed: Bool {
        RealSpacePointerPolicy.mode(zoom: zp.effectiveZoom) == .panAndGrab
    }

    var body: some View {
        GeometryReader { pane in
            let below = isStrainMap && pane.size.width < LayoutPolicy.strainReadoutLine
            VStack(spacing: 6) {
                header(readoutBelow: below)
                GeometryReader { geometry in
                    content(in: geometry.size)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if below {
                    // Reserve the line even off the map. Moving the pointer
                    // must never move the image it is sampling.
                    HStack(spacing: 4) {
                        zoomModeBadge
                        Spacer(minLength: 0)
                        CursorReadout(model: cursor).minimumScaleFactor(0.8)
                    }
                    .frame(height: LayoutPolicy.paneHeaderHeight)
                }
            }
        }
        .padding(8)
        // `PaneSplit` hands a pane an explicit width rather than refusing
        // to go below its minimum the way `HSplitView` did, so the header
        // is compressible (`ViewThatFits`) and the clip is the backstop:
        // whatever still does not fit stays inside the pane instead of
        // overprinting the divider and its neighbour.
        .clipped()
        .contentShape(Rectangle())
        .overlay { ActivePaneOutline(pane: .realSpace) }
        .selectsPaneOnClick(.realSpace)
        // View > Zoom acts on the pane the reader last clicked; in Results this is the only image pane, so it always does.
        .zoomCommandTarget(zoomModel, isTarget: (!allowsScanSelection || appState.activePane == .realSpace) && resultSize != nil)
        .onAppear { appState.paneZooms.result = zoomModel }   // lent to the agent door's set_view (#297)
        // Arrow-key scan stepping is NOT here. It has exactly one owner —
        // `WorkspaceView`, on the container holding both panes, which is where
        // the old window had it and which is what lets the keys work while
        // either pane holds focus. A second handler on this pane would be a
        // second copy of a scientific selection rule.
    }

    // MARK: Geometry of the displayed product

    /// Size of whichever result (scalar or RGBA) is active. While a quality
    /// field is being inspected, its own dimensions take precedence — it is
    /// scan-shaped like the result, but the view should never assume they
    /// match exactly.
    private var resultSize: (width: Int, height: Int)? {
        if let field = appState.displayedQualityField {
            return (field.image.width, field.image.height)
        }
        if let rgba = appState.displayedResultRGBA { return (rgba.width, rgba.height) }
        if let image = appState.displayedResultImage { return (image.width, image.height) }
        return nil
    }

    /// The origin trim's mask when it is this scan's and Prepare is judging it
    /// (`FitOverlayPresentation.originTrim` decides; the pane only draws).
    private func originTrim(matching dims: (width: Int, height: Int))
        -> FitOverlays.OriginTrimOverlay? {
        // `appState.originTrimOverlay` is `fitOverlays.originTrim`, remembered
        // against the origin mask instead of re-walked on every body.
        guard let trim = appState.originTrimOverlay,
              trim.width == dims.width, trim.height == dims.height else { return nil }
        return trim
    }

    private var mapsScanPositions: Bool {
        guard allowsScanSelection,
              appState.displayedProduct?.domain == .scan,
              let dims = resultSize, let descriptor = appState.descriptor,
              dims.width == descriptor.rx, dims.height == descriptor.ry else {
            return false
        }
        return true
    }

    /// The display orientation applies to scan-domain products only, so a
    /// detector-domain result shown in this same viewer is never transformed.
    /// Shared with the export path so the figure and the screen can never
    /// disagree about what "as displayed" means.
    private var orientation: RealSpaceDisplayOrientation {
        appState.effectiveRealSpaceDisplayOrientation
    }

    private var mirrored: Bool { appState.effectiveRealSpaceDisplayMirrored }

    // MARK: Header

    private var isStrainMap: Bool {
        appState.displayedResultKind.hasPrefix("strain") && appState.displayedQualityField == nil
    }

    /// The first row that fits wins. A strain map can trade the whole
    /// status for a button, never the component name for half a status.
    private func header(readoutBelow: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            fullHeader(readoutBelow: readoutBelow)
            compactHeader(readoutBelow: readoutBelow)
            if isStrainMap {
                compactHeader(readoutBelow: readoutBelow, statusButton: true)
            }
        }
        // One constant height for both panes' headers: the diffraction
        // header's regular-size picker made it taller than the real-space
        // one, so the two images, each centred below its header, sat a few
        // points apart (observed on a real cube).
        .frame(height: LayoutPolicy.paneHeaderHeight)
    }

    private var title: some View {
        Text(appState.resultPaneTitle)
            .font(.headline)
            .lineLimit(1)
            .truncationMode(.tail)
            .help(appState.resultPaneTitle)
            .accessibilityIdentifier("result.title")
    }

    private var cursorReadout: some View {
        CursorReadout(model: cursor)
            .layoutPriority(1)   // before the title, which comes before a long badge (-1) and the gap (-2)
    }

    private func compactHeader(readoutBelow: Bool, statusButton: Bool = false) -> some View {
        HStack(spacing: statusButton ? 4 : nil) {
            title.minimumScaleFactor(statusButton ? 0.8 : 1)
            statusBadge(button: statusButton)
            staleBadge
            if !readoutBelow { zoomModeBadge }
            Spacer(minLength: statusButton ? 0 : 8).layoutPriority(-2)
            if !readoutBelow { cursorReadout }
            compactControls
        }
    }

    /// The same controls as `qualityToggle` and `orientationControl`, bound
    /// to the same state, as menu items.
    @ViewBuilder
    private var compactControls: some View {
        @Bindable var appState = appState
        @Bindable var resultPresentation = appState.resultPresentation
        let hasQuality = appState.displayedProduct?.qualityFields.isEmpty == false
        let isScan = appState.displayedProduct?.domain == .scan
        if hasQuality || isScan {
            Menu {
                if hasQuality {
                    Toggle("Inspect quality field", isOn: $resultPresentation.inspectQualityField)
                }
                if isScan {
                    Picker("View orientation — display only",
                           selection: $appState.realSpaceDisplayOrientation) {
                        ForEach(RealSpaceDisplayOrientation.allCases) { orientation in
                            Text(orientation.displayName).tag(orientation)
                        }
                    }
                    .pickerStyle(.inline)
                    Toggle("Mirror horizontally", isOn: $appState.realSpaceDisplayMirrored)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .controlSize(.small)
            .fixedSize()
            .help("Display controls — the pane is too narrow to show them in the header")
            .accessibilityLabel("More display controls")
            .accessibilityIdentifier("result.compactControls")
        }
    }

    private func fullHeader(readoutBelow: Bool) -> some View {
        HStack {
            title
            statusBadge()
            staleBadge
            qualityToggle
            orientationControl
            if !readoutBelow { zoomModeBadge }

            Spacer(minLength: 8).layoutPriority(-2)

            if let dims = resultSize {
                Text("\(dims.width) × \(dims.height)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            if appState.displayedProduct?.domain == .detector {
                // NAMED, because the app and py4DSTEM disagree about which
                // axis "qx" is: the file's order is [Ry, Rx, Qy, Qx], so the
                // app's qx is the columns, while py4DSTEM's qx is the rows.
                // Unnamed, these two glyphs contradicted the "Qx × Qy" printed
                // inches away and nobody could tell which convention was meant.
                Text("py4DSTEM qᵧ →  ·  qₓ ↓")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .help("py4DSTEM's detector axes: its qy runs along the app's "
                          + "detector columns, its qx down the rows. The app's own "
                          + "Qx × Qy, shown elsewhere, is columns × rows.")
                    .accessibilityLabel("Detector axes: q y increases right, q x increases down")
            }
            if !readoutBelow { cursorReadout }
        }
    }

    /// Persistent, coloured badge naming the displayed result's interpretation
    /// status — or, while a quality field is being inspected, a neutral badge
    /// naming that field instead of relabeling the scientific result.
    @ViewBuilder
    private func statusBadge(button: Bool = false) -> some View {
        if let field = appState.displayedQualityField {
            badge(text: "quality · \(field.name) (\(field.units))", color: .gray)
                .help("Interpretation status of the displayed result")
                .accessibilityLabel("Inspecting quality field \(field.name), units \(field.units)")
                .accessibilityIdentifier("result.statusBadge")
        } else if let status = appState.displayedProduct?.quantitativeStatus {
            let note = appState.displayedStatusNote
            let notes = appState.strainBadgeNotes
            let text = ([status.rawValue.capitalized] + notes).joined(separator: " · ")
            let detail = [text, note ?? "Interpretation status of the displayed result"].joined(separator: "\n")
            Group {
                if button {
                    Button { showingStatus.toggle() } label: {
                        Image(systemName: "info.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showingStatus) {
                        Text(detail)
                            .frame(width: LayoutPolicy.popoverWidth, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding()
                            .accessibilityIdentifier("result.statusDetails")
                    }
                } else {
                    Text(text).font(.caption.weight(.semibold))
                }
            }
            .foregroundStyle(statusColor(status))
            .fixedSize()
            .help(detail)
            .accessibilityLabel("Interpretation status: \(text)" + (note.map { ". " + $0 } ?? ""))
            .accessibilityIdentifier("result.statusBadge")
        }
    }

    /// The displayed Bragg-vector map was produced by settings the Bragg panel
    /// no longer holds (backlog #34). The app already knew this — the same flag
    /// gates strain and ACOM — but the *result pane* said nothing, so a map left
    /// over from an earlier run (including one left behind by a cancelled
    /// re-run) read as the current one. A displayed result has to carry its own
    /// validity; being correct in a panel the user is not looking at does not
    /// count.
    @ViewBuilder
    private var staleBadge: some View {
        if appState.navigation.analysisMode == .disks,
           appState.diskDetectionSettingsAreStale,
           appState.displayedResultKind == "bragg_vector_map" {
            badge(text: "Earlier settings", color: .orange)
                .help("This map was produced by the previous detection settings. "
                      + "Run Detect All Disks again to bring it up to date.")
                .accessibilityLabel(
                    "Stale: this map was produced by earlier detection settings"
                )
                .accessibilityIdentifier("result.staleBadge")
        }
    }

    /// Zooming in changes who owns a drag (#35), and a mode nobody can see is
    /// just confusing — so the pane says which one it is in, and how to leave.
    @ViewBuilder
    private var zoomModeBadge: some View {
        if isZoomed, mapsScanPositions {
            Text("Pan ×\(zp.effectiveZoom, specifier: "%.1f")")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(Color.accentColor)
                .fixedSize()
                .help("Zoomed in: drag to pan, drag the white marker to move the "
                      + "scan position, double-click to reset. At 1× a click "
                      + "anywhere moves the scan position.")
                .accessibilityLabel(
                    "Zoomed to \(String(format: "%.1f", locale: .autoupdatingCurrent, zp.effectiveZoom)) times; "
                        + "dragging pans, and the scan position moves by its marker handle"
                )
                .accessibilityIdentifier("result.zoomModeBadge")
        } else if let text = ZoomPan.badgeText(zoom: zp.effectiveZoom),
                  let spoken = ZoomPan.badgeSpoken(zoom: zp.effectiveZoom) {
            // Zoomed out, or a result with no scan marker to explain: only the zoom (View > Zoom changes it with no gesture).
            Text(text)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(Color.accentColor)
                .fixedSize()
                .help("\(spoken). Drag to pan; double-click, or View \u{203A} Zoom to Fit, to see the whole image.")
                .accessibilityLabel(spoken)
                .accessibilityIdentifier("result.zoomBadge")
        }
    }

    private func statusColor(_ status: ProductQuantitativeStatus) -> Color {
        switch status {
        case .quantitative: .green
        case .relative: .blue
        case .exploratory: .orange
        case .categorical: .purple
        }
    }

    /// A badge is a word in its colour, not a capsule; `fixedSize` so a narrow
    /// pane header never wraps it.
    private func badge(text: String, color: Color) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .fixedSize()
    }

    /// Swap the viewer to the displayed product's paired quality field
    /// (strain ↔ fit residual, ACOM ↔ reliability). Display-only — it never
    /// touches the retained product, exports, or persistence. Hidden entirely
    /// when the displayed result carries no quality field.
    @ViewBuilder
    private var qualityToggle: some View {
        @Bindable var resultPresentation = appState.resultPresentation
        if appState.displayedProduct?.qualityFields.isEmpty == false {
            Toggle(isOn: $resultPresentation.inspectQualityField) {
                Image(systemName: appState.resultPresentation.inspectQualityField
                      ? "exclamationmark.magnifyingglass" : "checkmark.seal")
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help("Inspect the quality field paired with this result (display only — exports and saved products are unchanged)")
            .accessibilityLabel(appState.resultPresentation.inspectQualityField
                ? "Showing quality field; toggle to show the result"
                : "Inspect the quality field paired with this result")
            .accessibilityIdentifier("result.qualityToggle")
        }
    }

    /// View orientation for the real-space image (backlog #17b). Offered only
    /// for scan-domain products: the diffraction pattern must never get one,
    /// because the app already carries a measured R–Q rotation and a display
    /// rotation of the CBED would be indistinguishable from it.
    ///
    /// The wording deliberately says "View orientation … display only" rather
    /// than "rotate", so it cannot be read as the scientific rotation. The
    /// full sentence lives in `.help`: a long single-line `Text` inside a menu
    /// sets the whole flyout's width.
    @ViewBuilder
    private var orientationControl: some View {
        @Bindable var appState = appState
        if appState.displayedProduct?.domain == .scan {
            Menu {
                Picker("View orientation — display only",
                       selection: $appState.realSpaceDisplayOrientation) {
                    ForEach(RealSpaceDisplayOrientation.allCases) { orientation in
                        Text(orientation.displayName).tag(orientation)
                    }
                }
                .pickerStyle(.inline)
                Divider()
                Toggle("Mirror horizontally", isOn: $appState.realSpaceDisplayMirrored)
            } label: {
                Image(systemName: appState.realSpaceDisplayIsDefault
                      ? "rotate.right" : "rotate.right.fill")
            }
            // `.borderlessButton` is deprecated; this is its documented
            // replacement, and unlike it, it exists on both platforms.
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .fixedSize()
            .controlSize(.small)
            .help("View orientation of the real-space image — display only. "
                  + "This is not the measured R–Q rotation calibration.")
            .accessibilityLabel(
                "View orientation, display only, currently "
                    + appState.realSpaceDisplayOrientation.displayName
                    + (appState.realSpaceDisplayMirrored ? ", mirrored horizontally" : "")
            )
            .accessibilityIdentifier("result.viewOrientation")
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(in size: CGSize) -> some View {
        if let dims = resultSize {
            let orientation = self.orientation
            let imageAspect = CGFloat(dims.width) / CGFloat(dims.height)
            // `box` is the footprint ON SCREEN, so it uses the rotated aspect;
            // `imageBox` is the container the image and its overlays are laid
            // out in, which stays in image orientation. A quarter turn swaps
            // one into the other.
            let box = LayoutPolicy.fitted(
                in: size, aspect: orientation.swapsAxes ? 1 / imageAspect : imageAspect
            )
            let imageBox = orientation.swapsAxes
                ? CGSize(width: box.height, height: box.width) : box
            // Quality inspection swaps the viewer to the paired quality field
            // (display only) — a distinct version space so the texture cache
            // re-uploads on toggle instead of reusing the scientific result's.
            let qualityField = appState.displayedQualityField
            let norm = qualityField != nil
                ? appState.normalizedQualityPixels() : appState.normalizedResultPixels()
            let effZoom = zp.drawZoom
            // Read once per body; the legend (footer) takes the same value.
            let trim = mapsScanPositions ? originTrim(matching: dims) : nil
            // The image's place in the pane: the shader's, and that of the overlays drawn at screen size.
            let display = MetalDisplayTransform(
                paneSize: box, imageBox: imageBox, zoom: effZoom, offset: zp.effectiveOffset,
                rotationDegrees: orientation.degrees, mirrored: mirrored)

            ZStack {
                // Image + overlays share ONE scaled container, so the marker,
                // ROI and click mapping stay aligned at any zoom (SwiftUI maps
                // hit-testing through the transform).
                //
                // The display orientation (#17b) is applied to that same shared
                // container, and the cursor/selection mapping lives INSIDE it.
                // So the inverse transform is applied by SwiftUI's own hit
                // testing: the inspector keeps reporting true scan indices
                // rather than following the rotation, without this view ever
                // hand-rolling an inversion that could drift from the forward
                // transform.
                ZStack {
                    // The image is drawn behind this layer by the shader (the
                    // `.background` below); this layer holds the overlays and, via the
                    // frame, the layout size the rotation and mirror act on.
                    Color.clear.frame(width: imageBox.width, height: imageBox.height)

                    // Who owns a plain drag here depends on zoom (#35). At zoom
                    // 1 the whole pane scrubs, exactly as before. Zoomed in, the
                    // scrub layer is not mounted at all — that is what lets the
                    // drag fall through to the zoom/pan gesture and makes a
                    // zoomed real-space image pannable — and the marker gets its
                    // own grab handle instead.
                    if mapsScanPositions, !isZoomed {
                        selectionLayer(box: imageBox, imgW: dims.width, imgH: dims.height)
                            .frame(width: imageBox.width, height: imageBox.height)
                    }

                    // Marker at the current scan position.
                    if mapsScanPositions {
                        crosshair(box: imageBox, imgW: dims.width, imgH: dims.height)
                    }

                    // Region of interest for virtual diffraction (sum patterns).
                    if mapsScanPositions, appState.realSpaceShape != .point,
                       appState.realSpaceROIIsRelevant {
                        regionOverlay(box: imageBox, imgW: dims.width, imgH: dims.height)
                            .frame(width: imageBox.width, height: imageBox.height)
                    }

                    // Positions the origin fit's robust trim excluded (S23):
                    // a wash in the shared container, so it follows zoom,
                    // rotation and mirroring with the image it marks.
                    if let trim {
                        OriginTrimWash(overlay: trim)
                            .frame(width: imageBox.width, height: imageBox.height)
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: imageBox.width, height: imageBox.height)
                .coordinateSpace(.named(Self.imageSpace))
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        let x = min(dims.width - 1, max(0,
                            Int(location.x / max(imageBox.width, 1) * CGFloat(dims.width))))
                        let y = min(dims.height - 1, max(0,
                            Int(location.y / max(imageBox.height, 1) * CGFloat(dims.height))))
                        cursor.sample = appState.displayedProduct?.sample(x: x, y: y)
                        appState.updatePrecipitateHover(x: x, y: y)
                    case .ended:
                        cursor.sample = nil
                        appState.updatePrecipitateHover(x: nil, y: nil)
                    }
                }
                .rotationEffect(.degrees(orientation.degrees))
                .scaleEffect(x: mirrored ? -1 : 1, y: 1)
                .frame(width: box.width, height: box.height)
                .scaleEffect(effZoom)
                .offset(zp.effectiveOffset)
                .frame(width: box.width, height: box.height)
                .background {
                    // Pane-sized and untransformed; the shader applies the rotation,
                    // mirror, zoom and offset the SwiftUI layer above applies to the
                    // overlays (`MetalDisplayTransform`), so the drawable does not
                    // grow with the zoom. Nothing is painted behind it: the shader
                    // draws every in-image pixel, and what lies outside is transparent.
                    MetalImageView(
                        pixels: norm,
                        width: dims.width, height: dims.height,
                        contentVersion: qualityField != nil
                            ? appState.displayedResultVersion &+ 0x4000_0000
                            : appState.displayedResultVersion,
                        colormap: qualityField != nil ? .viridis : appState.displayedResultColormap,
                        rgba: qualityField != nil ? nil : appState.displayedResultRGBA?.rgba,
                        displayLo: qualityField != nil ? 0 : appState.displayedResultRangeLo,
                        displayHi: qualityField != nil ? 1 : appState.displayedResultRangeHi,
                        gamma: qualityField != nil ? 1 : appState.displayedResultGamma
                    )
                    .displayTransform(display)
                    .frame(width: box.width, height: box.height)
                    .allowsHitTesting(false)
                }
                .overlay { objectOverlays(dims: dims, display: display) }
                .clipped()
                .contentShape(Rectangle())
                .border(Color.primary.opacity(0.08))
                .zoomPan(zoomModel, box: box)

                footer(dims: dims, box: box, orientation: orientation,
                       qualityField: qualityField, effZoom: effZoom, trim: trim)
            }
            .frame(width: box.width, height: box.height)
            // Centred, as Preview centres a photo. Top-pinning was tried
            // first (a review note about the header sitting far from the
            // image) and looked broken on screen: a square pattern in a tall,
            // narrow pane left ~400 pt of dead space below it (measured in a
            // 1470 pt window).
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(appState.displayedResultName)
            .accessibilityIdentifier("result.viewer")
            .modifier(CursorAccessibilityValue(
                model: cursor,
                fallback: mapsScanPositions
                    ? "Selected scan X \(appState.selectedScan.x), Y \(appState.selectedScan.y); \(dims.width) by \(dims.height) pixels"
                    : "\(dims.width) by \(dims.height) pixels"))
            .accessibilityHint(mapsScanPositions
                ? "Use arrow keys to move the selected scan position; Shift moves ten pixels"
                : "Scientific image; scan-position selection is unavailable")
            .zoomPanAccessibilityActions(zoomModel, box: box)
        } else if appState.hasDataset {
            ContentUnavailableView(
                "No Result Yet",
                systemImage: "square.grid.3x3",
                description: Text(Self.pendingInstruction(for: appState.navigation.analysisMode))
            )
        } else {
            ContentUnavailableView(
                "No Dataset Open",
                systemImage: "square.grid.3x3",
                description: Text("Open a 4DSTEM .h5 file to begin")
            )
        }
    }

    /// The scale bar and whichever legend the result calls for, in ONE bottom
    /// row: as independent bottom-leading / bottom-trailing overlays they drew
    /// straight through each other on a tall, narrow map.
    ///
    /// The bar is horizontal on screen and does NOT rotate, so it is computed
    /// against whichever image axis a quarter turn has put along the displayed
    /// horizontal — for a non-square scan that is a different R pixel size and
    /// a different pixel count, so a bar that merely re-rendered at the same
    /// length would be wrong (#17b).
    @ViewBuilder
    private func footer(
        dims: (width: Int, height: Int),
        box: CGSize,
        orientation: RealSpaceDisplayOrientation,
        qualityField: ProductQualityField?,
        effZoom: CGFloat,
        trim: FitOverlays.OriginTrimOverlay?
    ) -> some View {
        let pixel = appState.displayedResultPixelMetadata
        let sampling = ScaleBar.footerSampling(
            row: pixel.row, column: pixel.column, units: pixel.units,
            swapsAxes: orientation.swapsAxes)
        let pixelsAcross = orientation.swapsAxes ? dims.height : dims.width

        PaneFooter {
            if preferences.showScaleBar {
                ScaleBar(
                    unitsPerPoint: sampling.perPixel * Double(pixelsAcross)
                        / Double(box.width) / Double(effZoom),
                    unitLabel: sampling.label)
            }
        } trailing: {
            // Order preserved from the separate overlays this replaced. **At
            // most one of these three ever renders**, and the stack claims no
            // benefit from that: `displayedResultKind` is one String, so it
            // cannot equal "dpc_color" AND contain "ipf_z"; the quality-field
            // colorbar needs `qualityField != nil` where both legends need it
            // nil; and the result colorbar needs `displayedResultImage != nil`,
            // which an RGBA result rules out because `resultImage` and
            // `resultRGBA` are always assigned as an exclusive pair. A VStack
            // rather than a Group only so the trailing slot has one child and
            // the order stays readable.
            VStack(alignment: .trailing, spacing: 6) {
                // Direction legend for the DPC colour wheel. Suppressed while
                // inspecting a quality field — the viewer is then showing a
                // scalar viridis map, not the colour-wheel-encoded result.
                if let trim {
                    OriginTrimLegend(caption: trim.legend)
                }

                if qualityField == nil, appState.displayedResultKind == "dpc_color" {
                    colorWheelLegend
                        .frame(width: Self.colorWheelLegendSize,
                               height: Self.colorWheelLegendSize)
                        .padding(2)
                }

                // Substring, not equality: the kind always carries a scope
                // (`acom_full_ipf_z`, `acom_preview_ipf_z`). Equality matched
                // only the un-suffixed full-scan spelling, so preview and
                // region IPF maps never got their colour key — and the
                // substring also keeps kinds saved before that change working
                // on reopen.
                if qualityField == nil, appState.displayedResultKind.contains("ipf_z") {
                    // The key's corner labels sit directly on scientific image
                    // data, so this plate is legibility, not chrome — the
                    // scale bar and the colorbar carry the same one. Without
                    // it "001 / 111 / 101" renders in the ambient label colour
                    // over an arbitrary orientation map.
                    Group {
                        // A phase's orientation map (#293) is keyed by that phase's symmetry, an ACOM map by the ACOM crystal's.
                        let legend = appState.displayedResultKind == PhaseResultPicture.orientation.productKind
                            ? IPFLegendKind.kind(forLaueClass: appState.displayedProduct?.provenance["orientation_symmetry"].flatMap(LaueClass.init(rawValue:)))
                            : IPFLegendKind.kind(for: appState.acomSession.orientationMap?.symmetry)
                        switch legend {
                        case .hexagonal: HexagonalIPFLegend()
                        case .monoclinic: MonoclinicIPFLegend()
                        case .cubic: CubicIPFLegend()
                        case .other(let laue): FundamentalZoneIPFLegend(laueClass: laue)
                        }
                    }
                    .padding(7)
                    .background(Color.black.opacity(0.48),
                                in: RoundedRectangle(cornerRadius: 4))
                }

                // Categorical maps are keyed by swatches, not a colorbar: their
                // values are labels (a phase, a group), so "0 … 5 group" read
                // as a quantity and sat illegibly over the map.
                if qualityField == nil, appState.displayedResultKind == "phase_map",
                   let map = appState.phaseMapping.map {
                    CategoricalLegend(title: nil, rows: CategoricalLegendRows.phaseMap(map, detail: appState.phaseMapping.runDetail))
                }
                let groupRows = qualityField == nil && appState.displayedResultKind == "diffraction_groups"
                    ? appState.diffractionGroups.result.flatMap { result in
                        appState.resultDisplayedValueRange.map { range in
                            CategoricalLegendRows.groups(
                                count: result.groupCount, colormap: appState.displayedResultColormap,
                                low: range.low, high: range.high, gamma: appState.displayedResultGamma)
                        }
                    } : nil
                if let groupRows {
                    CategoricalLegend(title: "Group", rows: groupRows, compactColumns: 6)
                }

                if let field = qualityField,
                   let range = appState.displayedQualityValueRange {
                    Colorbar(
                        colormap: .viridis,
                        low: range.low,
                        high: range.high,
                        unitLabel: field.units,
                        gamma: 1,
                        marksZero: false,
                        showsMasked: false
                    )
                    .allowsHitTesting(false)   // plain chip: no control behind it
                } else if groupRows == nil, appState.displayedResultImage != nil,
                          let range = appState.resultDisplayedValueRange {
                    // The chip IS the colormap control — click it. (The
                    // quality-field chip above stays plain: its map is fixed
                    // by design.)
                    PaneColormapChip(pane: .result) {
                        Colorbar(
                            colormap: appState.displayedResultColormap,
                            low: range.low,
                            high: range.high,
                            unitLabel: appState.displayedResultValueUnits,
                            gamma: appState.displayedResultGamma,
                            marksZero: appState.displayedResultColormap.isDiverging,
                            showsMasked: appState.displayedResultHasMaskedPixels()
                        )
                    }
                }
            }
        }
    }

    // MARK: Overlays

    /// Hue wheel matching `DPC.colorWheelRGBA` (hue = atan2(cy,cx)/2π + 0.5),
    /// brightness growing with magnitude → dark centre.
    private var colorWheelLegend: some View {
        let stops = (0...12).map { i in
            Gradient.Stop(color: Color(hue: (0.5 + Double(i) / 12)
                                            .truncatingRemainder(dividingBy: 1),
                                       saturation: 1, brightness: 1),
                          location: Double(i) / 12)
        }
        return ZStack {
            Circle().fill(AngularGradient(gradient: Gradient(stops: stops), center: .center))
            Circle().fill(RadialGradient(colors: [.black, .clear],
                                         center: .center, startRadius: 0, endRadius: 27))
            Circle().stroke(Color.white.opacity(0.4), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }

    /// Whole-pane click/drag scrubbing. Mounted only at zoom 1 (#35) — the
    /// gesture a user makes a hundred times a session, unchanged.
    private func selectionLayer(box: CGSize, imgW: Int, imgH: Int) -> some View {
        // Drag (or click) to move the scan position live — the diffraction pane
        // streams the pattern as you go. minimumDistance 0 → a click also works.
        Rectangle()
            .fill(Color.clear)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        // The same mapping the marker handle uses, so a click
                        // and a handle drag can never disagree about which
                        // pixel a point is in.
                        let scan = RealSpacePointerPolicy.scanPosition(
                            at: value.location,
                            imageWidth: imgW, imageHeight: imgH, box: box
                        )
                        appState.scrubTo(x: scan.x, y: scan.y)
                    }
            )
    }

    @ViewBuilder
    private func crosshair(box: CGSize, imgW: Int, imgH: Int) -> some View {
        let center = RealSpacePointerPolicy.markerCenter(
            scan: appState.selectedScan, imageWidth: imgW, imageHeight: imgH, box: box
        )
        // Double-stroke marker so it reads on any colormap / brightness. Zoomed
        // in it is also the *only* way to move the scan position, so it gains a
        // filled centre and a larger target — the same white centre handle
        // vocabulary the aperture overlay uses in the diffraction pane.
        ZStack {
            if isZoomed {
                Circle().fill(Color.white)
                    .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1))
                    .frame(width: 12, height: 12)
            }
            Circle().stroke(Color.black.opacity(0.75), lineWidth: 3.5)
            Circle().stroke(Color.white, lineWidth: 1.5)
        }
        .frame(width: isZoomed ? 20 : 11, height: isZoomed ? 20 : 11)
        .contentShape(Circle())
        .position(x: center.x, y: center.y)
        // Reading the drag in the image container's own named space rather than
        // `.local` — `.local` on a `.position`ed view is that view's own 20pt
        // frame, which would make the mapping below silently wrong.
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.imageSpace))
                .onChanged { value in
                    let scan = RealSpacePointerPolicy.scanPosition(
                        at: value.location,
                        imageWidth: imgW, imageHeight: imgH, box: box
                    )
                    appState.scrubTo(x: scan.x, y: scan.y)
                },
            including: isZoomed ? .all : .none
        )
        .allowsHitTesting(isZoomed)
        .accessibilityLabel("Scan position marker")
        .accessibilityValue("X \(appState.selectedScan.x), Y \(appState.selectedScan.y)")
        .accessibilityHint(
            "Adjust to move horizontally, or use the named actions to move in any direction"
        )
        .modifier(ScanMoveAccessibilityActions())
        .accessibilityIdentifier("result.scanMarkerHandle")
    }

    /// The precipitate objects over the image (Precipitates section › Objects on panes) and the outline of the objects selected in the
    /// table (an overlay, never saved or compared). Pane-sized and outside the scaled layer, so lines and labels stay sharp at any
    /// zoom (#340).
    @ViewBuilder
    private func objectOverlays(dims: (width: Int, height: Int), display: MetalDisplayTransform) -> some View {
        if let glyphs = appState.cachedPrecipitateGlyphSet(), glyphs.width == dims.width, glyphs.height == dims.height {
            let report = appState.precipitateObjectReport
            PrecipitateGlyphOverlay(
                set: glyphs, settings: appState.precipitateOverlay,
                selected: tableSelection.flatMap { $0.sourceID == glyphs.sourceID ? $0.objectIDs : nil } ?? [],
                hover: appState.precipitateHoverID,
                colour: { PrecipitateGlyphOverlay.phaseColour(report: report, label: $0) },
                transform: display)
        }
        if let tableSelection {
            let edges = appState.cachedPrecipitateHighlightOutline(for: tableSelection)
            if !edges.isEmpty {
                objectHighlight(edges, imgW: dims.width, imgH: dims.height, display: display)
                    .allowsHitTesting(false)
            }
        }
    }

    /// The outline of the table-selected objects: a dark halo under a white
    /// line reads on the light and the dark colours of the objects picture.
    private func objectHighlight(_ edges: [PrecipitateHighlight.Edge], imgW: Int, imgH: Int,
                                 display: MetalDisplayTransform) -> some View {
        Canvas { context, _ in
            let sx = display.imageBox.width / CGFloat(imgW), sy = display.imageBox.height / CGFloat(imgH)
            var path = Path()
            for e in edges {
                path.move(to: CGPoint(x: CGFloat(e.x0) * sx, y: CGFloat(e.y0) * sy))
                path.addLine(to: CGPoint(x: CGFloat(e.x1) * sx, y: CGFloat(e.y1) * sy))
            }
            path = path.applying(display.imageToPane)
            context.stroke(path, with: .color(.black.opacity(0.85)), lineWidth: 3)
            context.stroke(path, with: .color(.white), lineWidth: 1)
        }
    }

    /// Rectangle / circle ROI centred on the selected scan position, with a
    /// resize handle. Summed patterns from inside it feed the diffraction pane.
    private func regionOverlay(box: CGSize, imgW: Int, imgH: Int) -> some View {
        let scaleX = box.width / CGFloat(imgW)
        let scaleY = box.height / CGFloat(imgH)
        let radiusScale = (scaleX + scaleY) / 2
        let center = CGPoint(x: (CGFloat(appState.selectedScan.x) + 0.5) * scaleX,
                             y: (CGFloat(appState.selectedScan.y) + 0.5) * scaleY)
        let r = CGFloat(appState.realSpaceRadius) * radiusScale
        return ZStack {
            Group {
                if appState.realSpaceShape == .circle {
                    Circle().stroke(Color.orange, lineWidth: 1.5)
                } else {
                    Rectangle().stroke(Color.orange, lineWidth: 1.5)
                }
            }
            .frame(width: r * 2, height: r * 2)
            .position(center)

            Circle()
                .fill(Color.orange)
                .frame(width: 11, height: 11)
                .position(x: center.x + r,
                          y: appState.realSpaceShape == .circle ? center.y : center.y + r)
                .gesture(
                    DragGesture(coordinateSpace: .local)
                        .onChanged { value in
                            let dx = abs(value.location.x - center.x)
                            let dy = abs(value.location.y - center.y)
                            let newR = appState.realSpaceShape == .circle
                                ? hypot(dx, dy) : max(dx, dy)
                            appState.realSpaceRadius = max(1, Float((newR / radiusScale).rounded()))
                        }
                )
        }
    }

    // MARK: Keyboard

    /// The empty pane names the action that produces ITS result — the old
    /// single string told a pane titled "Bragg vector map" to "adjust the
    /// aperture", which cannot produce one.
    static func pendingInstruction(for mode: AnalysisMode) -> String {
        switch mode {
        case .virtualDetector:
            "Adjust the aperture or pick a detector preset to generate an image"
        case .dpc:
            "Run DPC to map beam deflection across the scan"
        case .disks:
            "Run Detect All Disks to produce the Bragg vector map"
        case .strain:
            "Compute Strain after detecting Bragg disks"
        case .acom:
            "Run ACOM after detecting Bragg disks and choosing a material"
        case .ptychography:
            "Prepare the parallax preview to begin reconstruction"
        case .singleslicePtychography:
            // Review e7: single-slice is its own task — it needs the datacube
            // and calibration, never a parallax stage.
            "Run Reconstruct Object to reconstruct the object and probe from the full datacube"
        case .diffractionGroups:
            "Run Group Patterns to sort scan positions by diffraction similarity"
        case .phaseMapping:
            "Add phases and run Map Phases after detecting Bragg disks"
        }
    }
}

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

// MARK: - Cursor readout

/// The real-space pointer's current sample. A reference, so the pane can hold
/// it without reading it; see `RealSpacePane.cursor`.
@Observable
final class CursorSampleModel {
    var sample: ProductSample?
}

/// The pointer readout: the only view (besides the accessibility
/// value) that re-evaluates when the pointer moves.
private struct CursorReadout: View {
    let model: CursorSampleModel

    var body: some View {
        if let sample = model.sample {
            Text(sample.accessibilityText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .accessibilityIdentifier("result.cursorReadout")
        }
    }
}

/// VoiceOver value of the viewer: the sample under the pointer, else the
/// pane's static description. A modifier so the read happens here, not in the
/// pane's body.
private struct CursorAccessibilityValue: ViewModifier {
    let model: CursorSampleModel
    let fallback: String

    func body(content: Content) -> some View {
        content.accessibilityValue(model.sample?.accessibilityText ?? fallback)
    }
}

// MARK: - Diffraction cursor readout

/// The diffraction pointer's current sample: a reference, so the pane can hold it without reading it (as `CursorSampleModel`
/// for the real-space pane). `pixel` is the pointer's last pixel, kept so a new pattern under a resting pointer can be re-read;
/// it is not observed.
@Observable
final class DiffractionCursorModel {
    var sample: DiffractionPointerReadout.Sample?
    @ObservationIgnored var pixel: DiffractionPointerReadout.Pixel?

    func clear() {
        pixel = nil
        if sample != nil { sample = nil }
    }

    /// Re-reads the resting pointer's pixel against `basis` — a new Q scale (or origin, or mrad mode) under a pointer that has not
    /// moved must not leave the old q on screen. Nothing when no pointer is on the pattern.
    func refresh(pattern: DiffractionPattern, basis: DiffractionPointerReadout.Basis?) {
        guard let pixel else { return }
        sample = basis.flatMap { DiffractionPointerReadout.sample(at: pixel, in: pattern, basis: $0) }
    }
}

/// The header's pointer readout: the longest of its variants that fits the gap it is laid over, nothing when none does. The only
/// view (besides the accessibility value) that re-evaluates when the pointer moves.
private struct DiffractionCursorReadout: View {
    let model: DiffractionCursorModel

    var body: some View {
        if let sample = model.sample {
            let lines = sample.lines()
            ViewThatFits(in: .horizontal) {
                chip(lines.full)
                chip(lines.short)
                chip(lines.minimal)
                EmptyView()
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityLabel(sample.spoken())
            .accessibilityIdentifier("pattern.cursorReadout")
        }
    }

    private func chip(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
    }
}

/// VoiceOver value of the diffraction pane: the pixel under the pointer, else the pane's static description. A modifier so the
/// read happens here, not in the pane's body.
private struct DiffractionCursorAccessibilityValue: ViewModifier {
    let model: DiffractionCursorModel
    let fallback: String

    func body(content: Content) -> some View {
        content.accessibilityValue(model.sample?.spoken() ?? fallback)
    }
}
