//
//  RealSpacePane+Content.swift
//  The result pane's image area: the image or the empty state, the selection and region, object outlines, and the footer.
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

extension RealSpacePane {

    // MARK: Content

    @ViewBuilder
    func content(in size: CGSize) -> some View {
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
            let shownColormap = qualityField != nil ? ColormapKind.viridis : appState.displayedResultColormap
            // The image's place in the pane: the shader's, and that of the overlays drawn at screen size.
            let display = MetalDisplayTransform(
                paneSize: box, imageBox: imageBox, zoom: effZoom, offset: zp.effectiveOffset,
                rotationDegrees: orientation.degrees, mirrored: mirrored)

            let keysAt = MapKeysPlacement(pane: size, picture: box, keys: keysRoom.size)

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
                        crosshair(box: imageBox, imgW: dims.width, imgH: dims.height, zoom: effZoom,
                                  ink: inGray(qualityField) ? MarkInk.measure.color : .white)
                    }

                    // Region of interest for virtual diffraction (sum patterns).
                    if mapsScanPositions, appState.realSpaceShape != .point,
                       appState.realSpaceROIIsRelevant {
                        regionOverlay(box: imageBox, imgW: dims.width, imgH: dims.height, zoom: effZoom)
                            .frame(width: imageBox.width, height: imageBox.height)
                    }

                    // Positions the origin fit's robust trim excluded (S23):
                    // a wash in the shared container, so it follows zoom,
                    // rotation and mirroring with the image it marks.
                    if let trim {
                        OriginTrimWash(overlay: trim, colormap: shownColormap)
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
                        colormap: shownColormap,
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

                zoomModeBadge
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                // The bar and the keys stand in the pane's free strip where it holds them, so they do not cover the map. They are one view
                // in one place of the tree wherever they stand: as two, the bar's open popover closed when they changed sides.
                footer(dims: dims, box: box, orientation: orientation, effZoom: effZoom) {
                    let over = keysAt.place == .over
                    measuredKeys(qualityField: qualityField, trim: trim, under: keysAt.place == .under)
                        .fixedSize()
                        .frame(width: over ? nil : 0, height: over ? nil : 0, alignment: .bottomTrailing)
                        .offset(keysAt.fromFooter)
                }
            }
            .frame(width: box.width, height: box.height)
            .offset(keysAt.picture)
            // Centred, as Preview centres a photo. Top-pinning was tried
            // first (a review note about the header sitting far from the
            // image) and looked broken on screen: a square pattern in a tall,
            // narrow pane left ~400 pt of dead space below it (measured in a
            // 1470 pt window).
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(ResultWords.name(appState.displayedResultName))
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
        effZoom: CGFloat,
        @ViewBuilder keys: () -> some View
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
            keys()
        }
    }

    /// The keys with their size read back: `MapKeysPlacement` needs it to find them a place.
    private func measuredKeys(qualityField: ProductQualityField?, trim: FitOverlays.OriginTrimOverlay?, under: Bool) -> some View {
        // Only a bar's numbers change under a person's hand; a legend is as large as it is, for each result anew.
        let hasBar = appState.displayedResultImage != nil && appState.displayedResultKind != "diffraction_groups"
        let subject = [appState.displayedResultKind, qualityField?.name ?? "", trim?.legend ?? "",
                       hasBar ? "" : String(appState.displayedResultVersion)].joined(separator: "|")
        return keys(qualityField: qualityField, trim: trim, under: under)
            .onGeometryChange(for: MapKeysRoom.Reading.self) { MapKeysRoom.Reading(subject: subject, size: $0.size) } action: { keysRoom.take($0) }
    }

    /// How many points lie beyond the bar's ends. The line keeps its place while none does: the map stays where it is when a contrast
    /// handle leaves the first point out.
    @ViewBuilder
    private var beyondLine: some View {
        if appState.resultMayHaveValuesBeyond {
            Text(ResultLook.longestBeyondText)
                .pictureLabelPlate()
                .hidden()
                .overlay(alignment: .trailing) {
                    if let beyond = appState.resultBeyondWindowText {
                        Text(beyond)
                            .fixedSize()
                            .pictureLabelPlate()
                            .help("The bar's ends stand for every value beyond them. Click the bar for the whole range.")
                            .accessibilityIdentifier("result.beyondWindow")
                    }
                }
        }
    }

    /// What the map's colours mean: a legend, or the colour bar, which is the button that opens the colour choice.
    private func keys(qualityField: ProductQualityField?, trim: FitOverlays.OriginTrimOverlay?, under: Bool) -> some View {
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
                    OriginTrimLegend(caption: trim.legend, colormap: qualityField != nil ? .viridis : appState.displayedResultColormap)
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
                    .picturePlate()
                }

                // Categorical maps are keyed by swatches, not a colorbar: their
                // values are labels (a phase, a group), so "0 … 5 group" read
                // as a quantity and sat illegibly over the map.
                if qualityField == nil, appState.displayedResultKind == "phase_map",
                   let map = appState.phaseMapping.map {
                    CategoricalLegend(title: nil, rows: phaseKey.rows(phases: map.phaseNames, version: appState.displayedResultVersion) {
                        CategoricalLegendRows.phaseMap(map, detail: appState.phaseMapping.runDetail)
                    })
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
                        unitLabel: ResultWords.unit(field.units),
                        gamma: 1,
                        marksZero: false,
                        showsMasked: false
                    )
                    .allowsHitTesting(false)   // plain chip: no control behind it
                } else if groupRows == nil, appState.displayedResultImage != nil,
                          let range = appState.resultDisplayedValueRange {
                    // Its empty place is on the side away from the map.
                    if !under { beyondLine }
                    // The chip IS the colormap control — click it. (The
                    // quality-field chip above stays plain: its map is fixed
                    // by design.)
                    PaneColormapChip(pane: .result) {
                        Colorbar(
                            colormap: appState.displayedResultColormap,
                            low: range.low,
                            high: range.high,
                            unitLabel: ResultWords.unit(appState.displayedResultValueUnits),
                            gamma: appState.displayedResultGamma,
                            marksZero: appState.displayedResultColormap.isDiverging,
                            showsMasked: appState.displayedResultHasMaskedPixels()
                        )
                    }
                    if under { beyondLine }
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
    private func crosshair(box: CGSize, imgW: Int, imgH: Int, zoom: CGFloat, ink: Color) -> some View {
        let center = RealSpacePointerPolicy.markerCenter(
            scan: appState.selectedScan, imageWidth: imgW, imageHeight: imgH, box: box
        )
        // The suite's cross for a place that is read, with a free middle, so the position under it stays in sight: yellow on a gray image,
        // white on a map of many colours. Zoomed in it is also the *only* way to move the scan position, so it gains a ring to take hold
        // of. Sizes are screen points at every zoom: this layer is scaled, so they are divided by it.
        let handle = isZoomed
        let side: CGFloat = 32 / max(zoom, 1)
        PointCross(reach: handle ? 14 : 9, ring: handle ? 7 : nil, zoom: zoom)
            .strokedOnPicture(ink, zoom: zoom)
            .frame(width: side, height: side)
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

    /// Whether the image on screen is drawn in gray, where a yellow mark stands out; on a map of many colours yellow is one of them.
    private func inGray(_ qualityField: ProductQualityField?) -> Bool {
        qualityField == nil && appState.displayedResultRGBA == nil && appState.displayedResultColormap == .gray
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
            context.strokeOnPicture(path, with: .white, width: 1)
        }
    }

    /// Rectangle / circle ROI centred on the selected scan position, with a
    /// resize handle. Summed patterns from inside it feed the diffraction pane.
    private func regionOverlay(box: CGSize, imgW: Int, imgH: Int, zoom: CGFloat) -> some View {
        let scaleX = box.width / CGFloat(imgW)
        let scaleY = box.height / CGFloat(imgH)
        let radiusScale = (scaleX + scaleY) / 2
        let center = CGPoint(x: (CGFloat(appState.selectedScan.x) + 0.5) * scaleX,
                             y: (CGFloat(appState.selectedScan.y) + 0.5) * scaleY)
        let r = CGFloat(appState.realSpaceRadius) * radiusScale
        return ZStack {
            Group {
                if appState.realSpaceShape == .circle {
                    Circle().strokedOnPicture(MarkInk.region.color, zoom: zoom)
                } else {
                    Rectangle().strokedOnPicture(MarkInk.region.color, zoom: zoom)
                }
            }
            .frame(width: r * 2, height: r * 2)
            .position(center)

            Circle()
                .fill(MarkInk.region.color)
                .overlay(Circle().stroke(Color.black.opacity(PictureLook.edgeOpacity), lineWidth: PictureLook.onScreen(PictureLook.edge, zoom: zoom)))
                .frame(width: 11 / max(zoom, 1), height: 11 / max(zoom, 1))
                // Twice its size to the pointer, at every zoom.
                .contentShape(Circle().inset(by: -5.5 / max(zoom, 1)))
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

/// `drawPoint`'s cross as a shape, its middle free: the layer it stands in is scaled with the image, where a canvas would blur. `ring` is
/// what a pointer takes hold of. Lengths are screen points at every zoom.
private nonisolated struct PointCross: Shape {
    let reach: CGFloat
    let ring: CGFloat?
    let zoom: CGFloat

    func path(in rect: CGRect) -> Path {
        let scale = 1 / max(zoom, 1), near = (ring ?? 3.2) * scale, far = reach * scale
        var path = Path()
        for (x, y) in [(1, 0), (-1, 0), (0, 1), (0, -1)] as [(CGFloat, CGFloat)] {
            path.move(to: CGPoint(x: rect.midX + x * near, y: rect.midY + y * near))
            path.addLine(to: CGPoint(x: rect.midX + x * far, y: rect.midY + y * far))
        }
        if ring != nil { path.addEllipse(in: CGRect(x: rect.midX - near, y: rect.midY - near, width: 2 * near, height: 2 * near)) }
        return path
    }
}

/// The phase map's key, worked out once for each result: its counts read every position of the map several times, and the pane's body runs at
/// every step of a zoom. A plain reference, so filling it draws nothing again.
@MainActor
final class PhaseKeyRows {
    private var held: (version: Int, phases: [String], rows: [CategoricalLegendRow])?

    func rows(phases: [String], version: Int, make: () -> [CategoricalLegendRow]) -> [CategoricalLegendRow] {
        if let held, held.version == version, held.phases == phases { return held.rows }
        let rows = make()
        held = (version, phases, rows)
        return rows
    }
}
