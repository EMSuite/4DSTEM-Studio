//
//  DiskCentreLabelSettings.swift
//  Bragg Disks in the inspector: disk centres labelled by hand.
//

import ShellControls
import ShellInspector
import ShellLayout
import SwiftUI
import UniformTypeIdentifiers
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DiffractoCore
import DSTEMCore
import DSTEMSession
import DSTEMTraining
#endif

/// Why a disabled control in the disk-centre labels rows is off. One source for both the `.help`
/// tooltip and the VoiceOver value/label, so the two cannot diverge. VoiceOver skips a disabled
/// element's hint, so the reason also goes into the element's value or label (review audit 3.3,
/// 2026-10-12). Nil while the control is enabled.
enum DiskCentreControlReason {
    static let saveToSidecarEnabledHelp = "Labels ride with the session calibration save — this writes them to the session file beside the dataset, alongside calibration."

    /// Export Labels… has nothing to write without a label (drive 14: it dimmed with no reason).
    static func exportLabels(isEmpty: Bool) -> String? {
        isEmpty ? "There are no labelled centres to export yet." : nil
    }

    /// The labelling toggle needs a dataset and the Current pattern display (one scan position to label).
    static func labelling(hasDataset: Bool, onCurrentPattern: Bool) -> String? {
        if !hasDataset { return "Open a dataset to label its disk centres." }
        if !onCurrentPattern {
            return "Only available on the Current pattern display, where there is one scan position to label."
        }
        return nil
    }

    /// Save to Sidecar is refused for these reasons, checked in this order. `sidecarRefusal` is the gate's
    /// own refusal text (non-nil exactly when `mayWriteSidecar` is false).
    static func saveToSidecar(
        isEmpty: Bool,
        isBusy: Bool,
        holdsUnrestoredLabels: Bool,
        sidecarRefusal: String?
    ) -> String? {
        if holdsUnrestoredLabels {
            return "The session file holds disk-centre labels this view did not restore; saving would replace them. Export Labels… saves these to a file."
        }
        if let sidecarRefusal { return sidecarRefusal }
        if isBusy { return "Unavailable while another task is running." }
        if isEmpty { return "There are no labelled centres to save yet." }
        return nil
    }
}

/// Hand-clicked disk-centre labels (C7 session 4): the click-mode toggle,
/// this position's and the dataset's counts, and the three actions that read
/// or write them. State lives in `AppState.diskCentreLabels`
/// (`DiskCentreLabelStore`); every effect here goes back through an AppState
/// method, per the view/Core split.
struct DiskCentreLabelsRows: View {
    @Environment(AppState.self) private var appState
    @State private var importingLabels = false
    /// The window's undo manager: an import replaces every label, and Edit > Undo Import Labels puts them back.
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        @Bindable var labels = appState.diskCentreLabels
        let ry = appState.selectedScan.y, rx = appState.selectedScan.x
        let thisPosition = labels.centres(ry: ry, rx: rx).count

        let toggleReason = DiskCentreControlReason.labelling(
            hasDataset: appState.descriptor != nil,
            onCurrentPattern: appState.patternDisplayMode == .current
        )
        InspectorRow("Label centres on click") {
            // The spoken name is the control's own (hidden) title: on macOS a checkbox, pop-up or segmented control APPENDS
            // .accessibilityLabel to its title ("X, X"; drive 13, measured on a scratch app 2026-10-13).
            Toggle(toggleReason.map { "Label centres on click. \($0)" } ?? "Label centres on click", isOn: $labels.labelling)
                .labelsHidden()
                .disabled(toggleReason != nil)
                .accessibilityIdentifier("disk.labels.toggle")
                .help(toggleReason ?? "While on, click the diffraction pane to add a hand-clicked disk centre at the current scan position, or click near an existing one to remove it. Only available on the Current pattern display, where there is one scan position to label.")
        }

        InspectorValueRow("This position", "\(thisPosition) centres")
            .accessibilityIdentifier("disk.labels.thisPosition")

        InspectorValueRow(
            "Labelled",
            "\(labels.labelledPositionCount) positions · \(labels.centreCount) centres"
        )
        .accessibilityIdentifier("disk.labels.total")

        InspectorActionRow {
            InspectorAdaptiveButton(
                "Clear This Position", systemImage: "xmark.circle",
                help: "Remove every hand-clicked centre at the current scan position."
            ) {
                labels.clear(ry: ry, rx: rx)
            }
            .disabled(thisPosition == 0)
            .accessibilityIdentifier("disk.labels.clearPosition")

            // Gated like every other sidecar rewrite (review 2026-10-02 e5), and closed while the sidecar holds labels
            // this view did not restore — saving would replace them (a3). The help says which.
            let saveReason = DiskCentreControlReason.saveToSidecar(
                isEmpty: labels.isEmpty,
                isBusy: appState.isBusy,
                holdsUnrestoredLabels: labels.sidecarHoldsUnrestoredLabels,
                sidecarRefusal: appState.gates.sidecarRewriteRefusal()
            )
            InspectorAdaptiveButton(
                "Save to Session", systemImage: "square.and.arrow.down",
                help: saveReason ?? DiskCentreControlReason.saveToSidecarEnabledHelp
            ) {
                appState.saveCalibrationToSessionSidecar()
            }
            .disabled(saveReason != nil)
            .accessibilityValue(saveReason ?? "")
            .accessibilityIdentifier("disk.labels.save")

            let exportReason = DiskCentreControlReason.exportLabels(isEmpty: labels.isEmpty)
            InspectorAdaptiveButton(
                "Export Labels…", systemImage: "square.and.arrow.up",
                help: exportReason ?? "Write the current labels to a JSON file you choose, in the label JSON format (label_centres.py)."
            ) {
                _ = appState.exportDiskCentreLabels()
            }
            .disabled(exportReason != nil)
            .accessibilityValue(exportReason ?? "")
            .accessibilityIdentifier("disk.labels.export")

            InspectorAdaptiveButton(
                "Import Labels…", systemImage: "square.and.arrow.down.on.square",
                help: "Read a labels file (the JSON Export Labels… writes) and REPLACE the current labels with it; Edit › Undo Import Labels brings them back. Refused, changing nothing, if the file labels another dataset or a position lies outside this scan."
            ) {
                importingLabels = true
            }
            .disabled(appState.descriptor == nil)
            .accessibilityIdentifier("disk.labels.import")
            .fileImporter(
                isPresented: $importingLabels,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first, let descriptor = appState.descriptor {
                        appState.importDiskCentreLabels(from: url, descriptor: descriptor, undoManager: undoManager)
                    }
                case .failure(let error):
                    appState.present(error)
                }
            }
        }
        if let refusal = labels.importRefusal { InspectorWarning(refusal) }

        // Fine-tune the neural net on these labels (C4b, ADR 048): the split is by a hash of the scan
        // position, so new labels never move a position; the model is judged on the held-out ones.
        let refusal = appState.trainModelRefusal
        InspectorValueRow("Split", TrainingPolicy.splitRowText(appState.trainingSplit))
            .accessibilityHint("About 30 percent of labelled positions are held out to judge the model")
            .help("Positions with at least one centre are split by a hash of the scan position (about 30 % held out), never by centre, so adding labels never moves a position between the sets. The held-out positions judge the fine-tuned model; they never train it.")
            .accessibilityIdentifier("disk.labels.split")

        InspectorActionRow {
            InspectorAdaptiveButton(
                "Train Model…", systemImage: "brain",
                help: refusal ?? "Fine-tune the bundled neural-net model on the training positions (about a minute on the GPU), then judge it against the active model on the held-out positions with the current settings. It is offered only if it is at least as good on recall and precision and better on one. Needs at least \(TrainingPolicy.minimumHeldOutPositions) held-out positions (a floor not yet measured on the data; the count is always shown)."
            ) {
                PendingEdits.run { await appState.trainDetectorModel() }
            }
            .disabled(refusal != nil)
            .accessibilityIdentifier("disk.labels.train")
        }
        if let refusal { InspectorNote(refusal) }
    }
}
