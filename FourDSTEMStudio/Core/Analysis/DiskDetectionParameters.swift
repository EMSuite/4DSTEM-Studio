//
//  DiskDetectionParameters.swift
//  The settings of the disk detection: their names, limits and defaults, what is recorded of them, and how a recorded run is compared with them.
//

import Foundation

package nonisolated enum SubpixelMode: String, CaseIterable, Identifiable, Sendable {
    case pixel     = "Pixel"
    case poly      = "Parabolic"
    case multicorr = "Fourier (multicorr)"
    package var id: String { rawValue }

    package var provenanceID: String {
        switch self {
        case .pixel: "pixel"
        case .poly: "poly"
        case .multicorr: "multicorr"
        }
    }
}

/// Which stage proposes a scan position's peaks (v3-plan §3a). `.learned` is a
/// CANDIDATE stage only — a heatmap peak-pick, on the Neural Engine — never a
/// measurement on its own: `DiskDetector.refine` (the classical detector's own
/// snap-to-maximum, parabola, edge rule, spacing and cap) is what turns either
/// class's candidates into accepted `BraggPeak`s. `.classical` finds its own
/// candidates by exhaustive correlation-maxima search and refines those.
package nonisolated enum DetectorClass: String, Sendable, CaseIterable, Identifiable {
    case classical = "Classical"
    case learned = "Neural net"
    package var id: String { rawValue }

    package var provenanceID: String {
        switch self {
        case .classical: "classical"
        case .learned: "learned"
        }
    }
}

/// Stable parameter identifiers shared by the numerical detector, UI, tests,
/// and persisted provenance. UI labels are deliberately defined here so a
/// control cannot drift away from the quantity consumed by the core.
package nonisolated enum DiskDetectionParameterID: String, CaseIterable, Sendable {
    case correlationPower = "corr_power"
    case patternSigma = "sigma_dp_px"
    case correlationSigma = "sigma_cc_px"
    case subpixel = "subpixel"
    case upsampleFactor = "upsample_factor"
    case minimumAbsoluteIntensity = "min_absolute_intensity"
    case minimumRelativeIntensity = "min_relative_intensity"
    case relativeReferencePeak = "relative_to_peak"
    case relativeReferenceMinimumRadius = "relative_reference_minimum_radius_px"
    case minimumPeakSpacing = "min_peak_spacing_px"
    case edgeBoundary = "edge_boundary_px"
    case maximumPeaks = "max_num_peaks"

    package var title: String {
        switch self {
        case .correlationPower: "Correlation power"
        case .patternSigma: "Pattern smoothing σ"
        case .correlationSigma: "Correlation smoothing σ"
        case .subpixel: "Subpixel localization"
        case .upsampleFactor: "Fourier upsampling"
        case .minimumAbsoluteIntensity: "Minimum absolute"
        case .minimumRelativeIntensity: "Minimum relative"
        case .relativeReferencePeak: "Reference peak"
        case .relativeReferenceMinimumRadius: "Reference outside"
        case .minimumPeakSpacing: "Minimum spacing"
        case .edgeBoundary: "Edge exclusion"
        case .maximumPeaks: "Maximum peaks"
        }
    }

    package var explanation: String {
        switch self {
        case .correlationPower:
            "Hybrid-correlation exponent: 1 is cross-correlation, 0 is phase-correlation, and intermediate values mix both."
        case .patternSigma:
            "Gaussian σ in detector pixels applied to each diffraction pattern before correlation. Excessive smoothing can merge nearby features."
        case .correlationSigma:
            "Gaussian σ in detector pixels applied to the correlation map before maxima selection. Zero disables this smoothing."
        case .subpixel:
            "Pixel is fastest; Parabolic is quick; Fourier multicorr, the default as in py4DSTEM, refines by matrix DFT for strain-grade localization."
        case .upsampleFactor:
            "Matrix-DFT upsampling used only by Fourier multicorr. Higher values refine the sampling at increased cost."
        case .minimumAbsoluteIntensity:
            "Minimum correlation-peak intensity on the absolute correlation scale. Zero disables this data- and kernel-dependent filter."
        case .minimumRelativeIntensity:
            "Minimum peak intensity as a fraction of the selected ranked reference peak. Zero disables the filter."
        case .relativeReferencePeak:
            "Intensity rank used by the relative filter. The UI calls the brightest candidate #1; the py4DSTEM-compatible stored parameter uses zero-based index 0."
        case .relativeReferenceMinimumRadius:
            "The relative filter's reference is the brightest candidate at least this many pixels from the brightest one, so a saturated direct beam does not set the scale wherever it sits. A flat plateau has maxima all over it: set at least its diameter. 0 keeps py4DSTEM's rule: the brightest candidate anywhere."
        case .minimumPeakSpacing:
            "Minimum center-to-center separation in detector pixels. When candidates are closer, the brighter one is retained."
        case .edgeBoundary:
            "Reject maxima whose centers lie within this many detector pixels of an edge. At least one pixel is needed for neighborhood testing."
        case .maximumPeaks:
            "Maximum number of accepted correlation maxima returned for each diffraction pattern."
        }
    }

    /// Recommended editor bounds. Dynamic detector-size and peak-rank bounds
    /// are supplied by `DiskDetectionContext` and `DiskDetectionParams`.
    package var editorRange: ClosedRange<Double>? {
        switch self {
        case .correlationPower: 0...1
        case .patternSigma, .correlationSigma: 0...10
        case .upsampleFactor: 4...64
        case .minimumRelativeIntensity: 0...1
        case .maximumPeaks: 1...500
        case .minimumAbsoluteIntensity, .subpixel, .relativeReferencePeak,
             .minimumPeakSpacing, .edgeBoundary, .relativeReferenceMinimumRadius: nil
        }
    }

    package var editorStep: Double? {
        switch self {
        case .correlationPower: 0.05
        case .patternSigma, .correlationSigma: 0.1
        case .upsampleFactor: 4
        case .minimumRelativeIntensity: 0.001
        case .maximumPeaks, .relativeReferencePeak, .minimumPeakSpacing,
             .edgeBoundary, .relativeReferenceMinimumRadius: 1
        case .minimumAbsoluteIntensity, .subpixel: nil
        }
    }
}

/// Compares the provenance a `BraggVectors` carries (`DiskDetectionParams.
/// provenance`, the sidecar's `mac4dstem_detection_provenance`) with the
/// parameters of a recorded `disk_detection` replay step
/// (`DiskDetectionParams.replayParameters` + the detector-class keys). The two
/// vocabularies name six keys differently (`sigma_dp_px` / `sigma_dp`, …), so
/// this table is the one place that says which is which. Used to decide
/// whether peaks restored from a sidecar are the peaks the recorded step made.
package nonisolated enum DiskDetectionRecordMatch {
    /// (provenance key, step key). Every pair is REQUIRED: a step or a
    /// provenance that lacks one cannot be verified, and unverified peaks are
    /// not adopted.
    package static let requiredKeys: [(provenance: String, step: String)] = [
        (DiskDetectionParameterID.correlationPower.rawValue, "corr_power"),
        (DiskDetectionParameterID.patternSigma.rawValue, "sigma_dp"),
        (DiskDetectionParameterID.correlationSigma.rawValue, "sigma_cc"),
        (DiskDetectionParameterID.subpixel.rawValue, "subpixel"),
        (DiskDetectionParameterID.upsampleFactor.rawValue, "upsample_factor"),
        (DiskDetectionParameterID.minimumAbsoluteIntensity.rawValue, "min_absolute_intensity"),
        (DiskDetectionParameterID.minimumRelativeIntensity.rawValue, "min_relative_intensity"),
        (DiskDetectionParameterID.relativeReferencePeak.rawValue, "relative_to_peak"),
        (DiskDetectionParameterID.relativeReferenceMinimumRadius.rawValue,
         "relative_reference_minimum_radius_px"),
        (DiskDetectionParameterID.minimumPeakSpacing.rawValue, "min_peak_spacing"),
        (DiskDetectionParameterID.edgeBoundary.rawValue, "edge_boundary"),
        (DiskDetectionParameterID.maximumPeaks.rawValue, "max_peaks"),
        ("kernel_source", "kernel_source"),
        ("kernel_mode", "kernel_mode"),
    ]
    /// Same name on both sides, compared only when the step carries it (a
    /// classical step written before the detector class was recorded does not).
    package static let optionalKeys = ["detector_class", "learned_threshold", "learned_model_sha256"]

    /// The provenance restated in the recorded step's vocabulary, so it can be
    /// compared with `DiskDetectionParams.replayParameters` /
    /// `ProductWorkflow.stalenessVerdict`. A required key the provenance lacks
    /// maps to "" — which differs from any recorded value — so an unverifiable
    /// provenance reads as changed, never as matching.
    package static func stepSignature(fromProvenance provenance: [String: String]) -> [String: String] {
        var signature = [String: String]()
        for pair in requiredKeys { signature[pair.step] = provenance[pair.provenance] ?? "" }
        for key in optionalKeys { if let value = provenance[key] { signature[key] = value } }
        return signature
    }

    /// The detection controls a recorded step was run with: the
    /// `DiskDetectionParams` the Bragg-disks inspector edits, plus the detector
    /// class and (learned only) pick threshold the Detector picker edits.
    package struct Controls: Equatable, Sendable {
        package var params: DiskDetectionParams
        package var detectorClass: DetectorClass
        /// Nil for a classical step, or a learned one that recorded none.
        package var learnedThreshold: Float?

        package init(params: DiskDetectionParams, detectorClass: DetectorClass, learnedThreshold: Float?) {
            self.params = params
            self.detectorClass = detectorClass
            self.learnedThreshold = learnedThreshold
        }
    }

    /// The reverse of `DiskDetectionParams.replayParameters` (+ the detector
    /// class keys): the controls a recorded `disk_detection` step was run with,
    /// so peaks restored from a sidecar can seed the inspector with the
    /// settings they were detected with instead of detector defaults.
    /// Unlike `ReplayPlan.parse` this is not a replay: a step whose kernel was
    /// measured still names the controls its peaks were detected with, so the
    /// kernel keys are not judged here (there is no control for them — the
    /// kernel is built, not set). Nil when any control value is missing or
    /// malformed, so a partial seed never happens. `String(Float)` round-trips
    /// exactly, so the seeded controls restate the recorded step key for key.
    package static func controls(fromStepParameters p: [String: String]) -> Controls? {
        func float(_ key: String) -> Float? {
            guard let text = p[key], let value = Float(text), value.isFinite else { return nil }
            return value
        }
        func int(_ key: String) -> Int? { p[key].flatMap { Int($0) } }
        guard let corrPower = float("corr_power"), let sigmaDP = float("sigma_dp"),
              let sigmaCC = float("sigma_cc"),
              let subpixel = SubpixelMode.allCases.first(where: { $0.provenanceID == p["subpixel"] }),
              let upsample = int("upsample_factor"),
              let minAbsolute = float("min_absolute_intensity"),
              let minRelative = float("min_relative_intensity"),
              let relativeTo = int("relative_to_peak"),
              let radius = float("relative_reference_minimum_radius_px"), radius >= 0,
              let spacing = float("min_peak_spacing"), let edge = int("edge_boundary"),
              let maxPeaks = int("max_peaks") else { return nil }
        var params = DiskDetectionParams()
        params.corrPower = corrPower
        params.sigmaDP = sigmaDP
        params.sigmaCC = sigmaCC
        params.subpixel = subpixel
        params.upsampleFactor = upsample
        params.minAbsoluteIntensity = minAbsolute
        params.minRelativeIntensity = minRelative
        params.relativeToPeak = relativeTo
        params.relativeReferenceMinimumRadiusPx = radius
        params.minPeakSpacing = spacing
        params.edgeBoundary = edge
        params.maxNumPeaks = maxPeaks
        // Absent means classical, as in `ReplayPlan.parse`.
        switch p["detector_class"] {
        case nil, DetectorClass.classical.provenanceID?:
            return Controls(params: params, detectorClass: .classical, learnedThreshold: nil)
        case DetectorClass.learned.provenanceID?:
            return Controls(params: params, detectorClass: .learned, learnedThreshold: float("learned_threshold"))
        default:
            return nil
        }
    }

    /// The step keys whose values differ from the provenance's, sorted; empty
    /// means the provenance is the recorded step's. An empty provenance
    /// mismatches every required key.
    package static func mismatches(
        provenance: [String: String], stepParameters: [String: String]
    ) -> [String] {
        let signature = stepSignature(fromProvenance: provenance)
        var differing = [String]()
        for pair in requiredKeys {
            let recorded = stepParameters[pair.step]
            if recorded == nil || signature[pair.step] != recorded { differing.append(pair.step) }
        }
        for key in optionalKeys {
            if let recorded = stepParameters[key], signature[key] != recorded { differing.append(key) }
        }
        return differing.sorted()
    }
}

package nonisolated struct DiskDetectionContext: Sendable, Equatable {
    package let qy: Int
    package let qx: Int
    package let probeRadius: Float?

    package var detectorMinimum: Int { min(qx, qy) }
    package var maximumEdgeBoundary: Int { max(1, (detectorMinimum - 1) / 2) }

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
    package nonisolated init(qy: Int, qx: Int, probeRadius: Float?) {
        self.qy = qy
        self.qx = qx
        self.probeRadius = probeRadius
    }
}

package nonisolated enum DiskDetectionValidationSeverity: Sendable, Equatable {
    case warning
    case error
}

package nonisolated struct DiskDetectionValidationIssue: Sendable, Equatable {
    package let field: DiskDetectionParameterID
    package let severity: DiskDetectionValidationSeverity
    package let message: String

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
    package nonisolated init(field: DiskDetectionParameterID, severity: DiskDetectionValidationSeverity, message: String) {
        self.field = field
        self.severity = severity
        self.message = message
    }
}

/// Detection parameters, mirroring find_Bragg_disks. Defaults follow
/// py4DSTEM where scale-free; AppState adapts the pixel-scaled ones
/// (minPeakSpacing, edgeBoundary) to the detector size on dataset load.
package nonisolated struct DiskDetectionParams: Equatable, Sendable {
    package static let algorithmID = "py4dstem_find_bragg_disks_native_v1"

    package var corrPower: Float = 1              // 1 = cross, 0 = phase correlation
    package var sigmaDP: Float = 0                // gaussian smoothing before correlation
    package var sigmaCC: Float = 2                // gaussian smoothing of CC before maxima
    package var subpixel: SubpixelMode = .multicorr   // py4DSTEM's default (diskdetection.py:31); the parabolic fit until 5.3.0
    package var upsampleFactor: Int = 16
    package var minAbsoluteIntensity: Float = 0
    // py4DSTEM's find_Bragg_disks default (diskdetection.py:34). Until 5.3.0 the app's default was 0.0015, chosen on one
    // dataset; a default is the reference's, and a dataset with weak reflections (or a denoised one with a smooth floor)
    // gets its own value after a look at the detected disks on one pattern.
    package var minRelativeIntensity: Float = 0.005
    package var relativeToPeak: Int = 0
    /// The reference the relative threshold is measured against is the
    /// brightest maximum at least this far from the brightest one, in
    /// detector pixels — from the direct beam wherever descan put it, not
    /// from the array centre; 0 keeps py4DSTEM's rule (the brightest
    /// anywhere, which is the direct beam). A saturated plateau is a field
    /// of tied maxima and "the brightest" is one point on it, so the radius
    /// should cover the plateau's diameter, the bound on how far apart two
    /// of its maxima can be (measured 2026-09-15 on a 12-px plateau: 6.5 px). MEASURED (Thronsen step 3, 2026-09-15):
    /// their preprocessed patterns carry a saturated direct-beam plateau, so
    /// "0.5 % of the maximum" was 0.5 % of a plateau and the T1 reflections
    /// at 1–5 % of it were kept only at 0.2 %; against the brightest Bragg
    /// peak instead, the same fraction means the same thing on every pattern.
    package var relativeReferenceMinimumRadiusPx: Float = 0
    package var minPeakSpacing: Float = 60
    package var edgeBoundary: Int = 20
    package var maxNumPeaks: Int = 70

    /// py4DSTEM's literal spacing/edge defaults target roughly 512-pixel
    /// patterns. Preserve its scale-free defaults while keeping the spatial
    /// filters useful on smaller detectors.
    ///
    /// `probeRadius` is the fitted probe radius in detector pixels, when it is
    /// known. Pass it whenever it is available — it is what makes
    /// `minPeakSpacing` physically meaningful.
    ///
    /// DEVIATION from py4DSTEM: py4DSTEM's `minPeakSpacing` default is 60 px,
    /// and rescaling that by detector size (`qMin / 8`, which reproduces ~60 on
    /// a 512 px detector) is wrong in principle and measurably wrong in
    /// practice. Bragg spacing is set by camera length, accelerating voltage
    /// and d-spacing — it does not scale with the detector. Measured on the
    /// training set with archived `tools/bragg-spacing-probe/` (40 patterns each,
    /// peaks detected under each rule):
    ///
    /// | dataset | probe r | true nearest-neighbour | qMin/8 | 1.0·r |
    /// |---|---|---|---|---|
    /// | downsample_Si_SiGe_exp | 5.03 px | 14.9 px | 16 px → 487 peaks | 5 px → 989 |
    /// | Particle_1…bin8 | 10.6 px | 12.7 px | 16 px → 455 | 11 px → 769 |
    /// | sim_Au_data_all_binned | 6.1 px | 21.4 px | 16 px → 547 | 6 px → 547 |
    ///
    /// On the first two the detector-scaled gate lands *above* the lattice —
    /// 96.9% and 94.4% of genuine peaks have a neighbour closer than it — so it
    /// suppresses the shortest g-vectors, which are exactly the ones that
    /// define the strain basis. Si_SiGe's yield halved to a median 12
    /// peaks/pattern and the basis fit became unsolvable ("No well-conditioned
    /// lattice explains at least half of the detected peak population"). On
    /// sim_Au, whose lattice is coarser than the gate, the rule changes
    /// nothing — its parity records are unaffected.
    ///
    /// The probe radius is the right scale because this filter exists to stop
    /// one disk producing two maxima, not to enforce a lattice period. 1.0·r
    /// was chosen over 1.5·r and 2.0·r, which both regress Particle_1 back to
    /// ~455 peaks (its disks overlap — they sit closer together than one probe
    /// diameter), and over 0.75·r, which admits ~8% more peaks on Particle_1
    /// that cannot be distinguished from duplicate maxima.
    ///
    /// Without a probe radius the old detector-scaled value is retained: it is
    /// only a transient placeholder, since detection needs a probe kernel and
    /// therefore a radius before it can run at all.
    package static func detectorAdapted(
        qy: Int, qx: Int, probeRadius: Float? = nil
    ) -> DiskDetectionParams {
        var params = DiskDetectionParams()
        let qMin = Float(min(qx, qy))
        let detectorScaled = max(4, (qMin / 8).rounded())
        if let probeRadius, probeRadius.isFinite, probeRadius > 0 {
            // Clamped so this can only ever *loosen* the gate, never tighten
            // it. All four training datasets have r < qMin/8, so the clamp is
            // inactive on every dataset the rule was measured against — but a
            // large convergence semi-angle puts r above it, and there the
            // unclamped rule would suppress more than the value it replaced.
            // A 300 kV, 25 mrad probe on a 128 px detector reaches r ≈ 60 px,
            // which is below the `detectorMinimum / 2` validation warning and
            // would therefore have silently returned ~1 peak per pattern.
            // Only the loosening direction is evidenced, so only that is taken.
            params.minPeakSpacing = min(max(4, probeRadius.rounded()), detectorScaled)
        } else {
            params.minPeakSpacing = detectorScaled
        }
        params.edgeBoundary = max(2, Int(qMin / 24))
        return params
    }

    package func validationIssues(in context: DiskDetectionContext) -> [DiskDetectionValidationIssue] {
        var issues: [DiskDetectionValidationIssue] = []
        func error(_ field: DiskDetectionParameterID, _ message: String) {
            issues.append(.init(field: field, severity: .error, message: message))
        }
        func warning(_ field: DiskDetectionParameterID, _ message: String) {
            issues.append(.init(field: field, severity: .warning, message: message))
        }

        if !corrPower.isFinite || !(0...1).contains(corrPower) {
            error(.correlationPower, "Correlation power must be finite and between 0 and 1.")
        }
        if !sigmaDP.isFinite || sigmaDP < 0 {
            error(.patternSigma, "Pattern smoothing σ must be finite and non-negative.")
        }
        if !sigmaCC.isFinite || sigmaCC < 0 {
            error(.correlationSigma, "Correlation smoothing σ must be finite and non-negative.")
        }
        if subpixel == .multicorr && upsampleFactor <= 2 {
            error(.upsampleFactor, "Fourier multicorr requires an upsampling factor greater than 2.")
        }
        if !minAbsoluteIntensity.isFinite || minAbsoluteIntensity < 0 {
            error(.minimumAbsoluteIntensity, "Minimum absolute intensity must be finite and non-negative.")
        }
        if !minRelativeIntensity.isFinite || !(0...1).contains(minRelativeIntensity) {
            error(.minimumRelativeIntensity, "Minimum relative intensity must be a fraction between 0 and 1.")
        }
        if maxNumPeaks < 1 {
            error(.maximumPeaks, "Maximum peaks must be at least 1.")
        }
        if relativeToPeak < 0 || relativeToPeak >= maxNumPeaks {
            error(.relativeReferencePeak, "The relative reference rank must be smaller than the maximum peak count.")
        }
        if !minPeakSpacing.isFinite || minPeakSpacing < 0 {
            error(.minimumPeakSpacing, "Minimum spacing must be finite and non-negative.")
        }
        if context.qx < 3 || context.qy < 3 {
            error(.edgeBoundary, "Disk detection requires detector dimensions of at least 3 × 3 pixels.")
        } else if edgeBoundary < 1 || edgeBoundary > context.maximumEdgeBoundary {
            error(.edgeBoundary, "Edge exclusion must be between 1 and \(context.maximumEdgeBoundary) pixels for this detector.")
        }
        if minPeakSpacing >= Float(context.detectorMinimum) / 2 {
            warning(.minimumPeakSpacing, "This spacing is at least half the detector width and will usually retain only one peak.")
        }
        if let radius = context.probeRadius, radius.isFinite, radius > 0 {
            if sigmaDP > radius {
                warning(.patternSigma, "Pattern smoothing exceeds the measured probe radius and may erase disk separation.")
            }
            if sigmaCC > radius {
                warning(.correlationSigma, "Correlation smoothing exceeds the measured probe radius and may merge maxima.")
            }
        }
        return issues
    }

    package func provenance(kernel: ProbeKernel, qy: Int, qx: Int) -> [String: String] {
        [
            "detection_algorithm": Self.algorithmID,
            // The learned path overwrites this with its own class (C7 session 2).
            "detector_class": DetectorClass.classical.provenanceID,
            DiskDetectionParameterID.correlationPower.rawValue: String(corrPower),
            DiskDetectionParameterID.patternSigma.rawValue: String(sigmaDP),
            DiskDetectionParameterID.correlationSigma.rawValue: String(sigmaCC),
            DiskDetectionParameterID.subpixel.rawValue: subpixel.provenanceID,
            DiskDetectionParameterID.upsampleFactor.rawValue: String(upsampleFactor),
            DiskDetectionParameterID.minimumAbsoluteIntensity.rawValue: String(minAbsoluteIntensity),
            DiskDetectionParameterID.minimumRelativeIntensity.rawValue: String(minRelativeIntensity),
            DiskDetectionParameterID.relativeReferencePeak.rawValue: String(relativeToPeak),
            DiskDetectionParameterID.relativeReferenceMinimumRadius.rawValue: String(relativeReferenceMinimumRadiusPx),
            DiskDetectionParameterID.minimumPeakSpacing.rawValue: String(minPeakSpacing),
            DiskDetectionParameterID.edgeBoundary.rawValue: String(edgeBoundary),
            DiskDetectionParameterID.maximumPeaks.rawValue: String(maxNumPeaks),
            "kernel_source": kernel.source.provenanceID,
            "kernel_mode": kernel.mode.provenanceID,
            "kernel_probe_radius_px": String(kernel.probeRadius),
            "kernel_trench_inner_px": String(kernel.trenchRadii.inner),
            "kernel_trench_outer_px": String(kernel.trenchRadii.outer),
            "detector_qy": String(qy),
            "detector_qx": String(qx),
        ]
    }

    /// The recipe step's parameters for a classical `disk_detection` run —
    /// exactly the keys `ReplayPlan` reads back (`ReplayPlanTests` pins the
    /// set). Moved out of `AppState.runDiskDetection` in C7 session 3; the
    /// learned class appends its own keys (`LearnedDetectionSession`).
    package func replayParameters(kernel: ProbeKernel) -> [String: String] {
        [
            "corr_power": String(corrPower),
            "sigma_dp": String(sigmaDP),
            "sigma_cc": String(sigmaCC),
            "subpixel": subpixel.provenanceID,
            "upsample_factor": String(upsampleFactor),
            "min_absolute_intensity": String(minAbsoluteIntensity),
            "min_relative_intensity": String(minRelativeIntensity),
            "relative_to_peak": String(relativeToPeak),
            "relative_reference_minimum_radius_px": String(relativeReferenceMinimumRadiusPx),
            "min_peak_spacing": String(minPeakSpacing),
            "edge_boundary": String(edgeBoundary),
            "max_peaks": String(maxNumPeaks),
            // The kernel class is a detection parameter even though this
            // struct does not carry it: the thresholds above were tuned
            // against ITS correlation response, and a replay that regenerated
            // a different class of kernel would silently move every peak
            // (Gate A finding C3, 2026-08-25). Vocabulary shared with result
            // provenance ("synthetic" / "measured_roi").
            "kernel_source": kernel.source.provenanceID,
            "kernel_mode": kernel.mode.provenanceID,
            "kernel_probe_path": kernel.probePath ?? "",
        ]
    }

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
    package nonisolated init(corrPower: Float = 1, sigmaDP: Float = 0, sigmaCC: Float = 2, subpixel: SubpixelMode = .multicorr, upsampleFactor: Int = 16, minAbsoluteIntensity: Float = 0, minRelativeIntensity: Float = 0.005, relativeToPeak: Int = 0, minPeakSpacing: Float = 60, edgeBoundary: Int = 20, maxNumPeaks: Int = 70) {
        self.corrPower = corrPower
        self.sigmaDP = sigmaDP
        self.sigmaCC = sigmaCC
        self.subpixel = subpixel
        self.upsampleFactor = upsampleFactor
        self.minAbsoluteIntensity = minAbsoluteIntensity
        self.minRelativeIntensity = minRelativeIntensity
        self.relativeToPeak = relativeToPeak
        self.minPeakSpacing = minPeakSpacing
        self.edgeBoundary = edgeBoundary
        self.maxNumPeaks = maxNumPeaks
    }
}
