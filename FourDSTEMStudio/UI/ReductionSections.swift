//
//  ReductionSections.swift
//  Role: the pieces the load configurator and the preprocessing sheet share —
//        the three preview panes (drag to crop, click to pick a pattern), the
//        diffraction-binning section and the size rows both sheets open with.
//        They were `LoadConfigurator`'s own; extracted, not copied, so the two
//        sheets cannot drift apart (X3, 2026-10-01). Wording, identifiers and
//        every number are unchanged.
//

import ShellLayout
import SwiftUI
import ShellMetal
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

// MARK: - The preview panes

/// The preview panes of a `PendingLoad`: scan, max pattern, one real pattern.
struct ReductionPreviewPanes: View {
    let pending: PendingLoad

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Before the choices are made: a scan taken as a square may need another shape, a stopped one a crop.
            if let note = pending.source.openingNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("configurator.openingNote")
            }
            previews
        }
    }

    /// All three panes draw pixels `PendingLoad` normalised when the data
    /// landed — `MetalImageView`'s contract. `realSpace` holds the *sum* of
    /// every detector pixel at a scan position (10⁴–10⁸ on a real cube) and
    /// the fragment shader
    /// clamps to [0,1], so raw values collapse to the top LUT entry and both
    /// panes render one flat colour. The diffraction panes are log-normalised
    /// for the same reason the rest of the app logs a max-DP: linear, it is
    /// the central beam and nothing else.
    @ViewBuilder
    private var previews: some View {
        if let preview = pending.preview,
           let realSpace = pending.realSpaceDisplay,
           let maxDP = pending.maxDPDisplay {
            VStack(alignment: .leading, spacing: 8) {
                Text(preview.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("configurator.previewSummary")

                // One closure for BOTH detector panes: they set the same crop,
                // and two hand-written copies of the drag→crop conversion is
                // how the two panes end up drawing the same rectangle while
                // setting different ones.
                let setDetectorCrop: (DragRectangle) -> Void = { rectangle in
                    pending.configuration.detectorCrop = LoadConfiguration.detectorCrop(
                        from: rectangle, source: pending.source
                    )
                }

                HStack(alignment: .top, spacing: 16) {
                    cropPane(
                        title: "Scan — real space",
                        subtitle: "Drag to crop · click to pick a pattern",
                        image: realSpace,
                        colormap: .gray,
                        identifier: "configurator.scanCrop",
                        crop: pending.configuration.scanCrop,
                        cropSpaceWidth: pending.source.rx,
                        cropSpaceHeight: pending.source.ry,
                        pick: ScanPickAccessibility(
                            value: ScanPickStepping.spokenValue(position: pending.singleDPPosition)
                                + ". " + ScanCropEdgeStepping.spokenValue(pending.configuration.scanCrop),
                            x: ScanPickStepping.sampledIndex(source: pending.singleDPPosition?.rx ?? 0,
                                                             stride: preview.strideX, count: realSpace.width),
                            y: ScanPickStepping.sampledIndex(source: pending.singleDPPosition?.ry ?? 0,
                                                             stride: preview.strideY, count: realSpace.height),
                            width: realSpace.width, height: realSpace.height),
                        cropEdit: ScanCropEdit(
                            crop: pending.configuration.scanCrop,
                            source: pending.source,
                            strideY: preview.strideY, strideX: preview.strideX,
                            commit: { pending.configuration.scanCrop = $0 }),
                        onTap: { imageX, imageY in
                            // The preview owns its own stride, so IT does the
                            // sampled-grid → source conversion — the view
                            // hand-rolling the multiplication is the F1.10
                            // defect class.
                            let position = preview.sourcePosition(
                                forSampledX: Int(imageX), sampledY: Int(imageY)
                            )
                            pending.fetchSingleDP(ry: position.ry, rx: position.rx)
                        }
                    ) { rectangle in
                        pending.configuration.scanCrop = LoadConfiguration.scanCrop(
                            from: rectangle,
                            strideY: preview.strideY, strideX: preview.strideX,
                            source: pending.source
                        )
                    }

                    cropPane(
                        title: "Diffraction — max",
                        subtitle: "Sets which detector pixels load",
                        image: maxDP,
                        colormap: .viridis,
                        identifier: "configurator.detectorCrop",
                        crop: pending.configuration.detectorCrop,
                        cropSpaceWidth: pending.source.qx,
                        cropSpaceHeight: pending.source.qy,
                        onDrag: setDetectorCrop
                    )

                    // One REAL pattern beside the max. Same crop binding as
                    // the max pane — both draw the same detector rectangle,
                    // and a drag on either sets it.
                    if let singleDP = pending.singleDPDisplay {
                        cropPane(
                            title: "Diffraction — single position",
                            subtitle: singlePatternCaption,
                            image: singleDP,
                            colormap: .viridis,
                            identifier: "configurator.singleDP",
                            crop: pending.configuration.detectorCrop,
                            cropSpaceWidth: pending.source.qx,
                            cropSpaceHeight: pending.source.qy,
                            onDrag: setDetectorCrop
                        )
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Diffraction — single position")
                                .font(.callout.weight(.medium))
                            Text(singlePatternCaption)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Group {
                            if let failure = pending.singleDPFailure {
                                Text("Could not load this pattern: \(failure)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .frame(
                                    minHeight: LayoutPolicy.imagePaneMinimum,
                                    maxHeight: LayoutPolicy.thumbnailMaximumHeight
                                )
                                .accessibilityIdentifier("configurator.singleDPPlaceholder")
                        }
                    }
                }

                // Scoped per pane on purpose: the sampling caveat is TRUE for
                // the strided panes and FALSE for the single-position pane,
                // which shows the recorded pattern exactly — a blanket "all
                // images are samples" would teach the user to distrust the one
                // pane that is exact (invariant I4 works because the label is
                // accurate, not merely present).
                Text("Real-space and max previews are sampled. The single-position pattern is exact.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            let reason = pending.previewFailure.map { " (\($0))" } ?? ""
            Text("No preview available for this dataset.\(reason) The sizes below are still exact.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The single-DP pane's caption: names the position the pattern came from,
    /// because an unlabelled "some pattern" invites comparing it with the wrong
    /// scan position and filing the difference as a bug.
    private var singlePatternCaption: String {
        if let position = pending.singleDPPosition {
            return "Pattern at scan (\(position.ry), \(position.rx)) — click the scan preview to change"
        }
        return "Click the scan preview to pick a position"
    }

    /// One draggable preview. The rectangle is reported in the image's own
    /// pixel coordinates; converting those to a crop is `LoadConfiguration`'s
    /// job, and the two conversions differ — the real-space preview is on the
    /// sampled grid and the diffraction preview is not.
    ///
    /// `onTap`, when given, receives a plain click in the same image-pixel
    /// coordinates. A click below `DragGesture`'s minimum distance never starts
    /// a drag, so the two gestures do not compete.
    private func cropPane(
        title: String,
        subtitle: String,
        image: PendingLoad.DisplayImage,
        colormap: ColormapKind,
        identifier: String,
        crop: AxisCrop?,
        cropSpaceWidth: Int,
        cropSpaceHeight: Int,
        pick: ScanPickAccessibility? = nil,
        cropEdit: ScanCropEdit? = nil,
        onTap: ((Double, Double) -> Void)? = nil,
        onDrag: @escaping (DragRectangle) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout.weight(.medium))
            Text(subtitle).font(.caption2).foregroundStyle(.secondary)
            GeometryReader { geometry in
                // LETTERBOX, do not stretch. The display shader maps the image
                // to normalized view UVs, so handing it the full pane draws
                // e.g. an 84x100 scan into a 270x227 box — a circular
                // diffraction disk renders elliptical and, worse, a user
                // dragging a visually SQUARE box gets a non-square crop: a
                // 100x98pt drag on sim_Au produces `63 x 45`, 54% of width by
                // 63% of height (measured 2026-08-27) even though the crop
                // arithmetic itself is correct.
                //
                // Sizing the ZStack to `box` also fixes the gestures for free —
                // tap and drag then work in the box's own coordinate space, so
                // no letterbox offset has to be subtracted anywhere.
                let box = LayoutPolicy.fitted(
                    in: geometry.size,
                    aspect: CGFloat(image.width) / CGFloat(max(image.height, 1))
                )
                ZStack(alignment: .topLeading) {
                    MetalImageView(
                        pixels: image.pixels,
                        width: image.width, height: image.height,
                        // The version was computed once, when the pixels were
                        // produced (`PendingLoad.DisplayImage`) — value- and
                        // dimension-dependent, and O(1) here, so a drag tick
                        // costs no per-frame hashing.
                        contentVersion: image.version,
                        colormap: colormap
                    )
                    .frame(width: box.width, height: box.height)
                    .background(Color.black)

                    if let crop {
                        // Drawn from the CROP, not from the drag — so what is
                        // outlined is what will actually load, including the
                        // clamping and the bin trim the crop went through.
                        let scaleX = box.width / CGFloat(max(cropSpaceWidth, 1))
                        let scaleY = box.height / CGFloat(max(cropSpaceHeight, 1))
                        Rectangle()
                            .fill(Color.accentColor.opacity(0.12))
                            .overlay(Rectangle().stroke(Color.accentColor, lineWidth: 2))
                            .frame(
                                width: CGFloat(crop.width) * scaleX,
                                height: CGFloat(crop.height) * scaleY
                            )
                            .offset(
                                x: CGFloat(crop.xOffset) * scaleX,
                                y: CGFloat(crop.yOffset) * scaleY
                            )
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: box.width, height: box.height)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
                .onTapGesture { location in
                    guard let onTap, box.width > 0, box.height > 0 else { return }
                    onTap(Double(location.x) * Double(image.width) / Double(box.width),
                          Double(location.y) * Double(image.height) / Double(box.height))
                }
                .gesture(
                    // 8pt, not 2: with a tap gesture on the same pane, a click
                    // whose cursor drifts a few points during the press must
                    // stay a CLICK — at 2pt it became a drag, silently setting
                    // a one-preview-pixel crop while the pattern pick appeared
                    // to do nothing. 8pt is still far below any deliberate
                    // crop drag.
                    DragGesture(minimumDistance: 8)
                        .onChanged { value in
                            onDrag(rectangle(from: value, in: box,
                                             width: image.width, height: image.height))
                        }
                )
                // Centre the letterboxed box in the pane it no longer fills.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            // Science: a preview below this stops being an image; above the cap
            // it stops leaving room for the arithmetic underneath.
            .frame(
                minHeight: LayoutPolicy.imagePaneMinimum,
                maxHeight: LayoutPolicy.thumbnailMaximumHeight
            )
            // Picking a pattern is otherwise click-only. For VoiceOver and the
            // keyboard the preview becomes a labelled element with two
            // steppers on the same `onTap` path; nothing is drawn.
            .modifier(ScanPickAccessibilityModifier(title: title, pick: pick, onTap: onTap, cropEdit: cropEdit))
            .accessibilityIdentifier(identifier)
        }
    }

    /// Convert a drag in view points to the image's pixel coordinates.
    ///
    /// Clamping to the image happens in `LoadConfiguration`, not here — a drag
    /// that leaves the view is a normal gesture and the model already treats
    /// "past the edge" as "to the edge".
    private func rectangle(
        from value: DragGesture.Value, in size: CGSize, width: Int, height: Int
    ) -> DragRectangle {
        guard size.width > 0, size.height > 0 else {
            return DragRectangle(startX: 0, startY: 0, endX: 0, endY: 0)
        }
        let scaleX = Double(width) / Double(size.width)
        let scaleY = Double(height) / Double(size.height)
        return DragRectangle(
            startX: Double(value.startLocation.x) * scaleX,
            startY: Double(value.startLocation.y) * scaleY,
            endX: Double(value.location.x) * scaleX,
            endY: Double(value.location.y) * scaleY
        )
    }

}

// MARK: - Bin factor

/// "Diffraction binning": the bin factor and what it does to counts and edges.
struct ReductionBinSection: View {
    let pending: PendingLoad

    var body: some View {
        Section("Diffraction binning") {
            // Crop and bin trade against DIFFERENT things; both mirror
            // py4DSTEM (crop_data_diffraction / bin_data_diffraction).
            Text("Crop limits angular range. Binning keeps the range but coarsens disk positions.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker("Bin factor", selection: Binding(
                get: { pending.configuration.detectorBin },
                set: { pending.configuration.detectorBin = $0 }
            )) {
                Text("None").tag(1)
                ForEach(LoadSpecification.availableBinFactors, id: \.self) { factor in
                    Text("\(factor)x").tag(factor)
                }
            }
            .accessibilityIdentifier("configurator.binFactor")
            if pending.configuration.detectorBin > 1 {
                // The intensity consequence, before the load rather than after.
                Text("Counts become \(pending.configuration.detectorBin * pending.configuration.detectorBin)x larger; reciprocal pixels become \(pending.configuration.detectorBin)x coarser. Recheck absolute thresholds.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let edge = pending.discardedEdge {
                Text("Trims \(edge.rows) row(s) and \(edge.columns) column(s) from the bottom/right edge.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("configurator.edgeTrim")
            }
        }
    }

}

// MARK: - What it costs

/// The size rows both sheets open with: what is stored, and what it would be
/// whole. Callers add their own rows under it (the configurator its load
/// selection and memory switch, the preprocessing sheet its output).
struct ReductionSizeRows: View {
    let pending: PendingLoad

    var body: some View {
        // Axis-labelled in the inspector's own convention, so this is not
        // a third ordering variant.
        ReductionSizeRow("Scan (Rx × Ry)", "\(pending.source.rx) × \(pending.source.ry)")
        ReductionSizeRow("Detector (Qx × Qy)", "\(pending.source.qx) × \(pending.source.qy)")
        if let fileBytes = pending.fileByteCount {
            ReductionSizeRow("File on disk", displayByteString(fileBytes))
        }
        ReductionSizeRow("Whole cube (\(pending.fullExtentHeldTypeName))", displayByteString(pending.fullExtentHeldByteCount))
    }
}

struct ReductionSizeRow: View {
    private let label: String
    private let value: String

    init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        LabeledContent(label) {
            Text(value).monospacedDigit()
        }
    }
}

/// The picked scan position of the real-space preview, in the PREVIEW's
/// sampled grid (what `onTap` takes), with the grid's size — the state the
/// accessibility steppers read and move. Plain values; the view builds one
/// per body pass from `PendingLoad`.
struct ScanPickAccessibility {
    let value: String
    let x: Int
    let y: Int
    let width: Int
    let height: Int
}

enum ScanPickStepping {
    /// A source scan coordinate as an index on the preview's sampled grid:
    /// the inverse of `DatasetPreview.sourcePosition` (which multiplies by
    /// the stride), clamped into the grid so a position past the last sample
    /// (the scan size is not always a multiple of the stride) still lands on a
    /// valid stepper value.
    static func sampledIndex(source: Int, stride: Int, count: Int) -> Int {
        max(0, min(max(count - 1, 0), source / max(stride, 1)))
    }

    /// What VoiceOver hears as the preview's value: the picked position, without the visible caption's "click the scan preview"
    /// clause (a VoiceOver user cannot click; the two steppers beside it are the way to change it).
    static func spokenValue(position: (ry: Int, rx: Int)?) -> String {
        guard let position else { return "No pattern picked" }
        return "Pattern at scan (\(position.ry), \(position.rx))"
    }

    /// The steppers' spoken names carry the pane they belong to, so each is understood on its own.
    static func stepperLabel(axis: String) -> String { "\(axis), real-space preview" }
}

/// The scan crop as VoiceOver edits it: the same binding the drag commits.
/// `crop` is what the pane draws; `commit` writes `PendingLoad.configuration`.
struct ScanCropEdit {
    let crop: AxisCrop?
    let source: DatasetDescriptor
    let strideY: Int
    let strideX: Int
    let commit: (AxisCrop?) -> Void
}

/// One edge of the scan crop moved by one step, through the drag's own model
/// call — `LoadConfiguration.scanCrop` — so the clamp to the scan, the
/// "covers everything is no crop" rule and the nil for full extent are the
/// drag's, not a second copy. The step is 1/20 of the scan dimension, at
/// least one scan position; an edge never closes below one preview sample
/// (`stride` scan positions), the smallest selection a drag can make.
enum ScanCropEdgeStepping {
    enum Move: CaseIterable {
        case topDown, topUp, bottomDown, bottomUp, leftRight, leftLeft, rightRight, rightLeft

        var name: String {
            switch self {
            case .topDown: "Crop: move top edge down"
            case .topUp: "Crop: move top edge up"
            case .bottomDown: "Crop: move bottom edge down"
            case .bottomUp: "Crop: move bottom edge up"
            case .leftRight: "Crop: move left edge right"
            case .leftLeft: "Crop: move left edge left"
            case .rightRight: "Crop: move right edge right"
            case .rightLeft: "Crop: move right edge left"
            }
        }
    }

    /// `crop` with one edge moved. nil means the whole scan, as the drag reports it.
    static func moved(_ crop: AxisCrop?, move: Move, source: DatasetDescriptor,
                      strideY: Int, strideX: Int) -> AxisCrop? {
        let ry = source.ry, rx = source.rx
        guard ry > 0, rx > 0 else { return nil }
        let current = crop ?? AxisCrop(yOffset: 0, xOffset: 0, height: ry, width: rx)
        let minY = min(max(1, strideY), ry), minX = min(max(1, strideX), rx)
        let stepY = max(1, ry / 20), stepX = max(1, rx / 20)
        var y0 = current.yOffset, y1 = current.yOffset + current.height
        var x0 = current.xOffset, x1 = current.xOffset + current.width
        // Each edge only ever moves in the direction named: a crop already past
        // a limit (a sub-stride sliver at the scan's edge) stays where it is.
        switch move {
        case .topDown: y0 = max(y0, min(y0 + stepY, y1 - minY))
        case .topUp: y0 = min(y0, max(y0 - stepY, 0))
        case .bottomDown: y1 = max(y1, min(y1 + stepY, ry))
        case .bottomUp: y1 = min(y1, max(y1 - stepY, y0 + minY))
        case .leftRight: x0 = max(x0, min(x0 + stepX, x1 - minX))
        case .leftLeft: x0 = min(x0, max(x0 - stepX, 0))
        case .rightRight: x1 = max(x1, min(x1 + stepX, rx))
        case .rightLeft: x1 = min(x1, max(x1 - stepX, x0 + minX))
        }
        // Source coordinates, so the stride is 1: the rectangle's last pixel is `y1 - 1`.
        return LoadConfiguration.scanCrop(
            from: DragRectangle(startX: Double(x0), startY: Double(y0),
                                endX: Double(x1 - 1), endY: Double(y1 - 1)),
            strideY: 1, strideX: 1, source: source
        )
    }

    /// The crop as VoiceOver speaks it, in source scan positions (inclusive).
    static func spokenValue(_ crop: AxisCrop?) -> String {
        guard let crop else { return "Crop: whole scan" }
        return "Crop x \(crop.xOffset)–\(crop.xOffset + crop.width - 1), y \(crop.yOffset)–\(crop.yOffset + crop.height - 1)"
    }
}

/// Label, value and "Scan X / Scan Y" steppers for the real-space preview.
/// Each step calls the pane's own `onTap` with the new sampled position — the
/// click path — so the stride conversion stays `DatasetPreview`'s. A step
/// issues one pattern fetch; `PendingLoad.fetchSingleDP` cancels the fetch it
/// supersedes, so holding a stepper key issues no pile of reads and needs no
/// debounce of its own.
private struct ScanPickAccessibilityModifier: ViewModifier {
    let title: String
    let pick: ScanPickAccessibility?
    let onTap: ((Double, Double) -> Void)?
    let cropEdit: ScanCropEdit?

    func body(content: Content) -> some View {
        if let pick, let onTap {
            // The representation replaces the element's own accessibility, so the title and the picked position ride on the
            // representation's container (`.contain`: the two steppers stay its children, adjustable) and in the steppers' names.
            content
                .accessibilityRepresentation {
                    VStack {
                        Stepper(ScanPickStepping.stepperLabel(axis: "Scan X"), value: Binding(
                            get: { pick.x },
                            set: { onTap(Double($0), Double(pick.y)) }),
                                in: 0...max(0, pick.width - 1))
                        Stepper(ScanPickStepping.stepperLabel(axis: "Scan Y"), value: Binding(
                            get: { pick.y },
                            set: { onTap(Double(pick.x), Double($0)) }),
                                in: 0...max(0, pick.height - 1))
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(title)
                    .accessibilityValue(pick.value)
                    // The crop's keyboard and VoiceOver route: one action per edge and direction, each
                    // through the drag's own commit. Nothing is drawn.
                    .accessibilityActions {
                        if let cropEdit {
                            ForEach(ScanCropEdgeStepping.Move.allCases, id: \.self) { move in
                                Button(move.name) {
                                    cropEdit.commit(ScanCropEdgeStepping.moved(
                                        cropEdit.crop, move: move, source: cropEdit.source,
                                        strideY: cropEdit.strideY, strideX: cropEdit.strideX))
                                }
                            }
                            Button("Reset scan crop") { cropEdit.commit(nil) }
                        }
                    }
                }
        } else {
            content
        }
    }
}
