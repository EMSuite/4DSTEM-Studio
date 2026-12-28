//
//  ResultExport.swift
//  Exports a person starts: the result and the diffraction pattern as images (drawn exactly as displayed: colormap, log scale,
//  contrast window), the scientific bundle and the calibrated data cube.
//

import AppKit
import DiffractoOrientation
import ShellLayout
import UniformTypeIdentifiers
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import CuboPhase
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    /// Export the open dataset's current view as a calibrated, optionally
    /// cropped / thinned / Q-binned py4DSTEM DataCube, to a destination the
    /// "Preprocess Raw Data…" sheet already chose.
    /// Publication is atomic and the source dataset is never opened for write.
    func exportCalibratedDataCube(
        options: CalibratedDataCubeExportOptions, to url: URL,
        progress: @escaping @MainActor (Double) -> Void,
        finish: @escaping @MainActor (DataCubeWriteOutcome) -> Void
    ) {
        // The export reads through the loaded view, so the reader is never
        // handed a shape without its position in the file. A reduced view
        // exports since v2 S10 — the view's patterns and the session's
        // (view-frame) calibration are in the same frame by construction, and
        // the writer refuses the mismatches it can detect; see
        // `writeCalibratedDataCube`.
        guard let descriptor, let view = datasetSession.loadView,
              let source = currentDataSourceForExport() else {
            finish(.failed("No 4D dataset is open."))
            return
        }
        let snapshot = sessionPixelCalibration(descriptor: descriptor)
        // The recipe travels with the exported file, re-expressed in the
        // exported file's OWN detector frame (v2 S10) — a further export bin
        // re-references it exactly the way the promote replay does, through
        // the one shared role table. One unmappable step drops the whole
        // recipe (a recipe replays a coherent pipeline or nothing — S5), and
        // the summary says what was left out and why rather than the
        // attribute going silently missing.
        //
        // THE FRAME GUARD FIRST (S10 Gate B finding 1): `mapForExport`
        // assumes the record is CURRENT-VIEW-frame, and the session record's
        // frame can legitimately differ — a promoted session keeps its
        // rehearsal-frame recipe (`promoteToFullExtent`'s re-adopt), and a
        // sidecar restore adopts the SIDECAR'S frame, which a reconfigure
        // can put out of step with the opened view. Mapping either through
        // the current view's bin would stamp positions in a frame the file
        // is not in — fabricated provenance. Equality against the live
        // view's frame is exact: a recipe recorded in this session on this
        // view always matches (recordReplayStep uses the same derivation),
        // and everything else refuses by name. Composing across three
        // frames is real math for a session that wants it; recorded in
        // docs/open-items.md, not improvised here.
        //
        // A thinned scan moves no detector-frame number (like a scan crop), so
        // the recipe goes as it is. A cropped detector moves positions by the
        // crop's offset before the bin, which the export transform applies in
        // the writer's own order (crop, then bin).
        let (mappedRecipe, recipeOmission) = ReplayRecordFrameMap.exportableRecipe(
            record: replay.recordForSaving,
            recordedFrame: replay.parameterFrame,
            currentSpecification: loadedView.specification,
            exportBin: options.qBin,
            cropXOffset: options.qCropX?.lowerBound ?? 0,
            cropYOffset: options.qCropY?.lowerBound ?? 0,
            exportedWidth: (options.qCropX?.count ?? view.descriptor.qx) / max(options.qBin, 1),
            exportedHeight: (options.qCropY?.count ?? view.descriptor.qy) / max(options.qBin, 1)
        )
        runDataCubeWrite(
            DataCubeWriteRequest(
                source: source, view: view, calibration: snapshot,
                // The session's voltage (a file's own or a manual entry; PixelCalibration holds none), so the
                // reopened file is not "Not set".
                acceleratingVoltageKV: calibrationSession.acceleratingVoltage, options: options,
                destination: url, sourceFileName: descriptor.fileName,
                recipe: mappedRecipe, recipeOmission: recipeOmission, recordsRun: true
            ),
            progress: progress, finish: finish
        )
    }

    /// The exported result figure at `scale` pixels per point, before any panel: the product as displayed, the scale bar burned
    /// in, the title, caption and colorbar (a categorical map: its legend) around it. The panel-free half of `exportResultImage`, so a test reads its pixels.
    func resultExportImage(scale: Int) throws -> (image: CGImage, product: DisplayedProduct) {
        let raster = try resultExportRaster()
        let withScale = Self.burnScaleBar(on: raster.image,
                                          unitsPerDataPixel: raster.sampling,
                                          unitLabel: raster.unit, pixelScale: scale)
        let figure = Self.publicationFigure(
            image: withScale, title: ResultWords.name(displayedResultName),
            caption: publicationCaption,
            valueRange: resultDisplayedValueRange,
            valueUnits: ResultWords.unit(displayedResultValueUnits), colormap: displayedResultColormap,
            masksNoData: raster.masksNoData, gamma: displayedResultGamma, beyond: resultValuesBeyond,
            pixelScale: scale, legend: resultFigureLegend(for: raster.product)
        )
        return (figure, raster.product)
    }

    /// The legend a categorical result's figure carries instead of a colorbar: the pane's own rows (`CategoricalLegendRows`), for the
    /// two maps the pane keys by swatches. Nil for every other result, and for a map whose pixels are not those of the run in
    /// hand (reopened from a session file, which keeps no phase list): another run's names would be a wrong key.
    func resultFigureLegend(for product: DisplayedProduct) -> FigureLegend? {
        switch product.payload {
        case .rgba(let image):
            guard product.kind == "phase_map", let map = phaseMapping.map,
                  PhaseMapPresentation.image(map).rgba == image.rgba else { return nil }
            return FigureLegend(title: nil, rows: CategoricalLegendRows.phaseMap(map, detail: phaseMapping.runDetail))
        case .scalar(let image):
            guard product.kind == "diffraction_groups", let result = diffractionGroups.result,
                  DiffractionEmbedding.groupMap(result).pixels == image.pixels,
                  let range = resultDisplayedValueRange else { return nil }
            return FigureLegend(title: "Group", rows: CategoricalLegendRows.groups(
                count: result.groupCount, colormap: displayedResultColormap,
                low: range.low, high: range.high, gamma: displayedResultGamma))
        }
    }

    /// Export the current real-space result (virtual image / DPC / strain /
    /// ACOM map) as a PNG, rendered as displayed, with the scale bar burned in,
    /// at the image size the preferences name (1x, 2x, 3x).
    func exportResultImage() {
        let scale = preferences.exportScale.pixelScale
        let made: (image: CGImage, product: DisplayedProduct)
        do { made = try resultExportImage(scale: scale) } catch { present(error); return }
        // The FULL provenance record travels in the PNG metadata beside the
        // burned caption (v2 S7): everything the figure renders, plus the
        // persistence provenance the caption can only excerpt.
        Self.savePNG(
            made.image, suggestedName: exportBaseName + "_result.png", state: self,
            properties: Self.pngProperties(
                title: displayedResultName,
                record: exportedImageProvenanceRecord(),
                pixelScale: scale
            ),
            producing: made.product,
            message: Self.exportPanelMessage(subject: displayedResultName, width: made.image.width, height: made.image.height, scale: scale)
        )
    }

    /// The machine-readable half of the exported figure's provenance (v2 S7).
    /// Internal so the tests can pin its content without a save panel.
    func exportedImageProvenanceRecord() -> [String: Any] {
        let pixel = displayedResultPixelMetadata
        var record: [String: Any] = [
            "title": displayedResultName,
            "caption": publicationCaption,
            "value_units": displayedResultValueUnits,
            "provenance": pixel.provenance,
            "load_specification":
                loadedView.specification.provenanceSummary ?? "whole file",
        ]
        if let row = pixel.row { record["pixel_size_row"] = row }
        if let column = pixel.column { record["pixel_size_column"] = column }
        if let units = pixel.units { record["pixel_units"] = units }
        if let file = descriptor?.fileName { record["source_file"] = file }
        // Finite values only: `JSONSerialization` rejects NaN/inf outright,
        // and one degenerate range value would silently drop the ENTIRE
        // metadata record from the file (Gate B, 2026-08-25). A missing
        // range key is honest; a missing record is not.
        if let range = resultDisplayedValueRange,
           range.low.isFinite, range.high.isFinite {
            record["display_range_low"] = range.low
            record["display_range_high"] = range.high
        }
        if !realSpaceDisplayIsDefault {
            for (key, value) in realSpaceDisplayProvenance {
                record[key] = value
            }
        }
        // NO origin-fit keys. This record covers EVERY displayed product,
        // including ones no origin was involved in, and it is built at export
        // time — so v2 S13's version stamped a residual and an excluded
        // fraction onto virtual images and CBED patterns alike, describing
        // whatever calibration happened to be loaded when Save was pressed
        // (Gate B, 2026-08-28). The owner's §6a disclosure is carried where it
        // can be true: on screen, and on the strain bundle, which snapshots it
        // at compute time.
        return record
    }

    var publicationCaption: String {   // internal: ColormapAndCaptionTests reads it
        guard let product = displayedProduct else { return currentResultValueUnits }
        var parts = [
            product.domain.rawValue + " space",
            product.quantitativeStatus.rawValue,
        ]
        if let step = product.sampling.column ?? product.sampling.row {
            parts.append(String(format: "%.5g %@/px", step, product.sampling.units.map { CalibrationUnitConversion.displayLabel($0) } ?? "px"))
        }
        // strain_frame and qr_rotation_deg: a strain figure must name the
        // frame ON ITS FACE — the caption is the one carrier that survives a
        // screenshot (v2 S8).
        for key in ["source_product", "basis_mode", "matching_backend", "reference_mode",
                    "strain_frame", "dpc_frame", "qr_rotation_deg",
                    // `origin_reference` and `origin_fit_positions_used_fraction`
                    // were here in v2 S13's version. They come from
                    // `product.provenance`, so for the strain bundle they are
                    // now the compute-time snapshot and would be safe — but the
                    // caption is BURNT INTO THE PIXELS, and it is drawn for
                    // every product, most of which carry no such snapshot. A
                    // claim that cannot be corrected afterwards is the last
                    // place to put one that might be wrong (Gate B, 2026-08-28).
                    ] {
            if let value = product.provenance[key] { parts.append("\(key)=\(value)") }
        }
        // The colours at the bar's two ends also stand for every value beyond them.
        if !showsACOMRegionReference, let beyond = ResultLook.beyondText(resultPresentation.shareBeyondWindow) {
            parts.append(beyond + " the colour bar")
        }
        // Only when it is not the default: a figure that HAS been reoriented
        // must say so on its face, and one that has not should not carry noise.
        if !realSpaceDisplayIsDefault {
            for key in ["display_rotation_deg", "display_flip"] {
                if let value = realSpaceDisplayProvenance[key] {
                    parts.append("\(key)=\(value)")
                }
            }
        }
        return parts.joined(separator: " · ")
    }

    /// Quarter-turn + mirror on an RGBA8 buffer.
    ///
    /// Deliberately done in pixel indices rather than with a `CGContext`
    /// transform: the context's y-axis points the opposite way to the view's,
    /// so the sign of the rotation there is easy to get backwards and hard to
    /// see in a review. Here the mapping is stated directly and pinned by
    /// `ResultOrientationTests`.
    ///
    /// Matches SwiftUI's `rotationEffect`, which turns **clockwise** for a
    /// positive angle, so source `(x, y)` lands at `(h-1-y, x)` for 90°. The
    /// mirror is applied after the rotation, in display space, exactly as the
    /// viewer composes them.
    static func orientedRGBA(
        _ bytes: [UInt8], width: Int, height: Int,
        orientation: RealSpaceDisplayOrientation, mirrored: Bool
    ) -> (bytes: [UInt8], width: Int, height: Int) {
        guard width > 0, height > 0, bytes.count >= width * height * 4 else {
            return (bytes, width, height)
        }
        if orientation == .identity && !mirrored { return (bytes, width, height) }

        let outWidth = orientation.swapsAxes ? height : width
        let outHeight = orientation.swapsAxes ? width : height
        var out = [UInt8](repeating: 0, count: outWidth * outHeight * 4)

        for y in 0..<height {
            for x in 0..<width {
                var dx: Int
                var dy: Int
                switch orientation {
                case .identity: (dx, dy) = (x, y)
                case .quarterTurn: (dx, dy) = (height - 1 - y, x)
                case .halfTurn: (dx, dy) = (width - 1 - x, height - 1 - y)
                case .threeQuarterTurn: (dx, dy) = (y, width - 1 - x)
                }
                if mirrored { dx = outWidth - 1 - dx }
                let source = (y * width + x) * 4
                let destination = (dy * outWidth + dx) * 4
                out[destination] = bytes[source]
                out[destination + 1] = bytes[source + 1]
                out[destination + 2] = bytes[source + 2]
                out[destination + 3] = bytes[source + 3]
            }
        }
        return (out, outWidth, outHeight)
    }

    /// Export all coherent quantitative fields for the active strain or ACOM
    /// result. Raw Euler angles are radians; validity is explicit; no missing
    /// field is synthesized from display colors.
    func exportScientificBundle() {
        guard let descriptor, let maps = scientificBundleMaps() else {
            present(SimpleError("Compute a strain or orientation map before exporting a scientific bundle."))
            return
        }
        let panel = NSSavePanel()
        panel.title = "Export Scientific EMD Bundle"
        panel.allowedContentTypes = [UTType(filenameExtension: "h5") ?? .data]
        panel.nameFieldStringValue = exportBaseName + "_scientific_bundle.h5"
        guard panel.runModal() == .OK, let url = panel.url else {
            statusText = "Scientific bundle export cancelled"
            return
        }
        // The rename publish replaces the destination: never the source, its derived sidecar, or the sidecar this
        // session actually uses (review 2026-10-02 b5/e1; the Export Data… guard, plus a relocated sidecar).
        let refusal = BraggVectorEMDWriter.exportDestinationRefusal(url, sourcePath: descriptor.filePath)
            ?? (BraggVectorEMDWriter.isSameFile(url, sessionSidecar.location(for: descriptor))
                ? "Choose a different file: the session file is never replaced by an export." : nil)
        if let refusal {
            present(SimpleError(refusal))
            return
        }
        let calibration = sessionPixelCalibration(descriptor: descriptor)
        let token = beginCancellableOperation(
            "Scientific bundle", status: "Writing coherent EMD fields…",
            totalUnits: maps.count
        )
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.finishCancellableOperation(token) }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try BraggVectorEMDWriter.writeScientificBundle(
                        maps: maps, calibration: calibration, to: url,
                        sourcePath: descriptor.filePath, cancellation: token
                    )
                }.value
                guard self.isCurrentOperation(token) else { return }
                let omitted = self.scientificBundleOmissions(in: maps)
                self.recordExportRun(format: "emd_scientific_bundle", fileName: url.lastPathComponent,
                                     productKind: maps.first?.kind)   // lineage sink (ADR 047)
                self.statusText = omitted.isEmpty
                    ? "Exported \(maps.count) coherent fields → \(url.lastPathComponent)"
                    : "Exported \(maps.count) coherent fields → \(url.lastPathComponent) "
                        + "· omitted \(omitted.joined(separator: ", ")) "
                        + "(different scan shape — rerun it at full scan to include it)"
            } catch BraggVectorEMDWriter.WriterError.cancelled {
                self.statusText = "Scientific bundle export cancelled"
            } catch {
                self.present(error)
            }
        }
    }

    func scientificBundleMaps() -> [ScalarResultMap]? {
        let sampling = (calibrationSession.calibration.rPixelSize, calibrationSession.calibration.rPixelUnits)
        var bundle: [ScalarResultMap] = []
        if let map = strain.map {
            // The tensor components are exported in the presentation frame —
            // exactly what the screen shows — with the frame and the applied
            // rotation named in provenance (v2 S8). Diagnostics (residual,
            // validity) are frame-free and come from the base map.
            let presented = map.presented(in: strainPresentationFrame)
            // The bundle stays in scan-index order — a quantitative field must
            // stay addressable by (Rx, Ry) — but it records the orientation the
            // user was viewing, so a figure made from this bundle can be
            // reconciled with one exported from the app (#17b).
            var provenance = [
                "bundle": "strain", "display_domain": "scan",
                "reference_positions": String(map.referencePositionCount),
                "indexed_fraction": String(map.indexedFraction),
                "basis_mode": map.diagnostics.automaticBasis ? "consensus" : "manual",
                "display_orientation_applied": "false",
            ]
            provenance.merge(strainFrameProvenance) { current, _ in current }
            // The snapshot taken when the map was computed, NOT the live
            // calibration — see `StrainProduct.originProvenance`. // Gate B
            provenance.merge(strain.originProvenance) { current, _ in current }
            // The weighting DEVIATION from py4DSTEM, carried outward rather
            // than living only in a source comment (S11, 2026-08-28).
            // `LatticeStrain.fitIntensityOnce` (CuboKit) minimizes Σ w·r² where py4DSTEM's
            // `fit_lattice_vectors` minimizes Σ w²·r²; measured effect on
            // sim_Au is ~5e-3 median per strain component against a ~2e-4
            // agreement floor when the estimators are matched — 25× the floor
            // and comparable to real strain signals, so a reader comparing this
            // bundle against py4DSTEM numbers has to be told.
            provenance["strain_weighting"] = "w_r2"
            provenance["strain_weighting_py4dstem"] = "w2_r2"
            provenance.merge(realSpaceDisplayProvenance) { current, _ in current }
            let verdict = quantitativeVerdict(for: "strain", units: "strain")
            provenance["quantitative_status"] = verdict.status.rawValue
            provenance.merge(verdict.reasonProvenance) { current, _ in current }
            func field(_ kind: String, _ name: String, _ units: String,
                       _ pixels: [Float]) -> ScalarResultMap {
                ScalarResultMap(
                    width: map.width, height: map.height, pixels: pixels,
                    kind: kind, displayName: name, valueUnits: units,
                    pixelSizeRow: sampling.0, pixelSizeColumn: sampling.0,
                    pixelUnits: sampling.1, provenance: provenance
                )
            }
            let masked: ([Float]) -> [Float] = { values in
                values.indices.map { map.mask[$0] ? values[$0] : Float.nan }
            }
            bundle += [
                field("strain_exx", "Strain ε_xx", "strain", masked(presented.exx)),
                field("strain_eyy", "Strain ε_yy", "strain", masked(presented.eyy)),
                field("strain_exy", "Strain ε_xy", "strain", masked(presented.exy)),
                field("strain_theta", "Lattice rotation θ", "rad", masked(presented.theta)),
                field("strain_validity", "Strain validity", "boolean", map.mask.map { $0 ? 1 : 0 }),
                field("strain_fit_residual", "Local fit residual", "detector_px",
                      masked(map.localResidualPixels)),
            ]
        }
        if let map = acomSession.orientationMap, let semantics = acomSession.lastRunSemantics {
            let valid = map.results.map { $0.templateIndex >= 0 }
            var provenance = semantics.provenance
            let verdict = semantics.productVerdict(for: "orientation_bundle")
            provenance.merge(verdict.reasonProvenance) { current, _ in current }
            provenance.merge([
                "bundle": "orientation", "display_domain": "scan",
                // The Euler frame and convention keys come with `semantics.provenance` (`ACOMEulerFrame`).
                "symmetry": map.symmetry.rawValue,
                "matching_backend": map.matchingBackend.rawValue,
                "template_count": String(map.templateCount),
                "quantitative_status": verdict.status.rawValue,
                // As for strain: scan-index order is preserved, and the
                // viewer's orientation is recorded rather than applied (#17b).
                "display_orientation_applied": "false",
            ], uniquingKeysWith: { _, new in new })
            // The origin-fit keys come from `semantics.originProvenance`, the
            // compute-time snapshot (2026-09-05) — never from the live
            // calibration, which is the defect Gate B found on 2026-08-28:
            // keys describing an origin the map was not computed against.
            provenance.merge(realSpaceDisplayProvenance) { current, _ in current }
            func values(_ body: (OrientationResult) -> Float) -> [Float] {
                map.results.indices.map { valid[$0] ? body(map.results[$0]) : Float.nan }
            }
            func field(_ kind: String, _ name: String, _ units: String,
                       _ pixels: [Float]) -> ScalarResultMap {
                ScalarResultMap(
                    width: map.width, height: map.height, pixels: pixels,
                    kind: kind, displayName: name, valueUnits: units,
                    pixelSizeRow: sampling.0, pixelSizeColumn: sampling.0,
                    pixelUnits: sampling.1, provenance: provenance
                )
            }
            bundle += [
                field("orientation_phi1", "Euler φ₁", "rad", values { $0.euler.phi1 }),
                field("orientation_Phi", "Euler Φ", "rad", values { $0.euler.Phi }),
                field("orientation_phi2", "Euler φ₂", "rad", values { $0.euler.phi2 }),
                field("orientation_reliability", "Orientation reliability", "dimensionless",
                      values { $0.reliability }),
                field("orientation_score", "Orientation score", "dimensionless",
                      values { $0.score }),
                field("orientation_validity", "Orientation validity", "boolean",
                      valid.map { $0 ? 1 : 0 }),
            ]
        }
        // The writer requires every field in a bundle to share one shape. A
        // preview-scope ACOM map is subsampled, so naively mixing it with a
        // full-scan strain map would turn a previously-working export into a
        // hard "bundle fields must share one non-empty shape" failure. Keep the
        // scan-shaped family — those are the addressable, full-resolution
        // fields — and let the caller say what was left out.
        if Set(bundle.map { $0.width * 100_000 + $0.height }).count > 1 {
            if let d = descriptor,
               bundle.contains(where: { $0.width == d.rx && $0.height == d.ry }) {
                bundle = bundle.filter { $0.width == d.rx && $0.height == d.ry }
            } else if let largest = bundle.max(
                by: { $0.width * $0.height < $1.width * $1.height }
            ) {
                bundle = bundle.filter {
                    $0.width == largest.width && $0.height == largest.height
                }
            }
        }
        return bundle.isEmpty ? nil : bundle
    }

    /// Families that exist in memory but did not make it into the bundle,
    /// so a partial export never looks like a complete one.
    func scientificBundleOmissions(in maps: [ScalarResultMap]) -> [String] {
        let included = Set(maps.compactMap { $0.provenance["bundle"] })
        var omitted: [String] = []
        if strain.map != nil, !included.contains("strain") { omitted.append("strain") }
        if acomSession.orientationMap != nil, acomSession.lastRunSemantics != nil,
           !included.contains("orientation") {
            omitted.append("orientation")
        }
        return omitted
    }

    /// The exported diffraction pattern at `scale` pixels per point: the pattern as the pane shows it, the q-space scale bar burned
    /// in and, in the Virtual Detector task, the detector outlined as the pane draws it. The panel-free half of
    /// `exportDiffractionImage`.
    func diffractionExportImage(scale: Int) throws -> CGImage {
        let raster = try patternExportRaster()
        return Self.burnScaleBar(on: raster.image, unitsPerDataPixel: raster.sampling, unitLabel: raster.unit,
                                 pixelScale: scale, overlays: patternExportOverlays)
    }

    /// Export the currently displayed diffraction pattern as a PNG, with the
    /// q-space scale bar burned in and, in the Virtual Detector task, the detector
    /// outlined as the pane draws it, at the image size the preferences name.
    func exportDiffractionImage() {
        let scale = preferences.exportScale.pixelScale
        let final: CGImage
        do { final = try diffractionExportImage(scale: scale) } catch { present(error); return }
        Self.savePNG(final, suggestedName: exportBaseName + "_cbed.png", state: self,
                     properties: Self.pngDensity(pixelScale: scale),
                     message: Self.exportPanelMessage(subject: patternFigureLabel, width: final.width, height: final.height, scale: scale))
    }

    var exportBaseName: String {   // internal: the figure export names its file from it too
        let file = descriptor.map { ($0.fileName as NSString).deletingPathExtension } ?? AppName.display
        return file
    }
}
