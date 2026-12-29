import ShellControls
import ShellInspector
import ShellLayout
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DiffractoCore
import DSTEMCore
import DSTEMSession
import DSTEMTraining
#endif

/// Map's inspector Settings tab: one task's controls at a time, in the
/// pipeline order the science runs in — disks produce the Bragg vectors that
/// strain and ACOM consume. Its sections are in their own files.
struct MapSettings: View {
    @Environment(AppState.self) private var appState
    @SceneStorage("map.settings.trainingLabels.isExpanded") private var showsTrainingLabels = false

    var body: some View {
        Group {
            switch appState.navigation.analysisMode {
            case .disks:
                // Three jobs, three sections: the kernel, the detection it
                // drives, and the hand-labelled centres that train the
                // learned detector — the last one collapsed, since most
                // runs never touch it.
                InspectorSection("Probe kernel") {
                    DiskDetectionRows(part: .kernel)
                }
                InspectorSection("Disk detection") {
                    DiskDetectionRows(part: .detection)
                }
                AdvancedDiskDetectionSection()
                InspectorSection("Training labels", expanded: $showsTrainingLabels) {
                    DiskCentreLabelsRows()
                }
            case .strain:
                StrainSection()
            case .acom:
                ACOMSections()
            default:
                EmptyView()
            }
        }
        .disabledWhileRunning(appState)
        // The fine-tuning comparison (C4b): opens when a run finishes; Keep Current Model is the default.
        .sheet(item: Binding(
            get: { appState.detectorTraining.review },
            set: { if $0 == nil { appState.discardFineTunedReview() } }
        )) { review in
            DetectorTrainingReviewSheet(review: review)
                .environment(appState)
        }
    }
}

// MARK: - Shared rows

/// The warning shown wherever `AppState.diskDetectionSettingsAreStale` gates
/// a section — Disks, Strain and ACOM each hand-copied this, and Disks' copy
/// put the "rerun Detect All Disks" instruction only in a `.help()` tooltip
/// rather than the always-visible text the other two carry (consolidation
/// review, finding W-5). One row, one wording, the reason parametrized per
/// caller.
struct DetectionSettingsStaleWarning: View {
    let reason: String

    var body: some View {
        InspectorWarning("Detection settings changed — rerun Detect All Disks \(reason).",
                         systemImage: "clock.arrow.circlepath")
    }
}
