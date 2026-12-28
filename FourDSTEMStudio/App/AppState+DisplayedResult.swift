//
//  AppState+DisplayedResult.swift
//  What the result pane shows and what its badge claims: publishing a product, the displayed image, name, range, colour map and
//  units, the Quantitative rule, and the display-only orientation of the scan. The product itself is `ResultPresentation`'s.
//

import DiffractoOrientation
import Foundation
import ShellLayout
import ShellMetal
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import CuboPhase
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    /// v2.5 step 3b-6: a result restored from the sidecar is published as the
    /// product value straight from the map's own metadata — the status and
    /// domain recorded at save time, never re-inferred from strings.
    func publishRestoredProduct(
        kind: String, displayName: String, valueUnits: String, payload: ProductPayload,
        pixelSizeRow: Double?, pixelSizeColumn: Double?, pixelUnits: String?,
        provenance: [String: String]
    ) {
        let domain = provenance["display_domain"].flatMap(ProductDomain.init) ?? activeResultDomain
        let verdict = quantitativeVerdict(for: kind, units: valueUnits)
        let recorded = provenance["quantitative_status"].flatMap(ProductQuantitativeStatus.init)
        let status = recorded ?? verdict.status
        let restored = recorded == nil ? provenance.merging(verdict.reasonProvenance) { own, _ in own } : provenance
        resultPresentation.replaceProduct(DisplayedProduct(
            origin: .restoredFromSidecar,
            kind: kind, displayName: displayName, payload: payload, domain: domain,
            sampling: ProductSampling(row: pixelSizeRow, column: pixelSizeColumn, units: pixelUnits),
            valueUnits: valueUnits, quantitativeStatus: status, provenance: restored))
    }

    /// v2.5 step 3e: a compute site publishes its product with ITS OWN
    /// kind/name/units — condition 2 of plan §9d, one site at a time. Sampling
    /// and provenance still come from the per-mode persistence metadata; a
    /// product that is not the mode's own (the disagreement map published from
    /// Disk detection, C7 session 3) passes its domain, sampling and own keys.
    func publishProduct(
        kind: String, displayName: String, valueUnits: String, payload: ProductPayload,
        validityMask: [Bool]? = nil, qualityFields: [ProductQualityField] = [],
        overlays: [ProductOverlayDescriptor] = [],
        domain: ProductDomain? = nil, sampling: ProductSampling? = nil, extraProvenance: [String: String] = [:],
        ownProvenanceOnly: Bool = false
    ) {
        let persisted = currentScalarPersistenceMetadata
        let domain = domain ?? activeResultDomain
        // FC2 item 1: a site that decides its whole provenance (the virtual detector) must not
        // pick up the CURRENT mode's keys: replay, lineage rewind and the opening pass publish
        // under whatever mode is current, and the executor never switches it.
        var provenance = (ownProvenanceOnly ? [:] : persisted.provenance)
            .merging(extraProvenance) { _, new in new }
        // The run that made this product (ADR 047 R2), when the session recorded
        // one — how a displayed or saved map finds its node in the graph.
        if let lineageKind = SessionLineage.lineageKind(forProductKind: kind),
           let step = replay.producedStep[lineageKind] {
            provenance["lineage_step"] = step
        }
        provenance["display_domain"] = domain.rawValue
        let recorded = provenance["quantitative_status"].flatMap(ProductQuantitativeStatus.init)
        let verdict = quantitativeVerdict(for: kind, units: valueUnits)
        let status = recorded ?? verdict.status
        provenance["quantitative_status"] = status.rawValue
        // A site that decides its own status decides its own reasons too.
        if recorded == nil { provenance.merge(verdict.reasonProvenance) { own, _ in own } }
        resultPresentation.publish(DisplayedProduct(
            kind: kind, displayName: displayName, payload: payload, domain: domain,
            validityMask: validityMask, qualityFields: qualityFields,
            sampling: sampling ?? ProductSampling(row: persisted.row, column: persisted.column, units: persisted.units),
            valueUnits: valueUnits, quantitativeStatus: status, provenance: provenance,
            overlays: overlays))
    }

    /// The analysis canvas temporarily shows a scan-space reference while a
    /// region is being positioned. Results still reads the retained scientific
    /// result, so the Bragg-vector map is never discarded or relabelled.
    var showsACOMRegionReference: Bool {
        navigation.workspaceArea == .map
            && navigation.analysisMode == .acom
            && acomSession.scope == .selectedRegion
            && acomSession.regionSelectionActive
            && scanNavigationImage != nil
    }

    var displayedResultImage: FloatImage? {
        showsACOMRegionReference ? scanNavigationImage : resultPresentation.resultImage
    }

    var displayedResultRGBA: RGBAImage? {
        showsACOMRegionReference ? nil : resultPresentation.resultRGBA
    }

    /// The result pane's title. Prepare with nothing to show kept the remembered task's name ("ACOM full scan · Reliability")
    /// over "No Result Yet"; there it is empty.
    var resultPaneTitle: String {
        let hasResult = displayedQualityField != nil || displayedResultRGBA != nil || displayedResultImage != nil
        return Self.resultPaneTitle(name: displayedResultName, hasResult: hasResult, inPrepare: navigation.workspaceArea == .prepare)
    }

    nonisolated static func resultPaneTitle(name: String, hasResult: Bool, inPrepare: Bool) -> String {
        inPrepare && !hasResult ? "" : ResultWords.name(name)
    }

    var displayedResultName: String {
        showsACOMRegionReference
            ? "Select ACOM region · real-space reference"
            : currentResultDisplayName
    }

    var displayedResultKind: String {
        showsACOMRegionReference ? "acom_region_reference" : currentResultKind
    }

    var displayedResultValueUnits: String {
        showsACOMRegionReference ? "intensity" : currentResultValueUnits
    }

    var displayedResultColormap: ColormapKind {
        showsACOMRegionReference ? .gray : resultPresentation.resultColormap
    }

    var displayedResultRangeLo: Float {
        showsACOMRegionReference ? regionReferenceWindow.low : resultPresentation.displayRangeLo
    }

    var displayedResultRangeHi: Float {
        showsACOMRegionReference ? regionReferenceWindow.high : resultPresentation.displayRangeHi
    }

    private var regionReferenceWindow: (low: Float, high: Float) {
        resultPresentation.regionReferenceWindow(of: displayedResultImage, version: displayedResultVersion)
    }

    var displayedResultGamma: Float {
        showsACOMRegionReference ? 1 : resultPresentation.resultGamma
    }

    var displayedResultVersion: Int {
        Self.displayedResultVersion(
            regionReference: showsACOMRegionReference,
            scanNavigation: scanNavigationVersion,
            result: resultPresentation.resultVersion)
    }

    /// Both counters are small and independent, and both feed ONE
    /// `MetalImageView` (which skips the texture upload when the version it is
    /// given is unchanged). Toggling the region reference with equal counters
    /// would have kept the previous texture on screen, so the reference's
    /// counter is salted into its own range, as the quality-field mode already
    /// does with `0x4000_0000` (review 2026-10-07, F3).
    nonisolated static let regionReferenceVersionSalt = 0x2000_0000

    nonisolated static func displayedResultVersion(
        regionReference: Bool, scanNavigation: Int, result: Int
    ) -> Int {
        regionReference ? scanNavigation &+ regionReferenceVersionSalt : result
    }

    var displayedResultPixelMetadata:
        (row: Double?, column: Double?, units: String?, provenance: [String: String]) {
        if showsACOMRegionReference {
            return (
                calibrationSession.calibration.rPixelSize, calibrationSession.calibration.rPixelSize,
                calibrationSession.calibration.rPixelUnits, ["display_role": "acom_region_reference"]
            )
        }
        return currentResultPersistenceMetadata
    }

    /// The only semantic source used by result viewers and comparison/export
    /// workflows.
    var displayedProduct: DisplayedProduct? {
        if showsACOMRegionReference, let image = scanNavigationImage {
            return DisplayedProduct(
                kind: "acom_region_reference",
                displayName: "Select ACOM region · real-space reference",
                payload: .scalar(image), domain: .scan,
                sampling: ProductSampling(
                    row: calibrationSession.calibration.rPixelSize, column: calibrationSession.calibration.rPixelSize,
                    units: calibrationSession.calibration.rPixelUnits
                ),
                valueUnits: "intensity", quantitativeStatus: .relative,
                provenance: ["display_role": "acom_region_reference"]
            )
        }
        // Every analysis publishes its product at its compute site. The
        // legacy assembly that once served unmigrated analyses was
        // unreachable (it read `resultImage`/`resultRGBA`, which derive from
        // `product`) and was removed 2026-09-28 (clean-up audit row 1).
        return resultPresentation.product
    }

    var activeResultDomain: ProductDomain {
        switch navigation.analysisMode {
        case .disks: .detector
        case .ptychography, .singleslicePtychography: .reconstruction
        case .virtualDetector, .dpc, .strain, .acom, .diffractionGroups, .phaseMapping: .scan
        }
    }

    func quantitativeStatus(for kind: String, units: String)
        -> ProductQuantitativeStatus {
        quantitativeVerdict(for: kind, units: units).status
    }

    /// The one rule behind every result's badge (#414, #539). Quantitative needs both: the calibration the numbers depend on was
    /// complete when the run was made, and nothing the app itself flags about that run is flagged. It reads the run's own
    /// snapshot, never the calibration in force now, and it adds no threshold: a quality number without one in the app
    /// (strain's basis RMS, support and condition number) does not move the badge.
    func quantitativeVerdict(for kind: String, units: String) -> ProductQuantitativeVerdict {
        let unrecorded = ProductQuantitativeVerdict(status: .exploratory, reasons: [
            "The calibration this result was made with is not recorded. Run it again."])
        if kind.hasPrefix("acom_") {
            return acomSession.lastRunSemantics?.productVerdict(for: kind) ?? unrecorded
        }
        if kind == "dpc_color" || kind.contains("ipf") { return ProductQuantitativeVerdict(status: .categorical) }
        // DPC without the detector's calibration is in detector pixels: the room itself says "qualitative units", and the
        // map beside it wore the green "Quantitative" badge. The badge follows the units the run used.
        if kind.hasPrefix("dpc"), units.hasPrefix("detector_px") {
            return ProductQuantitativeVerdict(status: .relative, reasons: [
                "The values are in detector pixels. For mrad, set the Q scale and the voltage in Prepare and show Magnitude (mrad)."])
        }
        if kind == "idpc_qualitative" {
            return ProductQuantitativeVerdict(status: .relative, reasons: [idpcOriginFitRefusal
                ?? "The phase is in relative units. For rad, iDPC needs a fitted origin, the R–Q rotation, both pixel sizes and the voltage."])
        }
        if units.contains("intensity") || units.contains("arbitrary") || units.contains("log_") {
            return ProductQuantitativeVerdict(status: .relative)
        }
        // Only named families are quantitative. An unknown kind — a future
        // writer, a foreign sidecar — must not inherit the strongest claim
        // (v2.5 step 3, negative control 2; docs/v2.5-plan.md §9e). A virtual image and a Bragg map are intensities
        // (above), and no other family has a run whose calibration could be consulted.
        func isFamily(_ name: String) -> Bool { kind == name || kind.hasPrefix(name + "_") }
        if isFamily("strain") {
            guard strain.map != nil else { return unrecorded }
            return ProductQuantitativeVerdict(reasons: strain.qualityReasons)
        }
        if isFamily("dpc") || isFamily("idpc") {
            guard comField != nil, var reasons = dpc.originReasons else { return unrecorded }
            if kind == "dpc_angle", calibrationSession.calibration.rotationRad == nil {
                reasons.append("The R–Q rotation is not calibrated, so the angle is measured from the detector's axes, not the scan's.")
            }
            return ProductQuantitativeVerdict(reasons: reasons)
        }
        return ProductQuantitativeVerdict(status: .relative)
    }

    /// What the app flagged about the Bragg vectors a strain or orientation run is about to use: the origin they are re-centred
    /// on and the whole-scan detection's own warnings (the Bragg panel's, and the door's `warnings`).
    func braggQualityReasons(originKind: DSTEMCore.Calibration.ReferenceOriginKind) -> [String] {
        gates.originReasons(kind: originKind, calibration: calibrationSession.calibration,
                            provenance: calibrationSession.provenance)
            + ((completedDiskSummary ?? restoredDiskSummary)?.warnings ?? []).map { "Disk detection: " + $0 }
    }

    /// Why the displayed result's badge reads as it does: its recorded reasons, and the missing ellipse or rotation of a strain map. The
    /// badge's tooltip, the inspector and the agent door show this one text; nil when there is nothing to say.
    var displayedStatusNote: String? {
        let parts = [displayedProduct?.provenance[ProductQuantitativeVerdict.reasonKey], strainWithoutEllipseNote,
                     strainAlongDetectorAxesNote]
            .compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// The quality field currently shown instead of the scientific map, when
    /// inspection is on and the displayed product carries one.
    var displayedQualityField: ProductQualityField? {
        resultPresentation.qualityField(for: displayedProduct)
    }

    var selectedEulerText: String? {
        acomSession.orientationMap?.eulerText(x: selectedScan.x, y: selectedScan.y)
    }

    /// Whether the real-space ROI must be drawn on the scan image: simply
    /// "is an ROI in force", because `displayedPattern` substitutes the
    /// ROI-summed pattern for the current one whenever
    /// `realSpaceShape != .point`, in every task — not just the ones that
    /// nominally use a region. A rule scoped to only those tasks (virtual
    /// detector, strain-from-region, ACOM-from-region) left an ROI invisible
    /// elsewhere — e.g. Bragg disks and Strain kept showing a summed CBED
    /// while the scan image drew only a point crosshair — which is not
    /// cosmetic: the summed pattern is what "Use Current CBED / ROI" builds
    /// the probe kernel from and what the "Current CBED · N peaks" read-out
    /// counts, so an invisible ROI silently changed the science.
    var realSpaceROIIsRelevant: Bool { realSpaceShape != .point }

    /// The orientation as it applies to whatever is on screen right now.
    /// Identity for anything that is not scan-domain, so a detector-domain
    /// product shown in the same viewer is never transformed.
    var effectiveRealSpaceDisplayOrientation: RealSpaceDisplayOrientation {
        displayedProduct?.domain == .scan ? realSpaceDisplayOrientation : .identity
    }

    var effectiveRealSpaceDisplayMirrored: Bool {
        displayedProduct?.domain == .scan ? realSpaceDisplayMirrored : false
    }

    var realSpaceDisplayIsDefault: Bool {
        effectiveRealSpaceDisplayOrientation == .identity && !effectiveRealSpaceDisplayMirrored
    }

    /// Provenance recorded on every export so a rotated figure is never an
    /// unrecorded one (ROADMAP P1.1). The publication PNG applies the
    /// orientation; the scientific bundle stays in scan-index order and carries
    /// these keys as metadata describing what the user was looking at.
    var realSpaceDisplayProvenance: [String: String] {
        [
            "display_rotation_deg":
                String(Int(effectiveRealSpaceDisplayOrientation.degrees)),
            "display_flip": effectiveRealSpaceDisplayMirrored ? "horizontal" : "none"
        ]
    }

    /// Raw-value endpoints currently assigned to the scalar result colorbar.
    var resultDisplayedValueRange: (low: Double, high: Double)? {
        resultPresentation.displayedValueRange(
            image: displayedResultImage,
            version: displayedResultVersion,
            regionReference: showsACOMRegionReference,
            colormap: displayedResultColormap,
            rangeLo: displayedResultRangeLo,
            rangeHi: displayedResultRangeHi
        )
    }

    /// Beside the bar of a quantity: how many points lie outside its window. Nil for an image, whose few hot pixels nobody reads off, and
    /// while every value has its colour.
    var resultBeyondWindowText: String? {
        resultMayHaveValuesBeyond ? ResultLook.beyondText(resultPresentation.shareBeyondWindow) : nil
    }

    /// Whether the result pane shows one picture of values with a contrast window to set.
    var resultHasContrast: Bool {
        !showsACOMRegionReference && displayedQualityField == nil && resultPresentation.resultImage != nil
            && !resultPresentation.resultColormap.isCyclic
    }

    /// Whether a contrast window can leave points out that the bar has to name: the line's place beside the bar is kept for these.
    var resultMayHaveValuesBeyond: Bool {
        !showsACOMRegionReference && resultPresentation.look.family != .intensity && !resultPresentation.resultColormap.isCyclic
    }

    /// Which ends of the window have values beyond them. An exported bar says it itself, for images too: it travels without the app.
    var resultValuesBeyond: (low: Bool, high: Bool) {
        guard displayedResultRangeLo > 0 || displayedResultRangeHi < 1, let range = resultDisplayedValueRange,
              let (low, high) = showsACOMRegionReference ? displayedResultImage.flatMap(ResultLook.extremes) : resultPresentation.resultExtremes
        else { return (false, false) }
        let slack = (range.high - range.low) * 1e-5
        return (low < range.low - slack, high > range.high + slack)
    }

    /// Raw-value endpoints of the quality field currently being inspected, for
    /// its colorbar. `nil` when no quality field is being inspected.
    var displayedQualityValueRange: (low: Double, high: Double)? {
        resultPresentation.qualityValueRange(field: displayedQualityField, version: displayedResultVersion)
    }

    /// Display-normalized pixels of the active analysis canvas, cached per
    /// scientific-result or region-reference version.
    func normalizedResultPixels() -> [Float] {
        resultPresentation.normalizedResultPixels(
            image: displayedResultImage,
            version: displayedResultVersion,
            regionReference: showsACOMRegionReference,
            colormap: displayedResultColormap
        )
    }

    /// Display-normalized pixels of the quality field currently being
    /// inspected, cached per (result version, field name) — mirrors
    /// `normalizedResultPixels()`.
    func normalizedQualityPixels() -> [Float] {
        resultPresentation.normalizedQualityPixels(
            field: displayedQualityField, version: displayedResultVersion
        )
    }

    /// True when the displayed scalar result contains masked (no-data) pixels,
    /// which render as neutral gray. Drives the colorbar's masked swatch.
    func displayedResultHasMaskedPixels() -> Bool {
        resultPresentation.displayedResultHasMaskedPixels(
            image: displayedResultImage,
            version: displayedResultVersion,
            regionReference: showsACOMRegionReference,
            colormap: displayedResultColormap
        )
    }
}
