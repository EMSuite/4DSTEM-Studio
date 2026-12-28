//
//  DiskDetectionSettings.swift
//  Bragg Disks in the inspector: the probe kernel and the detection.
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

/// A probe radius typed into Bragg Disks › Probe kernel (mac4DSTEM#114): a positive, finite number of pixels that fits the
/// detector (at most half its smaller side), or nothing. Pure so a test holds the rule.
enum ProbeRadiusEntry {
    static func radius(typed: Double, descriptor: DatasetDescriptor?) -> Float? {
        guard typed.isFinite, typed > 0 else { return nil }
        if let d = descriptor, typed > Double(min(d.qy, d.qx)) / 2 { return nil }
        return Float(typed)
    }
}

/// What the ring-hint task reads, as a cheap `Hashable` identity: the mean
/// pattern's dimensions and a strided sample of its pixels, plus the
/// descriptor dimensions it is checked against. The task used to be keyed on
/// `AppState.patternVersion`, which colormap, log scale, display mode and the
/// region radius also bump, so each of those re-ran the ring search on the
/// whole mean pattern for nothing.
///
/// Safe because a stale key can only keep a hint the pattern still earns:
/// the mean pattern is replaced only by a recomputation (same data, same
/// pixels, same hint) and is set to nil on every dataset change, which moves
/// the key to nil and back before any new pattern is keyed. A collision would
/// need a different mean pattern of the same size agreeing on every sampled
/// pixel, and even then the hint is only an offer the user clicks.
struct ProbeRingHintKey: Hashable {
    let qy: Int
    let qx: Int
    let sampleDigest: Int

    /// Nil when the hint cannot be computed (no mean pattern, no descriptor,
    /// or the two disagree on shape) — the same condition the task checks.
    static func make(mean: DiffractionPattern?, descriptorQy: Int?, descriptorQx: Int?) -> ProbeRingHintKey? {
        guard let mean, let descriptorQy, let descriptorQx,
              mean.qy == descriptorQy, mean.qx == descriptorQx else { return nil }
        var hasher = Hasher()
        let count = mean.pixels.count
        hasher.combine(count)
        let stride = max(1, count / 256)
        var i = 0
        while i < count {
            hasher.combine(mean.pixels[i].bitPattern)
            i += stride
        }
        if count > 0 { hasher.combine(mean.pixels[count - 1].bitPattern) }
        return ProbeRingHintKey(qy: mean.qy, qx: mean.qx, sampleDigest: hasher.finalize())
    }
}

// MARK: - Disk detection

/// Source-faithful controls for py4DSTEM-style Bragg-disk detection: the
/// compact defaults stay visible as rows of the "Disk detection" section; the
/// less commonly changed signal/filter parameters live in the sibling
/// `AdvancedDiskDetectionSection`, a collapsed section of its own.
/// Where the probe kernel comes from is a view choice (owner decision), not
/// app state: the kernel that results records its own source in provenance
/// (`ProbeKernel.source`). Each
/// case carries the old standalone button's icon, help text and
/// accessibility identifier so collapsing four buttons into one changes
/// presentation only, not the four code paths behind them.
private enum KernelSource: String, CaseIterable, Identifiable {
    case synthetic = "Synthetic"
    case currentCBED = "Current CBED / ROI"
    case fileProbe = "File's probe"
    case vacuumScan = "Vacuum scan…"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .synthetic: "circle.circle"
        case .currentCBED: "scope"
        case .fileProbe: "doc.viewfinder"
        case .vacuumScan: "square.stack.3d.up"
        }
    }

    var help: String {
        switch self {
        case .synthetic:
            "Build a synthetic bullseye/trench kernel from the detector geometry — no measured probe needed."
        case .currentCBED:
            "Select a vacuum point or real-space ROI, then build the disk-correlation kernel from its displayed diffraction pattern."
        case .fileProbe:
            "Build the kernel from a probe image stored in the file (py4DSTEM's probe or probe_template) on this detector grid. The status bar says when the file carries none."
        case .vacuumScan:
            "Build the kernel from a SEPARATE vacuum scan file — the fix for a sample with no vacuum region in frame. Its mean pattern is the probe; it must be on the same detector as the loaded data."
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .synthetic: "disk.generateSyntheticKernel"
        case .currentCBED: "disk.generateMeasuredKernel"
        case .fileProbe: "disk.generateFileProbeKernel"
        case .vacuumScan: "disk.generateVacuumProbeKernel"
        }
    }
}

struct DiskDetectionRows: View {
    enum Part { case kernel, detection }
    let part: Part
    @Environment(AppState.self) private var appState
    /// "Offer the learned (neural net) detector"
    /// (`Session/AppPreferences.swift`) — hides the `.learned` case from the
    /// picker below when off. It never touches the asset, the threshold, or
    /// any other per-dataset setting; only whether the option is offered.
    @Environment(AppPreferences.self) private var preferences
    /// How a MEASURED probe becomes a kernel. A view choice, not app state:
    /// the kernel that results records its own mode in provenance. Flat by
    /// default: the trench needs a correct probe radius, and the estimator
    /// reads structured probes small — the trench default once rebuilt the
    /// failing bullseye kernel on the first click (Gate B).
    @State private var measuredKernelMode: ProbeKernelMode = .flat
    @State private var confirmingModelRemoval = false
    @State private var showVacuumImporter = false
    /// The picked kernel source (see `KernelSource`). Synthetic by default —
    /// the old first button, "Generate Probe Kernel".
    @State private var kernelSource: KernelSource = .synthetic
    /// The ring-shaped-probe hint (`ProbeRingHint`): DERIVED from the mean
    /// pattern, owned by this view and recomputed when the pattern changes —
    /// never stored on AppState, never a default.
    @State private var ringHint: ProbeRingHint.Result?

    private var offeredDetectorClasses: [DetectorClass] {
        preferences.offerLearnedDetector ? DetectorClass.allCases : [.classical]
    }

    private var datasetTypes: [UTType] {
        FileRouting.openPanelExtensions
            .compactMap { UTType(filenameExtension: $0) }
    }

    var body: some View {
        switch part {
        case .kernel: kernelRows
        case .detection: detectionRows
        }
    }

    /// Whether the one Build Kernel button is disabled for the currently
    /// picked source — `appState.isBusy` (every source) plus that source's
    /// own old per-button condition.
    private var isBuildKernelDisabled: Bool {
        if appState.isBusy { return true }
        switch kernelSource {
        case .synthetic: return false
        case .currentCBED: return appState.displayedPattern == nil
        case .fileProbe: return false
        case .vacuumScan: return !appState.hasDataset
        }
    }

    @ViewBuilder
    private var kernelRows: some View {

        InspectorRow("Source") {
            Picker("Source", selection: $kernelSource) {
                ForEach(KernelSource.allCases) { source in
                    Text(source.rawValue).tag(source).help(source.help)
                }
            }
            .labelsHidden()
            .accessibilityIdentifier("disk.kernelSource")
        }
        .task(id: ProbeRingHintKey.make(mean: appState.meanPattern,
                                        descriptorQy: appState.descriptor?.qy,
                                        descriptorQx: appState.descriptor?.qx)) {
            guard let mean = appState.meanPattern, let d = appState.descriptor,
                  mean.qy == d.qy, mean.qx == d.qx else { ringHint = nil; return }
            let (pixels, qy, qx) = (mean.pixels, mean.qy, mean.qx)
            // The compute is synchronous CPU, so it leaves the main actor;
            // `Task.detached` does not inherit this task's cancellation, so
            // it is forwarded by hand and re-checked before the write.
            let work = Task.detached(priority: .utility) {
                ProbeRingHint.outerEdge(meanDP: pixels, qy: qy, qx: qx)
            }
            let hint = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            ringHint = hint
        }
        // The ring-probe warning below appears without any focus change: say so. On the row above, which stays on screen.
        .announcing(ringHint.flatMap { hint in
            appState.calibrationSession.calibration.probeRadius.flatMap {
                ProbeRingHint.isWorthOffering(hint, current: $0)
                    ? RoomAccessibilityText.ringProbe(outerRadius: Double(hint.outerRadius)) : nil
            }
        })

        if kernelSource == .synthetic {
            // The radius a synthetic kernel is built at: measured by Calibrate Origin, or typed here (mac4DSTEM#114;
            // Thronsen et al.'s recipe uses 2 px). A typed value is recorded as manual, like the ring hint's.
            InspectorRow("Probe radius") {
                OptionalNumericField(
                    title: "Probe radius",
                    value: appState.calibrationSession.calibration.probeRadius.map(Double.init),
                    format: .number.precision(.fractionLength(0...2)), unit: "px", prompt: "measured"
                ) { typed in
                    guard let radius = ProbeRadiusEntry.radius(typed: typed, descriptor: appState.descriptor) else { return }
                    PendingEdits.run { await appState.useProbeRadius(radius) }
                }
                .accessibilityIdentifier("disk.probeRadius")
            }
            .help("The radius the synthetic kernel is built at. Empty until Calibrate Origin measures it; a typed value "
                  + "replaces the measured one (provenance becomes Manual) and rebuilds a synthetic kernel already built.")
        }

        if kernelSource != .synthetic {
            InspectorRow("Measured kernel mode") {
                Picker("Measured kernel mode", selection: $measuredKernelMode) {
                    ForEach(ProbeKernelMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                .tooltip("Flat uses the probe as it is — py4DSTEM's recommendation for bullseye and other structured probes, and it needs no radius. Sigmoid trench subtracts a ring from the probe radius to twice it so the correlation responds to the disk edge; it is only as good as that radius.",
                         hint: "Flat uses the probe as it is; sigmoid trench follows the disk edge")
                .accessibilityIdentifier("disk.measuredKernelMode")
            }
        }

        if let hint = ringHint, let now = appState.calibrationSession.calibration.probeRadius,
           ProbeRingHint.isWorthOffering(hint, current: now) {
            InspectorWarning(
                String(format: "Ring-shaped probe: its outer edge is at %.0f px (now %.1f px)", locale: .autoupdatingCurrent, hint.outerRadius, now),
                systemImage: "circle.dashed")
                .help("The probe-size estimate, taken from the scan's max pattern as py4DSTEM does, stops at the first ring. A trench kernel built at the outer edge finds the beam on a ring-structured probe; Train Model uses the same radius.")
            InspectorActionRow {
                InspectorAdaptiveButton(
                    String(format: "Use %.0f px", locale: .autoupdatingCurrent, hint.outerRadius), systemImage: "circle.dashed",
                    help: "Sets the probe radius to the ring's outer edge and rebuilds a synthetic kernel. Nothing changes unless you click."
                ) {
                    PendingEdits.run { await appState.useProbeRadius(hint.outerRadius) }
                }
                .accessibilityIdentifier("disk.useRingRadius")
            }
        }

        InspectorActionRow {
            InspectorAdaptiveButton(
                "Build Kernel", systemImage: kernelSource.systemImage,
                help: kernelSource.help
            ) {
                switch kernelSource {
                case .synthetic:
                    PendingEdits.run { await appState.generateProbeKernel() }
                case .currentCBED:
                    PendingEdits.run { await appState.generateMeasuredProbeKernel(mode: measuredKernelMode) }
                case .fileProbe:
                    PendingEdits.run { await appState.generateFileProbeKernel(mode: measuredKernelMode) }
                case .vacuumScan:
                    showVacuumImporter = true
                }
            }
            .disabled(isBuildKernelDisabled)
            .accessibilityIdentifier(kernelSource.accessibilityIdentifier)
            .fileImporter(
                isPresented: $showVacuumImporter,
                allowedContentTypes: datasetTypes,
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        PendingEdits.run { await appState.generateVacuumProbeKernel(fromScan: url, mode: measuredKernelMode) }
                    }
                case .failure(let error):
                    appState.present(error)
                }
            }
        }

        if let kernel = appState.probeKernel {
            InspectorValueRow(
                "Kernel",
                "\(kernel.source.rawValue) · \(kernel.mode.rawValue.lowercased()) · \(Num.fixed(Double(kernel.probeRadius), 1)) px"
            )
        }
    }

    @ViewBuilder
    private var detectionRows: some View {
        @Bindable var learned = appState.learnedDetection

        InspectorRow("Detector") {
            Picker("Detector", selection: $learned.detectorClass) {
                ForEach(offeredDetectorClasses) { detectorClass in
                    Text(detectorClass.rawValue).tag(detectorClass)
                }
            }
            .labelsHidden()
            .accessibilityIdentifier("disk.detectorClass")
            .tooltip("The neural net proposes candidate positions on the whole pattern; the classical refinement still measures every one.",
                     hint: "The neural net proposes candidates; classical refinement measures each")
            .onChange(of: learned.detectorClass) { _, _ in PendingEdits.run { await appState.detectCurrentPattern() } }
            .onChange(of: learned.threshold) { _, _ in PendingEdits.run { await appState.detectCurrentPattern() } }
            .onChange(of: preferences.offerLearnedDetector) { _, offered in
                guard !offered, learned.detectorClass == .learned else { return }
                learned.detectorClass = .classical
            }
        }

        if learned.detectorClass == .learned {
            InspectorRow("Threshold") {
                NumericField(
                    "Threshold", value: learnedThresholdBinding(appState),
                    format: .number.precision(.fractionLength(2))
                )
                .accessibilityHint("Pick threshold on the heatmap, 0.3 to 0.99; lower accepts more")
            }
            .accessibilityIdentifier("disk.learnedThreshold")
            .help("The pick threshold on the neural net's heatmap, 0.3–0.99. Lower accepts more candidates; the classical refinement still filters them.")

            InspectorRow("Model") {
                Picker("Model", selection: Binding(
                    get: {
                        // A stored model that is no longer listed reads as Bundled, never as a blank picker.
                        let sha = appState.learnedDetection.activeModel?.sha256 ?? ""
                        return appState.detectorTraining.entries.contains { $0.record.sha256 == sha } ? sha : ""
                    },
                    set: { appState.selectDetectorModel(sha256: $0) }
                )) {
                    Text("Bundled").tag("")
                    ForEach(appState.detectorTraining.entries, id: \.record.sha256) { entry in
                        Text("Fine-tuned \(entry.sha8)").tag(entry.record.sha256)
                    }
                }
                .labelsHidden()
                .disabled(appState.isBusy)
                .accessibilityIdentifier("disk.learnedModel")
                .help("The neural-net model every detection uses, app-wide: the bundled one, or a model you fine-tuned on your own labels (Training labels). Each result records which model made it.")
            }
            InspectorValueRow("Model ID", learnedModelStatus(learned))
            if learned.activeModel != nil {
                InspectorActionRow {
                    InspectorAdaptiveButton(
                        "Remove Fine-Tuned Model…", systemImage: "trash",
                        help: "Move the active fine-tuned model to the Trash and go back to the bundled model. Results already made keep their record of which model made them.",
                        role: .destructive
                    ) {
                        confirmingModelRemoval = true
                    }
                    .disabled(appState.isBusy)
                    .accessibilityIdentifier("disk.learnedModel.remove")
                }
                .confirmationDialog(
                    "Remove the fine-tuned model?", isPresented: $confirmingModelRemoval, titleVisibility: .visible
                ) {
                    Button("Move to Trash", role: .destructive) { appState.removeActiveFineTunedModel() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("It moves to the Trash and the bundled model becomes active. Results already made keep their record of which model made them.")
                }
            }
        }

        if learned.canCompare {
            InspectorActionRow {
                InspectorAdaptiveButton(
                    "Compare Detectors", systemImage: "arrow.left.arrow.right",
                    help: "Publish a scan map of the peaks the neural net and the classical detector do not share at each position, paired within 2 px. Appears once Detect All Disks has run with each detector on this dataset."
                ) {
                    appState.runDiskDisagreement()
                }
                .disabled(appState.isBusy)
                .accessibilityIdentifier("disk.compareDetectors")
            }
        }

        if appState.probeKernel != nil {
            InspectorValueRow("Current CBED", "\(appState.currentPeaks.count) peaks")
                .accessibilityIdentifier("disk.currentPeakCount")
            if let diagnostics = appState.currentDiskDiagnostics {
                InspectorValueRow(
                    "Acceptance funnel",
                    "\(diagnostics.localMaximumCount) candidates → \(diagnostics.acceptedCount) accepted"
                )
                .help("Edge-qualified local maxima before filters, followed by the final accepted peak count.")
                InspectorNote(
                    "\(diagnostics.afterAbsoluteThresholdCount) pass the absolute threshold → \(diagnostics.afterRelativeThresholdCount) the relative → \(diagnostics.afterSpacingCount) after spacing"
                )
                if let failure = diagnostics.detectionFailure {
                    InspectorWarning("Detection failed on this pattern (\(failure)); the empty result is a failure, not a pattern without disks.")
                }
                if diagnostics.wasCountLimited {
                    InspectorWarning("This pattern was truncated to the configured maximum peak count.")
                }
                if appState.diskDetection.diskParams.minRelativeIntensity > 0,
                   !diagnostics.relativeReferenceWasAvailable {
                    InspectorWarning("The selected reference-peak rank is absent in this pattern; the relative filter cannot be evaluated.")
                }
            }
        } else {
            InspectorNote("Build a probe kernel to preview detections on the current CBED.")
        }

        ForEach(
            Array(appState.diskDetectionValidationIssues.enumerated()), id: \.offset
        ) { i, issue in
            InspectorWarning(
                issue.message,
                systemImage: issue.severity == .error
                    ? "xmark.octagon.fill" : "exclamationmark.triangle.fill",
                tint: issue.severity == .error ? .red : .orange
            )
            // Keyed by text too: a row kept by place kept a stale accessibility value (seen on the Method warnings, drive 8).
            .id("\(i)\u{1F}\(issue.message)")
        }

        InspectorNote("Use the toolbar action to run full-scan detection.")

        if appState.diskDetectionSettingsAreStale {
            DetectionSettingsStaleWarning(reason: "before using the new settings for strain or ACOM")
        } else if let count = appState.resultPresentation.braggPeakCount {
            InspectorValueRow("Peaks found", CalibrationUnitConversion.displayCount(count))
            if let summary = appState.completedDiskSummary ?? appState.restoredDiskSummary {
                // Warnings come first: a green "Disks ✓" peak count can be
                // followed by a median ≤ 1 warning that means one peak per
                // pattern, the direct beam only — the reader needs the
                // caveat before the number it qualifies, not scrolled past
                // it (`docs/open-items.md`).
                ForEach(Array(summary.warnings.enumerated()), id: \.offset) { _, warning in
                    InspectorWarning(warning)
                }
                InspectorValueRow(
                    "Per pattern",
                    "median \(Num.fixed(Double(summary.medianPeakCount), 1)) · "
                        + "range \(summary.minimumPeakCount)–\(summary.maximumPeakCount)"
                )
            }
        }
    }
}

/// Clamped to the range around `LearnedDiskDetector.defaultThreshold` (0.7).
private func learnedThresholdBinding(_ appState: AppState) -> Binding<Float> {
    Binding(
        get: { appState.learnedDetection.threshold },
        set: { value in
            let finite = value.isFinite ? value : LearnedDiskDetector.defaultThreshold
            appState.learnedDetection.threshold = min(max(finite, 0.3), 0.99)
        }
    )
}

/// The "Model" row's one line: loading, loaded (its identity hash), failed
/// (why), or not yet attempted.
private func learnedModelStatus(_ learned: LearnedDetectionSession) -> String {
    if learned.preparing { return "Loading…" }
    if let sha = learned.assetSHA256 { return String(sha.prefix(8)) }
    if let reason = learned.unavailableReason { return reason }
    return "Loads on the first run"
}
