//
//  StrainProduct.swift
//  Role: S8's seam (the archived notes §7) — the one owner of the
//        strain analysis product and its run controls. Held by AppState with
//        no forwarding properties; views read `strain.…`.
//
//  What lives here: the retained whole-scan map (#28 — it survives task
//  navigation), the displayed component, the last failure cause (#8), and the
//  reference/basis run controls. What deliberately does NOT live here: the
//  displayed image derivation — `resultImage`/`resultColormap` are shared
//  display state across every analysis mode, so the seam signals presentation
//  changes through `onPresentationChange` and AppState re-derives.
//

import Foundation
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
#endif
import Observation

package enum StrainReferenceMode: String, CaseIterable, Identifiable {
    case wholeScan = "Whole-scan median"
    case selectedRegion = "Current real-space ROI"
    package var id: String { rawValue }
}

/// Why the last strain run produced nothing.
///
/// Backlog #8: one message used to name two unrelated remedies ("adjust the
/// thresholds in the Bragg panel **or** the reference/basis selection"), which
/// left the user guessing which of two different tasks to go back to. These are
/// genuinely different failures with different fixes, so they are distinguished
/// and each names exactly one control.
package enum StrainFailureCause: Equatable {
    /// Too few peaks per position for any lattice to exist. Detection problem.
    case starvedInput(medianPeaks: Double, emptyPercent: Int)
    /// A healthy peak population that no single lattice explains. Reference or
    /// basis problem.
    case illConditionedBasis

    /// A 2D basis needs the direct beam plus two non-collinear g-vectors, so a
    /// position with fewer than three peaks cannot be indexed at all. A median
    /// below four means at least half the scan is at or under that floor, which
    /// is a detection failure however the reference is chosen. Positions with
    /// no peaks at all are the same problem stated more starkly.
    package static func classify(medianPeaks: Double, emptyPercent: Int) -> StrainFailureCause {
        (medianPeaks < 4 || emptyPercent > 25)
            ? .starvedInput(medianPeaks: medianPeaks, emptyPercent: emptyPercent)
            : .illConditionedBasis
    }
}

package enum StrainBasisMode: String, CaseIterable, Identifiable {
    case automatic = "Automatic"
    case manual = "Manual g₁ / g₂"
    package var id: String { rawValue }
}

@Observable
@MainActor
package final class StrainProduct {

    // Explicit so the default initializer is `package` (synthesized ones are internal).
    package nonisolated init() {}

    /// The retained whole-scan product. Only `publish`/`clear` may replace it,
    /// so a map can never appear without its failure state being reconciled.
    package private(set) var map: StrainMap?

    /// The displayed component. Selecting one must re-derive the displayed
    /// image, which is AppState's shared display state — hence the callback,
    /// not a direct write into the facade.
    package var component: StrainComponent = .exx {
        didSet { onPresentationChange?() }
    }

    /// Why the last strain run failed, so the Strain panel can offer the one
    /// control that fixes it. Cleared on success and on dataset activation.
    package private(set) var failureCause: StrainFailureCause?

    /// The origin provenance **as it was when this map was computed**, not as
    /// it is when someone presses Save.
    ///
    /// Reading the LIVE calibration at export time instead would let a strain
    /// map computed against fitted maps, followed by an aperture drag (which
    /// nulls `calibration.origin` while leaving `strain.map` alone) and then
    /// export, claim a residual and an excluded fraction for an origin the
    /// map never used — or the reverse: a product computed with no origin at
    /// all, exported after a later Calibrate Origin, would carry a full set
    /// of origin-fit keys it never earned. Snapshotting at publish is what
    /// makes the keys a statement about the map rather than about the moment
    /// of saving.
    package private(set) var originProvenance: [String: String] = [:]

    /// Whether this map was computed with no ellipse correction (#266, Paul 15 Nov: the map stays Quantitative and its badge
    /// says the ellipse is missing). Snapshotted at publish for the same reason as `originProvenance`.
    package private(set) var computedWithoutEllipse = false

    /// What the app flagged about this map's input when it was computed (its origin, its disk detection); empty when nothing.
    /// The badge is Quantitative only when it is empty (#414, #539). Snapshotted for the same reason as `originProvenance`.
    package private(set) var qualityReasons: [String] = []

    /// The origin and ellipse the map was computed with, and the basis a manual run indexed with (nil for an automatic one): what a
    /// saved session needs to say whether the map still applies, and to put its controls back (#576).
    package private(set) var calibrationStamp: PhaseMappingProduct.CalibrationStamp?
    package private(set) var inputBasis: (g1: (x: Float, y: Float), g2: (x: Float, y: Float))?

    // Run controls. `clear()` leaves them (a reopen of the same file keeps
    // them); another dataset resets them (`resetSettingsForNewDataset`), and a
    // replayed recipe overwrites them explicitly before running.
    package var referenceMode: StrainReferenceMode = .wholeScan
    package var basisMode: StrainBasisMode = .automatic
    package var g1X: Float = 10
    package var g1Y: Float = 0
    package var g2X: Float = 0
    package var g2Y: Float = 10

    /// Installed once by AppState; both sides hold weakly-captured state
    /// (the `DatasetResidency` callback shape).
    @ObservationIgnored package var onPresentationChange: (() -> Void)?

    /// The manual basis exactly as `StrainMapper.compute` takes it, or nil
    /// when the automatic (consensus) basis should re-derive.
    package var manualInitialBasis: (g1: (x: Float, y: Float), g2: (x: Float, y: Float))? {
        basisMode == .manual ? (g1: (x: g1X, y: g1Y), g2: (x: g2X, y: g2Y)) : nil
    }

    /// C4(b): the replay signature current settings would record — only the
    /// two INPUT keys the run's `recordReplayStep(kind: "strain", ...)` also
    /// writes. `resolved_g1/g2_*` are fit OUTPUTS, deliberately excluded: a
    /// staleness check that compared them would call a map stale for having
    /// been computed at all. The calibration the run consumed is judged by the
    /// lineage (`AppState.currentReplaySignature`, D068), not here.
    package var currentReplaySignature: [String: String] {
        [
            "reference_mode": referenceMode == .wholeScan ? "whole-scan" : "selected-region",
            "basis_mode": basisMode == .manual ? "manual" : "consensus",
        ]
    }

    /// The recipe step a strain run records (`ReplayContract`'s strain row):
    /// the run's modes, the RESOLVED basis, and for a manual run the INPUT basis
    /// it indexed with. Tokens are the result-provenance vocabulary
    /// ("consensus"/"manual", "selected-region"/"whole-scan"), not Swift case
    /// names — the two carriers share keys and must share values. Built here so
    /// the contract test reads the same writer the run does.
    package nonisolated static func recordedParameters(
        referenceMaskApplied: Bool, automaticBasis: Bool,
        resolvedG1: (x: Float, y: Float), resolvedG2: (x: Float, y: Float),
        inputBasis: (g1: (x: Float, y: Float), g2: (x: Float, y: Float))?
    ) -> [String: String] {
        var parameters: [String: String] = [
            "reference_mode": referenceMaskApplied ? "selected-region" : "whole-scan",
            "basis_mode": automaticBasis ? "consensus" : "manual",
            "resolved_g1_x": String(resolvedG1.x), "resolved_g1_y": String(resolvedG1.y),
            "resolved_g2_x": String(resolvedG2.x), "resolved_g2_y": String(resolvedG2.y),
        ]
        if let inputBasis {
            parameters["input_g1_x"] = String(inputBasis.g1.x); parameters["input_g1_y"] = String(inputBasis.g1.y)
            parameters["input_g2_x"] = String(inputBasis.g2.x); parameters["input_g2_y"] = String(inputBasis.g2.y)
        }
        return parameters
    }

    /// Publish a computed map. An automatic run adopts its resolved basis into
    /// the manual fields so switching the basis picker to Manual starts from
    /// the lattice that actually fit.
    package func publish(_ newMap: StrainMap, originProvenance: [String: String] = [:], withoutEllipse: Bool = false,
                         qualityReasons: [String] = [], calibration: PhaseMappingProduct.CalibrationStamp? = nil,
                         inputBasis: (g1: (x: Float, y: Float), g2: (x: Float, y: Float))? = nil) {
        failureCause = nil
        map = newMap
        calibrationStamp = calibration
        self.inputBasis = inputBasis
        self.originProvenance = originProvenance
        computedWithoutEllipse = withoutEllipse
        self.qualityReasons = qualityReasons
        if basisMode == .automatic {
            g1X = newMap.refG1.x; g1Y = newMap.refG1.y
            g2X = newMap.refG2.x; g2Y = newMap.refG2.y
        }
    }

    /// Record why the run published nothing. The previous map is retained —
    /// a failed re-run must not destroy the product on screen.
    package func recordFailure(_ cause: StrainFailureCause) {
        failureCause = cause
    }

    /// Dataset activation: the product and the failure state die with the
    /// dataset; the run controls are `resetSettingsForNewDataset`'s.
    package func clear() {
        map = nil
        failureCause = nil
    }

    /// Another dataset opened (#538): the run controls back to their defaults. The basis is in the previous detector's
    /// pixels (an automatic run writes its lattice there). The displayed component is a display choice and stays.
    package func resetSettingsForNewDataset() {
        let fresh = StrainProduct()
        referenceMode = fresh.referenceMode
        basisMode = fresh.basisMode
        g1X = fresh.g1X; g1Y = fresh.g1Y
        g2X = fresh.g2X; g2Y = fresh.g2Y
    }
}
