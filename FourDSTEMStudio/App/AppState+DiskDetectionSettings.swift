//
//  AppState+DiskDetectionSettings.swift
//  The disk detection settings against the data they apply to: defaults from the measured probe, validity, and whether the disks
//  in memory were found with the settings on screen. The runs are in `AppState+DiskDetection.swift`.
//

import DiffractoOrientation
import Foundation
import ShellLayout
import ShellMetal
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    /// Return every detector control to the same size-aware defaults used
    /// when this dataset was opened — now including the fitted probe radius if
    /// one has been measured since, which is what makes the minimum-spacing
    /// default physically meaningful. The pure construction is
    /// `diskDetection.reset(qy:qx:probeRadius:)`; this wrapper resolves the
    /// AppState-only inputs the owner cannot read itself.
    func resetDiskDetectionParams() {
        guard let descriptor else { return }
        diskDetection.reset(qy: descriptor.qy, qx: descriptor.qx, probeRadius: fittedProbeRadius)
    }

    /// The probe radius to scale detector defaults with: the generated
    /// kernel's, else the calibration's. Same precedence `diskDetectionContext`
    /// uses, so the controls validate against the value they were derived from.
    var fittedProbeRadius: Float? {
        probeKernel?.probeRadius ?? calibrationSession.calibration.probeRadius
    }

    /// Re-derive the disk-detection defaults once a probe radius is known.
    /// `diskParams` is seeded at dataset load, before any calibration has run,
    /// so its minimum spacing is the detector-scaled placeholder rather than a
    /// probe-scaled value. Measuring the probe is what makes the real default
    /// computable — see `DiskDetectionParams.detectorAdapted`, where the
    /// detector-scaled value is shown to suppress the shortest g-vectors on
    /// two of the four training datasets.
    /// Only replaces the spacing if the user has not chosen one: it is
    /// compared against the placeholder's spacing *alone*, not the whole
    /// parameter struct. Whole-struct equality looks safer and is worse — a
    /// user who raises Maximum peaks (a natural response to a doubled yield)
    /// or nudges any unrelated control would then be pinned to the
    /// detector-scaled spacing permanently, with nothing on screen saying why.
    /// The pure guard/compare/assign is `diskDetection.refreshForMeasuredProbe
    /// (qy:qx:probeRadius:)`; this wrapper resolves the AppState-only inputs.
    func refreshDiskDefaultsForMeasuredProbe() {
        guard let descriptor else { return }
        diskDetection.refreshForMeasuredProbe(qy: descriptor.qy, qx: descriptor.qx, probeRadius: fittedProbeRadius)
    }

    var diskDetectionContext: DiskDetectionContext? {
        guard let descriptor else { return nil }
        return DiskDetectionContext(
            qy: descriptor.qy, qx: descriptor.qx,
            probeRadius: probeKernel?.probeRadius ?? calibrationSession.calibration.probeRadius
        )
    }

    var diskDetectionValidationIssues: [DiskDetectionValidationIssue] {
        guard let context = diskDetectionContext else { return [] }
        return diskDetection.diskParams.validationIssues(in: context)
    }

    var diskDetectionConfigurationIsValid: Bool {
        !diskDetectionValidationIssues.contains { $0.severity == .error }
    }

    /// Full-scan vectors remain available for comparison, but downstream
    /// analysis must not silently imply that newly previewed settings
    /// produced them. C4(b): now also catches kernel/learned-detector drift.
    var diskDetectionSettingsAreStale: Bool {
        guard resultPresentation.braggVectors != nil else { return false }
        // Disks restored without a recipe are stale whatever the recipe beside
        // them says: no recorded settings produced them (mac4DSTEM#61). Here,
        // not only in `hasCurrentBraggVectors`, so the run guards that read
        // staleness directly (strain, ACOM, q from crystal) refuse them too.
        if resultPresentation.braggVectorsWithoutRecipe { return true }
        return ProductWorkflow.stalenessVerdict(recordedStep: recordedReplayStep(for: .disks),
            currentSignature: currentReplaySignature(for: .disks), hasProduct: true) != .current
    }

    /// Why disks are not the ones a task may use (`ProductWorkflowReadiness.disksNotUsableReason`).
    nonisolated static func disksNotUsableReason(hasDisks: Bool, settingsAreStale: Bool, storedDisksNote: String?) -> String? {
        if hasDisks { return settingsAreStale ? "the detection settings changed since these disks were found" : nil }
        guard let note = storedDisksNote, let dash = note.range(of: " — ") else { return nil }
        return "the session's disks were not taken, " + note[dash.upperBound...]
    }

    var hasCurrentBraggVectors: Bool {
        resultPresentation.braggVectors != nil && !diskDetectionSettingsAreStale
    }
}
