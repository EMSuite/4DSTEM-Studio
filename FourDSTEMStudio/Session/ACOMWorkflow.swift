import Foundation
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
#endif

/// Which ACOM result map to display.
package enum ACOMDisplayMode: String, CaseIterable, Identifiable {
    case ipfZ = "IPF · Z"
    case reliability = "Reliability"
    case disorientation = "Symmetry FZ angle"
    case inPlane = "In-plane angle"
    case phi1 = "Euler φ₁"
    case Phi = "Euler Φ"
    case phi2 = "Euler φ₂"
    case score = "Score"
    /// 1 where the best match is the template's mirror image (`OrientationResult.mirrored`), 0 elsewhere (DiffractoKit 0.9).
    case mirrored = "Mirrored match"
    package var id: String { rawValue }

    /// The in-plane map publishes each win's angle relative to its matched
    /// template; a mirrored win (Mirrored: Yes) is relative to the mirror
    /// image, carrying py4DSTEM's +π — so angles across a mirror boundary are
    /// not comparable (open-items, ACOM residual (v); owner card S2 a).
    package static let inPlaneConventionNote =
        "Angle relative to the matched template — a mirrored match (Mirrored: Yes) is measured from the mirror image (py4DSTEM's convention), so angles across a mirror boundary don't compare."
}

package enum ACOMQualityPreset: String, CaseIterable, Identifiable {
    case fast = "Fast"
    case balanced = "Balanced"
    case best = "Best"

    package var id: String { rawValue }

    package var templateCount: Int {
        switch self {
        case .fast: 96
        case .balanced: 200
        case .best: 400
        }
    }

    /// A monoclinic phase's library is 4x the preset's (item B2, 2026-10-14): at 200 templates the
    /// quarter-sphere zone of a 15 A cell is sampled every 7.7 deg and only 86.5 % of synthetic beta''
    /// draws came back within that step (item B, P2); 4x halves the spacing. Cubic, hexagonal and
    /// Unreduced libraries are the preset's count.
    package static let monoclinicLibraryMultiplier = 4

    package func templateCount(for symmetry: ACOMCrystalSymmetry) -> Int {
        symmetry == .monoclinic ? templateCount * Self.monoclinicLibraryMultiplier : templateCount
    }

    package var detail: String {
        switch self {
        case .fast: "96 templates · rapid screening"
        case .balanced: "200 templates · recommended"
        // Not "finest": measured 2026-09-15, a larger bank oriented WORSE
        // (48 wrong of 136 at 1 000 templates against 40 at 200), so more
        // templates are a cost, not a quality. `open-items.md`, ACOM.
        case .best: "400 templates · finer bank; not measured to orient better"
        }
    }
}

package enum ACOMRunScope: String, CaseIterable, Identifiable {
    case preview = "Preview"
    case selectedRegion = "Region"
    case fullScan = "Full scan"

    package var id: String { rawValue }

    package var resultQualifier: String {
        switch self {
        case .preview: "preview"
        case .selectedRegion: "region"
        case .fullScan: "full"
        }
    }
}

/// Provenance of the reciprocal scale actually used for one ACOM run.
/// `exploratory` is a tunable alignment aid, not physical calibration.
package enum ACOMQScaleProvenance: String, Sendable {
    case exploratory = "exploratory"
    case importedFile = "imported_file"
    case sessionSidecar = "session_sidecar"
    case measuredInApp = "measured_in_app"
    case manual = "manual"
    case mixed = "mixed_sources"

    package var isPhysical: Bool { self != .exploratory }

    package var displayName: String {
        switch self {
        case .exploratory: "Exploratory"
        case .importedFile: "Physical · imported file"
        case .sessionSidecar: "Physical · session"
        case .measuredInApp: "Physical · measured in app"
        case .manual: "Physical · manual"
        case .mixed: "Physical · mixed sources"
        }
    }

    package init(_ provenance: CalibrationValueProvenance?) {
        switch provenance {
        case .importedFile: self = .importedFile
        case .sessionSidecar: self = .sessionSidecar
        case .measuredInApp: self = .measuredInApp
        case .manual, nil: self = .manual
        case .mixed: self = .mixed
        // "Fit anyway" is a mark on the ELLIPSE's provenance, not a statement
        // about the Q scale it never touches — a Q measured in the app is
        // still simply measured.
        case .fitAnyway: self = .measuredInApp
        }
    }
}

package struct ACOMScaleSemantics: Sendable, Equatable {
    package let invAngstromPerPixel: Double
    package let provenance: ACOMQScaleProvenance

    package var interpretation: String {
        provenance.isPhysical ? "physical" : "exploratory"
    }

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal).
    package nonisolated init(invAngstromPerPixel: Double, provenance: ACOMQScaleProvenance) {
        self.invAngstromPerPixel = invAngstromPerPixel
        self.provenance = provenance
    }
}

/// How well ACOM's orientations are known, stated once: the Orientation room's note and the badge on an angle map both read it,
/// so they cannot disagree (#539).
package nonisolated enum ACOMAccuracy {
    private static let worstCase = "13.6° off on ⟨122⟩"
    private static let otherPhases = "ot measured for other phases"

    package static let note = "Orientation accuracy, measured on aluminium at 200 templates: exact to the bank's spacing on most "
        + "zone axes, up to 1.9° off on ⟨011⟩ and \(worstCase). N\(otherPhases); more templates measured worse."

    /// Why no angle map is called Quantitative. nil once the accuracy is measured and good enough to claim.
    package static let angleReason: String? =
        "Orientation angles are up to \(worstCase) for aluminium and n\(otherPhases)."
}

/// Immutable scientific contract captured when a map finishes. Export and
/// session persistence use this snapshot, never whichever controls happen to
/// be visible later.
package struct ACOMRunSemantics: Sendable, Equatable {
    package let materialModelID: String
    package let materialDescription: String
    package let scale: ACOMScaleSemantics
    package let materialProvenance: [String: String]
    /// The origin-fit keys (`origin_reference`, residual, excluded fraction)
    /// as they stood WHEN THE MAP WAS COMPUTED — this type used to lack that
    /// snapshot (unlike `StrainProduct`), so the export could read the live
    /// calibration and describe an origin the map was never computed against
    /// (Gate B finding).
    package let originProvenance: [String: String]
    /// What the app flagged about the run's input (its origin, its disk detection) when it started; empty when nothing (#414).
    package let qualityReasons: [String]

    package init(
        materialModelID: String, materialDescription: String,
        scale: ACOMScaleSemantics,
        materialProvenance: [String: String] = [:],
        originProvenance: [String: String] = [:],
        qualityReasons: [String] = []
    ) {
        self.materialModelID = materialModelID
        self.materialDescription = materialDescription
        self.scale = scale
        self.materialProvenance = materialProvenance
        self.originProvenance = originProvenance
        self.qualityReasons = qualityReasons
    }

    package func productStatus(for kind: String) -> ProductQuantitativeStatus {
        productVerdict(for: kind).status
    }

    /// The badge of one of this run's maps and why. An angle map needs a calibrated Q scale, a sound origin, a clean disk
    /// detection and a known accuracy.
    package func productVerdict(for kind: String) -> ProductQuantitativeVerdict {
        guard scale.provenance.isPhysical else {
            return ProductQuantitativeVerdict(status: .exploratory, reasons: [
                "The Q scale was not calibrated. Set it in Prepare, then run this again."])
        }
        if kind.contains("ipf") { return ProductQuantitativeVerdict(status: .categorical) }
        if kind.contains("reliability") || kind.contains("score") {
            return ProductQuantitativeVerdict(status: .relative)
        }
        return ProductQuantitativeVerdict(reasons: qualityReasons + [ACOMAccuracy.angleReason].compactMap { $0 })
    }

    package var provenance: [String: String] {
        var result = materialProvenance
        // The snapshot wins over any same-named material key: it is the
        // compute-time fact, and nothing in a material's provenance names an
        // origin.
        result.merge(originProvenance) { _, snapshot in snapshot }
        result.merge([
            "material_model_id": materialModelID,
            "material_model": materialDescription,
            "q_inv_angstrom_per_pixel": String(scale.invAngstromPerPixel),
            "q_scale_provenance": scale.provenance.rawValue,
            "interpretation": scale.interpretation,
            "method_citation": "Ophus et al., Microsc. Microanal. 28 (2022) 390 (py4DSTEM ACOM)",
            // The frame and convention of the Euler angles (`ACOMEulerFrame`). Absent on a product written before
            // 2026-10-31: those angles are in the matcher's frame, and `ACOMEulerFrame.py4DSTEM(fromMatcher:)` converts them.
            ACOMEulerFrame.provenanceKey: ACOMEulerFrame.py4DSTEMMarker,
            "euler_convention": ACOMEulerFrame.conventionText,
            "euler_lab_frame": ACOMEulerFrame.labFrameText,
            "euler_orix": ACOMEulerFrame.orixText,
            "scan_axes": ACOMEulerFrame.scanAxesText,
        ]) { _, current in current }
        return result
    }
}
