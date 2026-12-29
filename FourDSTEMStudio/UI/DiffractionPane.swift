//
//  DiffractionPane.swift
//  The diffraction pane: the live pattern with its header, overlays, scan navigator and footer.
//

import ShellControls
import ShellLayout
import ShellMetal
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DiffractoCore
import DiffractoOrientation
import DSTEMCore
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
/// `LayoutPolicy.fitted(in:aspect:)`, the image and every control that is dragged
/// in ONE transformed container so SwiftUI maps hit-testing through the transform
/// (the detector's handles stay pixel-accurate at any zoom), the marks that are only
/// drawn in screen points over it (`PatternPlacement`), and a `PaneFooter`
/// carrying the scale bar. The colorbar chip and the key of the marks stand under the
/// picture where the pane has the room (`PatternGround`), else on it.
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
    /// The height of everything the key of the marks can say in this task (`longestKey`); nil until the first layout has measured it.
    @State private var keyHeight: CGFloat?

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
            // Fit verification: read once for the overlay and its key.
            let fit = appState.fitOverlays
            // Each of these is computed on read (geometry is rebuilt), so they
            // are read ONCE per body and shared by the overlay and its key.
            let fitMarks = FitMarks(
                task: fit.enabled && fit.isAvailable ? fit.analysis : nil,
                strain: fit.strain, template: fit.template, originPoint: fit.originPoint, ellipse: fit.ellipse,
                originFlagged: CalibrationReadinessReport.originIsFlagged(
                    calibration: appState.calibrationSession.calibration, provenance: appState.calibrationSession.provenance))
            let placement = PatternPlacement(
                patternWidth: qx, patternHeight: qy, box: box, zoom: zp.drawZoom, offset: zp.effectiveOffset)
            let ground = PatternGround.under(box, in: size, keyHeight: keyHeight ?? PatternKeyRows.oneRow)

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

                    // Hand-clicked disk centres (Disks mode, "label" toggle on): the click, in the zoomed layer; the crosses are marks.
                    if labelActive {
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
                .overlay { marks(fitMarks, placement: placement).allowsHitTesting(false) }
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

                // Calibrated q-space scale bar (px fallback), zoom-aware, and,
                // where the pane has no room under the picture, the colour
                // bar — one bottom row so they cannot collide on a narrow pane.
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
                    // One view in one place of the tree, on the picture or under it: as two, its open popover closed when it changed sides.
                    intensityBar
                        .frame(width: ground.bar ? box.width : nil, height: ground.bar ? PatternGround.colorbarHeight : nil, alignment: .topLeading)
                        .frame(width: ground.bar ? 0 : nil, height: ground.bar ? 0 : nil, alignment: .bottomTrailing)
                        .offset(ground.barFromFooter)
                }

                // The pane's zoom and, where there is no room under the picture, the key of the marks: at the top-leading corner and
                // OUTSIDE the zoomed, clipped layer: drawn in image space the key was scaled and clipped away when zoomed (P7b). The
                // diffraction pane has nothing else in this corner (the scale bar and colorbar are at the bottom; the SCAN navigator,
                // when shown, is at the opposite, top-trailing corner).
                VStack(alignment: .leading, spacing: 6) {
                    PictureZoomBadge(
                        zoom: zp.effectiveZoom,
                        hint: "Drag to pan; double-click, or View \u{203A} Zoom to Fit, to see the whole pattern.")
                        .accessibilityIdentifier("pattern.zoomBadge")
                    if !ground.key { key(fitMarks, placement: placement, onPicture: true) }
                }
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(width: box.width, height: box.height)
            // Centred, as Preview centres a photo. Top-pinning was tried
            // first (a review note about the header sitting far from the
            // image) and looked broken on screen: a square pattern in a tall,
            // narrow pane left ~400 pt of dead space below it (measured in a
            // 1470 pt window).
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                if ground.key {
                    VStack(alignment: .leading, spacing: PatternGround.between) { key(fitMarks, placement: placement, onPicture: false) }
                        .frame(width: box.width, alignment: .leading)
                        .padding(.top, (size.height + box.height) / 2 + ground.keyFromPicture)
                }
            }
            .background(alignment: .top) { measuredKey(fitMarks, placement: placement) }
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

    // MARK: Marks and their key

    /// What the fit overlay draws, read once per body.
    private struct FitMarks {
        /// The task whose fit the overlay is on for, also at a position the fit did not reach; nil while it is off or there is no fit.
        let task: FitOverlayPresentation.Analysis?
        let strain: FitOverlays.StrainOverlay?
        let template: FitOverlays.TemplateOverlay?
        let originPoint: (x: Float, y: Float)?
        let ellipse: [FitOverlays.Marker]
        let originFlagged: Bool

        /// The measured disks are drawn with the model that has disks to compare them with.
        var comparesDisks: Bool { strain != nil || template != nil }
        var isEmpty: Bool { !comparesDisks && originPoint == nil && ellipse.isEmpty }
    }

    /// Every mark that is only drawn, in screen points over the zoomed pattern.
    @ViewBuilder
    private func marks(_ fit: FitMarks, placement: PatternPlacement) -> some View {
        // Phase mapping: which phase claimed each detected disk here.
        if claimedDisksAvailable, showClaimedDisks {
            PhaseClaimLayer(placement: placement, part: .rings)
        }

        // The annulus Fit Ellipse samples, around the centre the fit takes (the aperture's), while its section is open.
        if EllipseFitAnnulus.isShown(
            workspace: appState.navigation.workspaceArea, sectionIsOpen: ellipseSectionIsOpen,
            inspectorIsVisible: appState.navigation.panels.inspectorIsVisible),
           let annulus = EllipseFitAnnulus.metrics(
            centerX: appState.aperture.centerX, centerY: appState.aperture.centerY,
            inner: appState.calibrationSession.ellipseFitInnerRadius,
            outer: appState.calibrationSession.ellipseFitOuterRadius,
            patternWidth: placement.patternWidth, patternHeight: placement.patternHeight, box: placement.box) {
            EllipseFitAnnulusOverlay(
                metrics: annulus, placement: placement,
                spoken: EllipseFitAnnulus.spoken(
                    centerX: appState.aperture.centerX, centerY: appState.aperture.centerY,
                    inner: appState.calibrationSession.ellipseFitInnerRadius,
                    outer: appState.calibrationSession.ellipseFitOuterRadius))
        }

        // Fit verification: measured disks against the fitted model
        // (strain lattice / ACOM template / origin + ellipse).
        if !fit.isEmpty {
            PatternFitOverlay(
                strain: fit.strain, template: fit.template, originPoint: fit.originPoint, ellipse: fit.ellipse,
                measuredPeaks: fit.comparesDisks ? appState.fitOverlays.storedPeaksAtSelection : [],
                probeRadius: appState.probeKernel?.probeRadius,
                placement: placement, originFlagged: fit.originFlagged)
        }

        // Detected Bragg disks for the current pattern, and the hand-clicked
        // disk centres (Disks mode only — labelling is one scan position at a
        // time).
        if appState.navigation.analysisMode == .disks {
            if !appState.currentPeaks.isEmpty {
                DetectedDisksOverlay(
                    peaks: appState.currentPeaks, probeRadius: appState.probeKernel?.probeRadius, placement: placement)
            }
            if appState.diskCentreLabels.labelling || !labelledCentres.isEmpty {
                DiskLabelOverlay(centres: labelledCentres, placement: placement)
            }
        }
    }

    private var labelledCentres: [DiskCentreLabelStore.Centre] {
        appState.diskCentreLabels.centres(ry: appState.selectedScan.y, rx: appState.selectedScan.x)
    }

    /// Everything the key can say in this task, whatever the scan position, unseen, for its height at the picture's width
    /// (`PatternGround.under`). In the two blocks `key` draws, one under the other: together in one they took fewer rows than on screen.
    private func measuredKey(_ fit: FitMarks, placement: PatternPlacement) -> some View {
        let ringed = isRinged(placement), marks = longestKeys(fit, ringed: ringed)
        return VStack(alignment: .leading, spacing: PatternGround.between) {
            if !marks.isEmpty {
                // One over the other: the tallest of them.
                ZStack { ForEach(Array(marks.enumerated()), id: \.offset) { _, entries in PatternKey(entries: entries, onPicture: false) } }
            }
            if claimedDisksAvailable, showClaimedDisks, let map = appState.phaseMapping.map {
                PatternKey(entries: PhaseClaimKey.longest(phaseNames: map.phaseNames, matrixPhaseIndex: map.matrixPhaseIndex, ringed: ringed),
                           onPicture: false)
            }
        }
        .hidden()
        .frame(width: placement.box.width, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { keyHeight = $0 }
    }

    private func isRinged(_ placement: PatternPlacement) -> Bool {
        PatternMarks.ring(placement.radius(appState.probeKernel?.probeRadius)) != nil
    }

    /// The first block of the key at its longest: of the task's fit, and of the calibration, which Prepare draws where no fit stands.
    private func longestKeys(_ fit: FitMarks, ringed: Bool) -> [[PatternKeyEntry]] {
        let disks = appState.navigation.analysisMode == .disks ? PatternKeyEntry.disks(detected: true, ringed: ringed, labels: true) : []
        let calibration = PatternFitOverlay.key(
            strain: nil, template: nil, originPoint: fit.originPoint, ellipse: fit.ellipse, originFlagged: fit.originFlagged, ringed: ringed)
        return [PatternFitOverlay.longestKey(fit.task, ringed: ringed), calibration].map { $0 + disks }.filter { !$0.isEmpty }
    }

    /// What the marks on the pattern stand for; nothing while there are none.
    @ViewBuilder
    private func key(_ fit: FitMarks, placement: PatternPlacement, onPicture: Bool) -> some View {
        let ringed = isRinged(placement)
        let entries = PatternFitOverlay.key(
            strain: fit.strain, template: fit.template, originPoint: fit.originPoint, ellipse: fit.ellipse,
            originFlagged: fit.originFlagged, ringed: ringed)
            + (appState.navigation.analysisMode == .disks
                ? PatternKeyEntry.disks(detected: !appState.currentPeaks.isEmpty, ringed: ringed, labels: !labelledCentres.isEmpty) : [])
        if !entries.isEmpty { PatternKey(entries: entries, onPicture: onPicture) }
        if claimedDisksAvailable, showClaimedDisks {
            PhaseClaimLayer(placement: placement, part: .key(onPicture: onPicture))
        }
    }

    /// The colours of the pattern with their numbers.
    @ViewBuilder
    private var intensityBar: some View {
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

    private var logScaleLabel: String { appState.patternIntensityLabel }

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
