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
    /// reads: a hover tick writes it, and only `ResultPaneSecondLine` and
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
        VStack(spacing: 0) {
            header
            GeometryReader { geometry in
                content(in: geometry.size)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding([.horizontal, .bottom], 8)   // none on top: the header's 44 points hold it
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

    /// The title line (`ResultPaneHeader`): what the picture is and how far it can be trusted, over the value under the pointer.
    private var header: some View {
        @Bindable var appState = appState
        @Bindable var resultPresentation = appState.resultPresentation
        let product = appState.displayedProduct
        return ResultPaneHeader(
            title: appState.resultPaneTitle, status: status, marks: marks,
            size: resultSize.map { ResultPaneHeader.PixelSize(width: $0.width, height: $0.height) },
            units: product?.valueUnits ?? "",   // the readout's, also while a quality field is shown
            showsDetectorAxes: product?.domain == .detector,
            offersQualityField: product?.qualityFields.isEmpty == false,
            offersOrientation: product?.domain == .scan,
            inspectsQualityField: $resultPresentation.inspectQualityField,
            orientation: $appState.realSpaceDisplayOrientation, mirrored: $appState.realSpaceDisplayMirrored,
            cursor: cursor)
    }

    /// The displayed result's interpretation status, or, while a quality field is being inspected, that field's name instead of a
    /// new label for the scientific result.
    private var status: ResultPaneHeader.Status? {
        guard let product = appState.displayedProduct else { return nil }
        let status = product.quantitativeStatus
        let words = appState.displayedStatusBadgeText ?? ""
        let fieldWords = product.qualityFields.first.map { "quality · \($0.name) (\($0.units))" }
        if let field = appState.displayedQualityField, let fieldWords {
            return ResultPaneHeader.Status(
                words: fieldWords, otherWords: words, short: "Quality field", symbol: "magnifyingglass.circle", color: .gray,
                detail: "The quality field paired with the result is shown, not the result itself.",
                spoken: "Inspecting quality field \(field.name), units \(field.units)")
        }
        let note = appState.displayedStatusNote
        let outOfDate = appState.displayedResultOutOfDate != nil   // says more than the status it was measured with (#576)
        return ResultPaneHeader.Status(
            words: words, otherWords: fieldWords, short: outOfDate ? AppState.outOfDateWords : status.rawValue.capitalized,
            symbol: outOfDate ? Self.outOfDateSymbol : Self.symbol(of: status, hasNotes: !appState.strainBadgeNotes.isEmpty),
            color: outOfDate ? .orange : Self.color(of: status),
            detail: note ?? "Interpretation status of the displayed result",
            spoken: "Interpretation status: \(words)" + (note.map { ". " + $0 } ?? ""))
    }

    /// The symbol the settings use for a map that no longer stands on what is in force.
    static let outOfDateSymbol = "clock.arrow.circlepath"

    /// One shape for each status, so the symbol says it without its colour; a quantitative map with a note has a shape of its own.
    static func symbol(of status: ProductQuantitativeStatus, hasNotes: Bool) -> String {
        switch status {
        case .quantitative: hasNotes ? "exclamationmark.circle" : "checkmark.circle"
        case .relative: "arrow.up.arrow.down.circle"
        case .exploratory: "exclamationmark.triangle"
        case .categorical: "square.grid.2x2"
        }
    }

    private static func color(of status: ProductQuantitativeStatus) -> Color {
        switch status {
        case .quantitative: .green
        case .relative: .blue
        case .exploratory: .orange
        case .categorical: .purple
        }
    }

    private var marks: [ResultPaneHeader.Mark] {
        var marks: [ResultPaneHeader.Mark] = []
        // The displayed Bragg-vector map was produced by settings the Bragg panel no longer holds (backlog #34). The same flag
        // gates strain and ACOM, but the result pane said nothing, so a map left over from an earlier run read as the current one.
        if appState.navigation.analysisMode == .disks,
           appState.diskDetectionSettingsAreStale,
           appState.displayedResultKind == "bragg_vector_map" {
            marks.append(.init(kind: .earlierSettings, words: ResultPaneHeader.Mark.earlierSettingsWords,
                               detail: "This map was produced by the previous detection settings. "
                                   + "Run Detect All Disks again to bring it up to date.",
                               spoken: "Stale: this map was produced by earlier detection settings"))
        }
        // Zooming in changes who owns a drag (#35), and a mode nobody can see is just confusing: the pane says which one it is
        // in, and how to leave.
        if isZoomed, mapsScanPositions {
            marks.append(.init(kind: .panZoom, words: "Pan ×" + String(format: "%.1f", locale: .autoupdatingCurrent, zp.effectiveZoom),
                               detail: "Zoomed in: drag to pan, drag the white marker to move the "
                                   + "scan position, double-click to reset. At 1× a click "
                                   + "anywhere moves the scan position.",
                               spoken: "Zoomed to \(String(format: "%.1f", locale: .autoupdatingCurrent, zp.effectiveZoom)) times; "
                                   + "dragging pans, and the scan position moves by its marker handle"))
        } else if let text = ZoomPan.badgeText(zoom: zp.effectiveZoom),
                  let spoken = ZoomPan.badgeSpoken(zoom: zp.effectiveZoom) {
            // Zoomed out, or a result with no scan marker to explain: only the zoom (View > Zoom changes it with no gesture).
            marks.append(.init(kind: .zoom, words: text,
                               detail: "\(spoken). Drag to pan; double-click, or View \u{203A} Zoom to Fit, to see the whole image.",
                               spoken: spoken))
        }
        return marks
    }
}
