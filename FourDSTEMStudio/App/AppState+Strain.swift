//
//  AppState+Strain.swift
//  The strain-mapping run: the stale-settings and missing-peaks refusals,
//  the cancellable whole-scan fit, and its publication. The product's
//  settings and result live on `Session/StrainProduct.swift` (`strain`); its
//  display derivation is `applyStrainDisplay` in
//  AppState+ResultPresentation.swift. Moved here 2026-09-29 so every analysis
//  run has its own extension file, as ACOM, DPC and phase mapping do — a
//  move, not a rewrite; nothing needed widening.
//

import Foundation
import ShellMetal
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    // MARK: - Strain mapping

    /// Compute a strain map from the detected Bragg vectors (needs a prior
    /// disk-detection pass). Automatic mode uses repeated-vector consensus;
    /// local fits and the reference population reject outliers independently.
    /// Returns the typed run verdict — see `runVirtualDetector`'s note. // v2 S6
    @discardableResult
    func runStrainMapping(replaying: Bool = false) async -> AnalysisRunOutcome {
        guard let descriptor else { return .failed("No dataset is loaded") }
        let signpost = Signposts.begin("strain.map"); defer { Signposts.end(signpost) }
        guard !diskDetectionSettingsAreStale else {
            let reason = "Detection settings changed — run Detect All Disks again before computing strain."
            presentComputeFailure(SimpleError(reason))
            return .failed(reason)
        }
        guard let bragg = resultPresentation.braggVectors else {
            let reason = "Run disk detection first — strain mapping needs detected Bragg peaks."
            presentComputeFailure(SimpleError(reason))
            return .failed(reason)
        }
        let cancellation = beginCancellableOperation(
            "Strain mapping", status: "Computing strain map…",
            totalUnits: descriptor.rx * descriptor.ry
        )
        defer { finishCancellableOperation(cancellation) }

        let calibrated = calibratedBraggVectors(bragg, descriptor: descriptor)
        let origin = calibrated.origin.point
        let qualityReasons = braggQualityReasons(originKind: calibrated.origin.kind)   // as the run starts, for the badge
        let referenceMask = strain.referenceMode == .selectedRegion
            ? realSpaceRegionMask(descriptor) : nil
        let initialBasis = strain.manualInitialBasis
        let calibrationStamp = PhaseMappingProduct.CalibrationStamp(calibration: calibrationSession.calibration, referenceOrigin: origin)
        let epoch = datasetSession.epoch
        let (map, kitRefusal) = await Task.detached(priority: .userInitiated) { () -> (StrainMap?, String?) in
            var refusal: String?
            let map = StrainMapper.compute(bragg: calibrated.vectors,
                                            originX: origin.x, originY: origin.y,
                                            referenceMask: referenceMask,
                                            initialBasis: initialBasis,
                                            cancellation: cancellation,
                                            onRefusal: { refusal = $0 })
            return (map, refusal)
        }.value
        guard epoch == datasetSession.epoch else { return .failed("The dataset changed during the run") }
        if cancellation.isCancelled {
            statusText = "Strain mapping cancelled"
            return .cancelled
        }
        guard let map else {
            // Classify before wording: a starved peak population and an
            // ill-conditioned lattice are different failures with different
            // fixes, and naming both remedies every time (backlog #8) told the
            // user to go and change settings in a task that was not at fault.
            let cause: StrainFailureCause
            if let summary = completedDiskSummary, summary.positionCount > 0 {
                cause = .classify(
                    medianPeaks: summary.medianPeakCount,
                    emptyPercent: summary.zeroPeakPositionCount * 100 / summary.positionCount
                )
            } else {
                cause = .illConditionedBasis
            }
            strain.recordFailure(cause)

            var detail: String
            switch cause {
            case .starvedInput(let medianPeaks, let emptyPercent):
                detail = "Only \(Num.fixed(Double(medianPeaks), 1)) peaks per pattern were detected (\(emptyPercent)% of positions "
                    + "had none). Indexing a lattice needs the direct beam plus two "
                    + "more reflections, so lower the detection thresholds in Bragg "
                    + "disks and detect again."
            case .illConditionedBasis:
                detail = strain.basisMode == .manual
                    ? "The manual basis is ill-conditioned, or too few peaks index to it. "
                        + "Check g₁ and g₂, or switch the basis back to Automatic."
                    : "The peak population is healthy, but no single lattice explains "
                        + "enough of it — which is what happens when the reference "
                        + "covers regions with different lattices. "
                        + (strain.referenceMode == .wholeScan
                           ? "Pick an unstrained region as the reference instead."
                           : "Try a different reference region, or set g₁ and g₂ manually.")
                if let summary = completedDiskSummary, summary.positionCount > 0 {
                    detail += " (Detected input: median \(Num.fixed(Double(summary.medianPeakCount), 1)) peaks per pattern, "
                        + "\(summary.zeroPeakPositionCount * 100 / summary.positionCount)% of positions empty.)"
                }
            }
            if let kitRefusal { detail += " (CuboStrain refused: \(kitRefusal).)" }
            if let warning = completedDiskSummary?.warnings.first {
                detail += " " + warning
            }
            presentComputeFailure(SimpleError("Could not publish strain. \(detail)"))
            return .failed("Could not publish strain. \(detail)")
        }
        // Snapshot the origin provenance WITH the map (Gate B, 2026-08-28):
        // these keys describe the fit this map was computed against, and
        // reading them at export time let them describe a different one.
        strain.publish(map, originProvenance: originFitProvenance,
                       withoutEllipse: !calibrationSession.calibration.hasEllipse,
                       qualityReasons: qualityReasons, calibration: calibrationStamp, inputBasis: initialBasis)
        unsavedWork.landed(.strain, disks: resultPresentation.braggVectorsRevision)
        refreshPrecipitateJoins()
        // Recipe step (v2 S5): the run's modes plus the RESOLVED basis — an
        // automatic basis re-derived on a different view can legitimately
        // differ, so the recipe records both; S6 decides which fidelity a
        // replay wants. Tokens are the RESULT-PROVENANCE vocabulary
        // ("consensus"/"manual", "selected-region"/"whole-scan"), not Swift
        // case names — the two carriers share keys and must share values
        // (Gate B-lite F10).
        // A manual run's INPUT basis (the g-vectors it indexed with) rides along.
        // The resolved ones are the lattice it found, a median of local fits —
        // not the same numbers, and running again from them is not running again
        // from these. Only the lineage rewind reads the input keys (replay keeps
        // using the resolved ones, unchanged). `initialBasis` was captured
        // before the compute, not read back from the live fields.
        let strainParameters = StrainProduct.recordedParameters(
            referenceMaskApplied: map.diagnostics.referenceMaskApplied,
            automaticBasis: map.diagnostics.automaticBasis,
            resolvedG1: (x: map.refG1.x, y: map.refG1.y), resolvedG2: (x: map.refG2.x, y: map.refG2.y),
            inputBasis: initialBasis)
        recordReplayStep(kind: "strain", parameters: strainParameters, replaying: replaying)
        resultPresentation.resultColormap = .rdbu   // diverging map without recoloring the CBED pane
        applyStrainDisplay()
        statusText = "Strain ✓  \(Num.fixed(Double(map.indexedFraction) * 100, 0))% indexed"
            + " · \(Num.fixed(Double(map.diagnostics.basisSupportFraction) * 100, 0))% basis support"
            + " · RMS \(Num.sig(Double(map.diagnostics.basisResidualPixels), 3)) px"
            + " · κ \(Num.fixed(Double(map.diagnostics.basisConditionNumber), 2))"
            + " · \(map.referencePositionCount)/\(map.diagnostics.referenceCandidateCount) ref"
        return .published
    }
}

extension AppState {
    /// The note the result badge adds when the displayed strain map was computed with no ellipse correction (#266): that alone
    /// leaves the map Quantitative (Paul, 15 Nov), and the badge says what is missing. nil for every other result.
    var strainWithoutEllipseNote: String? {
        guard showsComputedStrain, strain.computedWithoutEllipse else { return nil }
        return "Computed without an ellipse correction: elliptic distortion of the patterns reads as strain. "
            + "Fit Ellipse in Prepare and run Strain again to remove it."
    }

    /// Whether the picture shown is the strain map in memory. A saved strain result shown from the session file is not: it can come
    /// from another run or another calibration, and the notes below describe the map in memory.
    private var showsComputedStrain: Bool {
        displayedResultKind.hasPrefix("strain") && strain.map != nil && displayedProduct?.origin == .computed
    }

    /// The note the badge adds while a strain component is shown along the detector's axes because no R–Q rotation is calibrated
    /// (#589, as the ellipse's in #266). Read from the calibration in force, which every change re-derives the shown map from, so
    /// measuring the rotation takes it away without a new run. The fit residual and the indexed map have no axes; of θ only the
    /// sign depends on them (`StrainFrame`).
    var strainAlongDetectorAxesNote: String? {
        guard showsComputedStrain, strain.component != .residual, strain.component != .indexed,
              strainPresentationFrame == .detector else { return nil }
        if strain.component == .theta {
            return "θ is counted on the detector: the R–Q rotation is not calibrated. If Measure R–Q Rotation in Prepare finds the "
                + "detector transposed, its sign turns over."
        }
        return "The components lie along the detector's x and y, not the map's: the R–Q rotation is not calibrated. "
            + "Measure R–Q Rotation in Prepare turns them without a new run."
    }

    /// What the strain map's badge names beside its status: a missing ellipse, a missing rotation, and the share of positions
    /// indexed when it rounds to less than 100 %. No limit judges that share (#539).
    var strainBadgeNotes: [String] {
        guard showsComputedStrain, let map = strain.map else { return [] }
        let indexed = Num.fixed(Double(map.indexedFraction) * 100, 0)
        return [strainWithoutEllipseNote == nil ? nil : "no ellipse",
                strainAlongDetectorAxesNote == nil ? nil : "detector axes",
                indexed == Num.fixed(100, 0) ? nil : "\(indexed)% indexed"].compactMap { $0 }
    }

    /// The words of the badge beside the displayed result's name: its status, or that it is out of date, and a strain map's notes.
    var displayedStatusBadgeText: String? {
        guard let status = displayedProduct?.quantitativeStatus else { return nil }
        return ([displayedResultOutOfDate == nil ? status.rawValue.capitalized : Self.outOfDateWords] + strainBadgeNotes).joined(separator: " · ")
    }

    static let outOfDateWords = "Out of date"
}
