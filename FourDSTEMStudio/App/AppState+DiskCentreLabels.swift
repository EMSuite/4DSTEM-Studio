//
//  AppState+DiskCentreLabels.swift
//  Disk centres labelled by hand: a click in the pattern, and exporting them to train a detector.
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

    /// Export the current labels through a save panel (owner card S4, 2026-10-02) as a standalone file —
    /// `label_centres.py`'s own JSON, for moving into `FourDSTEMStudioTests/Fixtures/DiskDetector/labels/`. Distinct from "Save to
    /// Sidecar", which keeps the labels beside the dataset. The panel opens with today's file name and no
    /// directory (the macOS default); Cancel writes nothing.
    func exportDiskCentreLabels() -> AnalysisRunOutcome {
        guard let descriptor else {
            return .failed("No dataset is open.")
        }
        guard !diskCentreLabels.isEmpty else {
            return .failed("No disk-centre labels yet — click some centres first")
        }
        let datasetName = URL(fileURLWithPath: descriptor.filePath)
            .deletingPathExtension().lastPathComponent
        let frame = DiskCentreLabelStore.frameTag(loadedView.specification)
        let suggestedName = DiskCentreLabelStore.exportFileName(datasetName: datasetName)
        let panel = NSSavePanel()
        panel.title = "Export Disk-Centre Labels"
        panel.message = "Writes the labels as label-format JSON (the format of label_centres.py)."
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = suggestedName
        guard panel.runModal() == .OK, let url = panel.url else {
            statusText = "Label export cancelled"
            return .cancelled
        }
        return exportDiskCentreLabels(to: url, frame: frame)
    }

    /// The panel-free half, so a test can drive it: the same bytes `exportForFineTuning` writes, at `url`.
    func exportDiskCentreLabels(to url: URL, frame: String) -> AnalysisRunOutcome {
        do {
            try diskCentreLabels.encodedJSON(frame: frame).write(to: url, options: .atomic)
            statusText = "Exported disk-centre labels → \(url.lastPathComponent)"
            return .published
        } catch {
            return .failed("Could not export disk-centre labels: \(error.localizedDescription)")
        }
    }

    /// The diffraction pane's click while "Label centres on click" is on:
    /// add a centre, or remove the nearest one within 3 px. Refuses outside
    /// `.current` display (Mean/Max have no single scan position) and while
    /// the toggle is off.
    func toggleDiskCentre(atPatternRow row: Float, col: Float) -> AnalysisRunOutcome {
        guard let descriptor else {
            return .failed("No dataset is open.")
        }
        // The pane's tap catcher maps its border to −0.5 / q − 0.5 (Gate B, 2026-09-08).
        guard row >= 0, col >= 0, row < Float(descriptor.qy), col < Float(descriptor.qx) else {
            return .failed("That click landed outside the pattern")
        }
        guard patternDisplayMode == .current else {
            return .failed("Switch the pattern display to Current — Mean and Max have no single scan position to label")
        }
        guard diskCentreLabels.labelling else {
            return .failed("Turn on \"Label centres on click\" in Disk detection first")
        }
        let centre = DiskCentreLabelStore.Centre(row: row, col: col)
        let rx = selectedScan.x, ry = selectedScan.y
        if !diskCentreLabels.removeNearest(to: centre, within: 3, ry: ry, rx: rx) {
            diskCentreLabels.add(centre, ry: ry, rx: rx)
        }
        let n = diskCentreLabels.centres(ry: ry, rx: rx).count
        statusText = "Scan (\(ry), \(rx)): \(n) centre\(n == 1 ? "" : "s")"
        return .published
    }
}
