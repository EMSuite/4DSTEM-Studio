//
//  RealSpacePane.swift
//  The result pane: its state, body and header. What it draws in the image area is in `RealSpacePane+Content.swift`.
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

    @Environment(AppState.self) var appState
    /// "Show scale bar" (session S21, `Session/AppPreferences.swift`).
    @Environment(AppPreferences.self) var preferences
    /// The object table's selection (nil where no app scene provides it).
    @Environment(PrecipitateTableSelection.self) var tableSelection: PrecipitateTableSelection?
    /// The pane's zoom, a reference so View > Zoom can act on it (`ZoomCommands`); `zp` is its state.
    @State var zoomModel = PaneZoomModel()
    var zp: ZoomPan { zoomModel.state }
    /// The pointer's sample lives in a reference holder that THIS view never
    /// reads: a hover tick writes it, and only `CursorReadout` and
    /// `CursorAccessibilityValue` (which read it) re-evaluate. As `@State`
    /// value it re-ran the whole pane body — overlays, caches, legend — on
    /// every pointer move (review 2026-10-07, F1).
    @State var cursor = CursorSampleModel()

    /// Name of the image+overlay container's coordinate space. The scan-marker
    /// handle reads its drag here rather than in `.local`, which for a
    /// `.position`ed view is that view's own frame, not the image's.
    static let imageSpace = "realSpaceImage"

    /// The DPC colour wheel is scientific drawing, and a legend that is not
    /// round is not this legend — so it takes a size, as the pane's other
    /// scientific overlays do. Same size as the view this replaces.
    static let colorWheelLegendSize: CGFloat = 54

    /// Zoomed in means pan owns a plain drag and the marker owns its handle
    /// (backlog #35). See `RealSpacePointerPolicy` for why zooming *out* is
    /// deliberately still the scrub mode.
    var isZoomed: Bool {
        RealSpacePointerPolicy.mode(zoom: zp.effectiveZoom) == .panAndGrab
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
    var resultSize: (width: Int, height: Int)? {
        if let field = appState.displayedQualityField {
            return (field.image.width, field.image.height)
        }
        if let rgba = appState.displayedResultRGBA { return (rgba.width, rgba.height) }
        if let image = appState.displayedResultImage { return (image.width, image.height) }
        return nil
    }

    /// The origin trim's mask when it is this scan's and Prepare is judging it
    /// (`FitOverlayPresentation.originTrim` decides; the pane only draws).
    func originTrim(matching dims: (width: Int, height: Int))
        -> FitOverlays.OriginTrimOverlay? {
        // `appState.originTrimOverlay` is `fitOverlays.originTrim`, remembered
        // against the origin mask instead of re-walked on every body.
        guard let trim = appState.originTrimOverlay,
              trim.width == dims.width, trim.height == dims.height else { return nil }
        return trim
    }

    var mapsScanPositions: Bool {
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
    var orientation: RealSpaceDisplayOrientation {
        appState.effectiveRealSpaceDisplayOrientation
    }

    var mirrored: Bool { appState.effectiveRealSpaceDisplayMirrored }

    // MARK: Header

    /// Single-line on purpose: a wrapping title or cursor readout changes the
    /// header's height, which moves the image. What yields when the row is
    /// short: the gap, then a strain map's long badge, then a long title. The
    /// value under the pointer stands whole.
    ///
    /// Two layouts, the first that fits wins (`PaneSplit` residual (a)): the
    /// full row, or — below the ~420 pt its `.fixedSize()` controls need —
    /// title, badges, cursor readout and one overflow menu holding the
    /// quality toggle and the view orientation. Neither layout announces a
    /// minimum width upward (the constraint-loop rule).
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

    private var compactHeader: some View {
        HStack {
            title
            statusBadge
            staleBadge
            zoomModeBadge
            Spacer(minLength: 8).layoutPriority(-2)
            cursorReadout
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

    private var fullHeader: some View {
        HStack {
            title
            statusBadge
            staleBadge
            qualityToggle
            orientationControl
            zoomModeBadge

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
            cursorReadout
        }
    }

    /// Persistent, coloured badge naming the displayed result's interpretation
    /// status — or, while a quality field is being inspected, a neutral badge
    /// naming that field instead of relabeling the scientific result.
    @ViewBuilder
    private var statusBadge: some View {
        if let field = appState.displayedQualityField {
            badge(text: "quality · \(field.name) (\(field.units))", color: .gray)
                .help("Interpretation status of the displayed result")
                .accessibilityLabel("Inspecting quality field \(field.name), units \(field.units)")
                .accessibilityIdentifier("result.statusBadge")
        } else if let status = appState.displayedProduct?.quantitativeStatus, let text = appState.displayedStatusBadgeText {
            let note = appState.displayedStatusNote
            // The strain notes make it long: in a narrow pane it cuts off, and its tooltip has all.
            let notes = appState.strainBadgeNotes
            Text(text)
                .font(.caption.weight(.semibold))
                .foregroundStyle(appState.displayedResultOutOfDate == nil ? statusColor(status) : .orange)
                .lineLimit(1)
                .fixedSize(horizontal: notes.isEmpty, vertical: false)
                .layoutPriority(notes.isEmpty ? 0 : -1)   // sharing the row evenly, it cut "Strain · ε_xx" under the pointer
                .help([text, note ?? "Interpretation status of the displayed result"].joined(separator: "\n"))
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
}
