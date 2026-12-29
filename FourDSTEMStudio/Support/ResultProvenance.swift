//
//  ResultProvenance.swift
//  What is written beside a result so that it can be read later: pixel sizes, units, and how the origin, the strain frame and the
//  run were set. Exports and the session file share it.
//

import AppKit
import DiffractoOrientation
import ShellLayout
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import CuboPhase
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    /// Every coherent quantitative field computed this session, not just the
    /// one in front.
    ///
    /// This used to `return` out of the strain branch, so once a strain map
    /// existed the orientation fields could never be exported — running ACOM
    /// and then Strain silently produced a bundle with half the results
    /// missing (backlog #28, reported 2026-08-05). Both are accumulated now.
    /// Provenance was already per-`ScalarResultMap`, so a mixed bundle needs no
    /// special handling: each field keeps its own `bundle`, run semantics and
    /// `quantitative_status`, which strain and ACOM do not share.
    /// The presentation-frame provenance keys every strain carrier shares —
    /// the displayed-result metadata and the scientific bundle — composed in
    /// ONE place so two exports can never disagree about the frame. // v2 S8
    /// The origin-fit keys every product derived from a re-centred Bragg
    /// vector shares, composed in ONE place — the same shape as
    /// `strainFrameProvenance` and for the same reason. // v2 S13
    ///
    /// The release owner's §6(a) decision, 2026-08-28: a trimmed calibration is
    /// admitted and **the excluded fraction is carried on the product**, so it
    /// travels with the result through export and reopen instead of living in a
    /// log. `origin_reference` is the other half — a number derived against the
    /// detector's geometric middle and one derived against a measured beam
    /// centre are not the same claim, and until S13 nothing said which it was.
    var originFitProvenance: [String: String] {
        var keys: [String: String] = [:]
        if let descriptor {
            let origin = calibrationSession.calibration.referenceOrigin(
                detectorQX: descriptor.qx, detectorQY: descriptor.qy
            )
            keys["origin_reference"] = origin.kind.rawValue
            keys["origin_reference_is_measured"] =
                origin.kind.isMeasuredBeamCentre ? "true" : "false"
        }
        if let residual = calibrationSession.calibration.judgedOriginResidual, residual.isFinite {
            keys["origin_fit_residual_px"] = String(residual)
        }
        if let excluded = calibrationSession.calibration.origin?.excludedFraction, excluded.isFinite {
            keys["origin_fit_excluded_fraction"] = String(excluded)
            keys["origin_fit_positions_used_fraction"] = String(1 - excluded)
        }
        if let region = calibrationSession.calibration.origin?.regionFit {
            keys["origin_fit_region_positions"] = String(region.positions)
            keys["origin_fit_region_largest_error_px"] = String(region.largestError)
        }
        return keys
    }

    var strainFrameProvenance: [String: String] {
        let frame = strainPresentationFrame
        var keys: [String: String] = ["strain_frame": frame.provenanceValue]
        switch frame {
        case .scan(let rotationRad, let transposed):
            // ADR 040: exported in py4DSTEM's convention, and said so.
            let py4DSTEMRad = Float(RQRotationConvention.py4DSTEM(fromApp: Double(rotationRad)))
            keys["qr_rotation_rad"] = String(py4DSTEMRad)
            keys["qr_rotation_deg"] = String(format: "%.1f", py4DSTEMRad * 180 / .pi)
            keys["qr_rotation_convention"] = RQRotationConvention.marker
            keys["qr_transposed"] = transposed ? "true" : "false"
        case .detector:
            keys["strain_frame_reason"] = "qr_rotation_not_calibrated"
        }
        return keys
    }

    /// Panel-free construction seam: export tests exercise the exact scalar
    /// payload handed to the sidecar writer, including its units and encoding.
    func currentScalarResultMapForPersistence() -> ScalarResultMap? {
        guard let image = resultPresentation.resultImage else { return nil }
        // v2.5 step 3b-8: the sidecar map is built from the product when one is
        // published (always, now); the chain below is the pre-product path.
        let metadata: (kind: String, displayName: String, valueUnits: String) =
            resultPresentation.product.map { ($0.kind, $0.displayName, $0.valueUnits) }
            ?? currentScalarResultMetadata
        let persistence = currentResultPersistenceMetadata
        return ScalarResultMap(
            width: image.width, height: image.height, pixels: image.pixels,
            kind: metadata.kind, displayName: metadata.displayName,
            valueUnits: metadata.valueUnits,
            pixelSizeRow: persistence.row,
            pixelSizeColumn: persistence.column,
            pixelUnits: persistence.units,
            provenance: persistence.provenance
        )
    }

    // `exportableRecipe` moved to `ReplayRecordFrameMap` in
    // `Session/ReplayPlan.swift` (C7 session 4, budget relocation) — it was
    // already pure and already called straight into that type.

    /// Construct the py4DSTEM-axis calibration snapshot. This is the sole save
    /// boundary where app detector x/y becomes py4DSTEM qy/qx.
    func sessionPixelCalibration(descriptor: DatasetDescriptor) -> PixelCalibration {
        var snapshot = PixelCalibration(
            rSize: calibrationSession.calibration.rPixelSize,
            rUnits: calibrationSession.calibration.rPixelUnits,
            qSize: calibrationSession.calibration.qPixelSize,
            qUnits: calibrationSession.calibration.qPixelUnits,
            qrFlip: calibrationSession.calibration.transposeQR
        )
        // ADR 040: files carry py4DSTEM's R–Q sign, marked as such.
        snapshot.qrRotationRad = calibrationSession.calibration.rotationRad
            .map { RQRotationConvention.py4DSTEM(fromApp: Double($0)) }
        if snapshot.qrRotationRad != nil { snapshot.qrRotationConvention = RQRotationConvention.marker }
        snapshot.probeSemiangle = calibrationSession.calibration.probeRadius.map(Double.init)
        snapshot.ellipseA = calibrationSession.calibration.ellipseA
        snapshot.ellipseB = calibrationSession.calibration.ellipseB
        snapshot.ellipseTheta = calibrationSession.calibration.ellipseTheta

        if let maps = calibrationSession.calibration.origin,
           maps.width == descriptor.rx, maps.height == descriptor.ry,
           maps.fittedX.count == descriptor.rx * descriptor.ry,
           maps.fittedY.count == descriptor.rx * descriptor.ry {
            snapshot.originMaps = PixelOriginMaps(
                shape: [descriptor.ry, descriptor.rx],
                fittedQX: maps.fittedY.map(Double.init),
                fittedQY: maps.fittedX.map(Double.init),
                measuredQX: maps.measuredY?.map(Double.init),
                measuredQY: maps.measuredX?.map(Double.init)
            )
            snapshot.originMaps?.windowPullBoundPixels = maps.windowPullBoundPixels.map(Double.init)
            snapshot.originMaps?.beamStopCoversBeam = maps.beamStopCoversBeam
            snapshot.originMaps?.friedelFallbackResidualPixels = maps.friedelFallbackResidualPixels.map(Double.init)
            snapshot.originMaps?.measuredByFriedel = maps.measuredByFriedel
            snapshot.originMaps?.regionFit = maps.regionFit
        }
        if let mean = calibrationSession.calibration.meanOrigin {
            snapshot.qx0Mean = Double(mean.y)
            snapshot.qy0Mean = Double(mean.x)
        } else if let recorded = calibrationSession.calibration.recordedMeanOrigin {
            // v2 S13: the recorded beam centre now has a home of its own, so a
            // `.fileMean`/`.sessionMean` session round-trips the ORIGIN rather
            // than wherever the user last dragged the aperture.
            snapshot.qx0Mean = Double(recorded.y)
            snapshot.qy0Mean = Double(recorded.x)
        }
        // #348: the virtual detector is never saved as the origin (a centre by hand is in the recorded slot above).
        return snapshot
    }

    /// The Bragg vector map's own metadata, whatever room is current (review lane E, c1): a map that lands
    /// after a room switch, or from a replay, keeps its reciprocal frame, Q sampling and detector identity.
    var braggMapPersistenceMetadata: (row: Double?, column: Double?, units: String?, provenance: [String: String]) {
        var provenance = ["analysis_mode": AnalysisMode.disks.rawValue,
                          "source_product": "bragg_vector_map", "coordinate_space": "reciprocal"]
        // C7: the detector's identity travels with the map; the Model row shows the same hash.
        for key in ["detector_class", "learned_threshold", "learned_model_sha256",
                    "learned_model_origin", "learned_model_parent_sha256"] {
            provenance[key] = resultPresentation.braggVectors?.detectionProvenance[key]
        }
        let q = calibrationSession.calibration
        return (q.qPixelSize, q.qPixelSize, q.qPixelUnits, provenance)
    }

    /// A plain scan map's metadata for an explicit room (lane E, c1): real-space sampling and that
    /// room's `analysis_mode`, the fallback `currentScalarPersistenceMetadata` gives its own room.
    func scanMapPersistenceMetadata(for mode: AnalysisMode)
        -> (row: Double?, column: Double?, units: String?, provenance: [String: String]) {
        let r = calibrationSession.calibration
        return (r.rPixelSize, r.rPixelSize, r.rPixelUnits, ["analysis_mode": mode.rawValue])
    }

    var currentScalarPersistenceMetadata:   // internal since v2.5 step 3c: publishLegacy reads it
        (row: Double?, column: Double?, units: String?, provenance: [String: String]) {
        scalarPersistenceMetadata(for: navigation.analysisMode)
    }

    /// A task's own sampling and provenance keys, whatever room the window is in: the strain, ACOM and DPC publish
    /// sites take theirs from here, so a product never carries another task's `analysis_mode` or source keys.
    func scalarPersistenceMetadata(for mode: AnalysisMode)
        -> (row: Double?, column: Double?, units: String?, provenance: [String: String]) {
        if mode == .dpc, dpc.dpcDisplay == .idpc {
            if let physical = idpcPhysicalCalibration {
                // The badge's verdict: a phase in rad over a flagged origin is not called quantitative here either.
                let isQuantitative = quantitativeStatus(for: "idpc_phase", units: "rad") == .quantitative
                return (
                    Double(physical.rowSamplingAngstrom),
                    Double(physical.columnSamplingAngstrom),
                    "A",
                    [
                        "analysis_mode": mode.rawValue,
                        "source_product": "idpc_phase",
                        "quantitative": isQuantitative ? "true" : "false",
                        "boundary": "symmetric_zero_padded",
                        "padding_factor": "2",
                        "regularization": "0.0001",
                        "reciprocal_angstrom_per_detector_pixel": String(
                            physical.reciprocalAngstromPerDetectorPixel
                        ),
                        "com_to_phase_gradient": "2pi_q",
                    ]
                )
            }
            // WHY it is qualitative travels with the product (v2 S7, Gate B):
            // "quantitative": "false" alone cannot distinguish "the
            // calibration is incomplete" from "every requirement is met and
            // the origin fit was judged unreliable — and its origins were
            // still subtracted from the CoM field". A reader of the exported
            // file needs that difference to know whether to trust contrast.
            var provenance: [String: String] = [
                "analysis_mode": mode.rawValue,
                "source_product": "idpc_qualitative",
                "quantitative": "false",
                "boundary": "symmetric_zero_padded",
                "padding_factor": "2",
                "regularization": "0.0001",
            ]
            if let judgement = calibrationSession.calibration.originFitJudgement {
                provenance["qualitative_reason"] = "origin_fit_not_quantitative"
                provenance["origin_fit_judgement"] = judgement
                provenance["origins_subtracted"] =
                    calibrationSession.calibration.hasFittedOrigin ? "fitted_per_position" : "none"
            } else {
                provenance["qualitative_reason"] = "calibration_incomplete"
            }
            return (
                calibrationSession.calibration.rPixelSize, calibrationSession.calibration.rPixelSize,
                calibrationSession.calibration.rPixelUnits,
                provenance
            )
        }
        if mode == .strain, let map = strain.map {
            let diagnostics = map.diagnostics
            var provenance: [String: String] = [
                "analysis_mode": mode.rawValue,
                "source_product": "strain_\(strain.component.rawValue)",
                "basis_mode": diagnostics.automaticBasis ? "consensus" : "manual",
                "basis_support_fraction": String(diagnostics.basisSupportFraction),
                "basis_support_count": String(diagnostics.basisSupportCount),
                "basis_observation_count": String(diagnostics.basisObservationCount),
                "basis_residual_pixels": String(diagnostics.basisResidualPixels),
                "basis_condition_number": String(diagnostics.basisConditionNumber),
                "indexing_tolerance_pixels": String(diagnostics.indexingTolerancePixels),
                "indexed_fraction": String(map.indexedFraction),
                "local_residual_median_pixels": String(
                    diagnostics.localResidualMedianPixels
                ),
                "reference_mode": diagnostics.referenceMaskApplied
                    ? "selected-region" : "whole-scan",
                "reference_inliers": String(map.referencePositionCount),
                "reference_candidates": String(diagnostics.referenceCandidateCount),
                "reference_rejected": String(diagnostics.referenceRejectedCount),
                // Detector-frame measurement primitives regardless of the
                // presentation frame — they locate g₁/g₂ on the pattern.
                "reference_g1": "\(map.refG1.x),\(map.refG1.y)",
                "reference_g2": "\(map.refG2.x),\(map.refG2.y)",
            ]
            // The frame the tensor components are expressed in — never
            // implied (v2 S8). Rad for machine parity with py4DSTEM's
            // QR_rotation, degrees for the human reading the caption.
            provenance.merge(strainFrameProvenance) { current, _ in current }
            return (
                calibrationSession.calibration.rPixelSize, calibrationSession.calibration.rPixelSize,
                calibrationSession.calibration.rPixelUnits,
                provenance
            )
        }
        if mode == .acom, let map = acomSession.orientationMap {
            var provenance = acomSession.lastRunSemantics?.provenance ?? [:]
            provenance.merge([
                "analysis_mode": mode.rawValue,
                "source_product": "acom_\(acomSession.display.rawValue)",
                "crystal_symmetry": map.symmetry.rawValue,
                "matching_backend": map.matchingBackend.rawValue,
                "template_count": String(map.templateCount),
                "quality": (acomSession.lastRunQuality ?? acomSession.quality).rawValue,
                "run_scope": (acomSession.lastRunScope ?? .fullScan).resultQualifier,
                "matched_position_count": String(
                    acomSession.lastMatchedPositionCount ?? map.width * map.height
                ),
                "friedel_angle_period_degrees": "180",
            ], uniquingKeysWith: { _, new in new })
            return (
                calibrationSession.calibration.rPixelSize, calibrationSession.calibration.rPixelSize,
                calibrationSession.calibration.rPixelUnits,
                provenance
            )
        }
        if mode == .disks { return braggMapPersistenceMetadata }
        // Both modes: single-slice runs in its own (SingleslicePtychographyExportTests).
        guard mode == .ptychography || mode == .singleslicePtychography else {
            return scanMapPersistenceMetadata(for: mode)
        }
        switch phaseContrast.parallaxResultProduct {
        case .preprocess:
            let sampling = phaseContrast.parallaxPreprocess?.calibration.scanSamplingAngstrom
            return (sampling, sampling, "A", ["source_product": "parallax_preprocess"])
        case .alignment:
            let sampling = phaseContrast.parallaxPreprocess?.calibration.scanSamplingAngstrom
            return (sampling, sampling, "A", [
                "source_product": "parallax_alignment",
                "levels": phaseContrast.parallaxAlignment?.completedBins.map(String.init)
                    .joined(separator: ",") ?? "",
            ])
        case .subpixel:
            guard let result = phaseContrast.parallaxSubpixel else { return (nil, nil, nil, [:]) }
            return (result.outputSamplingAngstrom, result.outputSamplingAngstrom, "A", [
                "source_product": "parallax_subpixel_bf",
                "upsample_factor": String(result.upsampleFactor),
                "kde_sigma_px": String(result.kdeSigmaPixels),
                "interpolation": result.lanczosOrder.map { "lanczos_\($0)" } ?? "bilinear",
                "position_iterations": String(max(0, result.positionCorrectionScores.count - 1)),
                "sinc_lowpass": String(result.lowpassFilter),
            ])
        case .correctedPhase:
            guard let result = phaseContrast.parallaxCorrection else { return (nil, nil, nil, [:]) }
            let lowpass = result.qLowpassInvAngstrom.map { String($0) } ?? "off"
            let highpass = result.qHighpassInvAngstrom.map { String($0) } ?? "off"
            let provenance: [String: String] = [
                "source_product": "parallax_corrected_phase",
                "full_fit": String(result.usedFullFit),
                "q_lowpass_inv_a": lowpass,
                "q_highpass_inv_a": highpass,
            ]
            return (result.samplingAngstrom, result.samplingAngstrom, "A", provenance)
        case .depth:
            guard let result = phaseContrast.parallaxDepth, let depth = phaseContrast.selectedParallaxDepthAngstrom else {
                return (nil, nil, nil, [:])
            }
            let informationLimit = result.informationLimitInvAngstrom
                .map { String($0) } ?? "off"
            let provenance: [String: String] = [
                "source_product": "parallax_depth",
                "depth_angstrom": String(depth),
                "full_fit": String(result.usedFullFit),
                "information_limit_inv_a": informationLimit,
                "information_power": String(result.informationPower),
            ]
            return (result.samplingAngstrom, result.samplingAngstrom, "A", provenance)
        case .iterativePhase, .iterativeAmplitude,
             .iterativeProbePhase, .iterativeProbeAmplitude:
            guard let result = phaseContrast.singleslicePtychography else {
                return (nil, nil, nil, [:])
            }
            let sourceProduct: String
            switch phaseContrast.parallaxResultProduct {
            case .iterativePhase: sourceProduct = "ptychography_object_phase"
            case .iterativeAmplitude: sourceProduct = "ptychography_object_amplitude"
            case .iterativeProbePhase: sourceProduct = "ptychography_probe_phase"
            case .iterativeProbeAmplitude: sourceProduct = "ptychography_probe_amplitude"
            default: sourceProduct = "ptychography_object_phase"
            }
            let options = result.options
            return (
                result.objectSamplingRowAngstrom,
                result.objectSamplingColumnAngstrom,
                "A",
                [
                    "source_product": sourceProduct,
                    "engine": "singleslice",
                    "method": "gradient-descent",
                    "iterations": String(result.errorHistory.count),
                    "final_error": result.errorHistory.last.map { String($0) } ?? "",
                    "step_size": String(options.stepSize),
                    "normalization_minimum": String(options.normalizationMinimum),
                    "fix_probe": String(options.fixProbe),
                    "constrain_object_amplitude": String(options.constrainObjectAmplitude),
                    "pure_phase_object": String(options.purePhaseObject),
                    "fix_probe_com": String(options.fixProbeCenterOfMass),
                    "constrain_probe_amplitude": String(options.constrainProbeAmplitude),
                    "probe_amplitude_radius": String(options.probeAmplitudeRelativeRadius),
                    "probe_amplitude_width": String(options.probeAmplitudeRelativeWidth),
                ].merging(RecordedPtychographyProbe(result.probeAberrations).provenanceEntries) { $1 }
            )
        }
    }

    var currentResultValueUnits: String {
        resultPresentation.product?.valueUnits ?? currentScalarResultMetadata.valueUnits
    }

    var currentResultDisplayName: String {
        resultPresentation.product?.displayName ?? currentScalarResultMetadata.displayName
    }

    var currentResultKind: String {
        resultPresentation.product?.kind ?? currentScalarResultMetadata.kind
    }

    var currentResultPersistenceMetadata:
        (row: Double?, column: Double?, units: String?, provenance: [String: String]) {
        // v2.5 step 3b-7: the published product is the source; the legacy
        // chain below serves nothing once every site publishes (it does) and
        // goes with deletion condition 1.
        if let product = resultPresentation.product {
            var provenance = product.provenance
            provenance["display_domain"] = product.domain.rawValue
            if provenance["quantitative_status"] == nil {
                provenance["quantitative_status"] = product.quantitativeStatus.rawValue
            }
            if resultPresentation.product?.origin != .restoredFromSidecar,
               product.kind == "dpc_angle", product.valueUnits == "rad",
               provenance[ScalarResultMap.dpcAngleEncodingKey] == nil {
                provenance[ScalarResultMap.dpcAngleEncodingKey] =
                    ScalarResultMap.dpcAngleRadiansEncoding
            }
            return (product.sampling.row, product.sampling.column, product.sampling.units, provenance)
        }
        let base = currentScalarPersistenceMetadata
        var provenance = base.provenance
        provenance["display_domain"] = activeResultDomain.rawValue
        if provenance["quantitative_status"] == nil {
            provenance["quantitative_status"] = quantitativeStatus(
                for: currentResultKind, units: currentResultValueUnits
            ).rawValue
        }
        if resultPresentation.product?.origin != .restoredFromSidecar,
           navigation.analysisMode == .dpc, dpc.dpcDisplay == .angle,
           currentResultKind == "dpc_angle", currentResultValueUnits == "rad",
           provenance[ScalarResultMap.dpcAngleEncodingKey] == nil {
            provenance[ScalarResultMap.dpcAngleEncodingKey] =
                ScalarResultMap.dpcAngleRadiansEncoding
        }
        return (base.row, base.column, base.units, provenance)
    }
}

extension RecordedPtychographyProbe {
    /// The record of the probe a run started from (`SingleslicePtychographyResult.probeAberrations`).
    init(_ probe: PtychographyProbeAberrations) {
        self.init(
            defocusAngstrom: probe.defocusAngstrom, c12aAngstrom: probe.c12aAngstrom, c12bAngstrom: probe.c12bAngstrom,
            higherOrder: probe.higherOrder.map {
                Term(radialOrder: $0.radialOrder, angularOrder: $0.angularOrder, component: $0.component,
                     coefficientAngstrom: $0.coefficientAngstrom)
            }
        )
    }
}
