import ShellControls
import ShellInspector
import ShellLayout
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import CuboPhase
import DSTEMCore
import DSTEMSession
import struct CuboParallax.ParallaxPhysicalShift
import struct CuboParallax.ParallaxAberrationFitResult
import struct CuboParallax.ParallaxHigherOrderAberrationFitResult
import struct CuboParallax.ParallaxHigherOrderAberrationOptions
import struct CuboParallax.ParallaxLowOrderAberrationOptions
import struct CuboParallax.ParallaxAberrationTerm
import enum CuboParallax.ParallaxAberrationFitMethod
#endif

/// The Reconstruct workspace's controls, as the inspector's **Settings** tab
/// renders them: a sequence of `InspectorSection`s the caller places inside
/// its own scroll container. Presentation only — every number, unit, gate,
/// refusal string and staleness note reads directly from `AppState`; nothing
/// is re-decided here. The three tasks of `WorkspaceArea.reconstruct` each
/// own their own sections — DPC & iDPC, single-slice ptychography, and the
/// four-stage parallax pipeline.
///
/// The "Pattern" section is gated on the statistics being absent, not on
/// pane focus — UI has no pane focus model, and both panes are on screen at
/// once. Every parallax stage stays visible even while pending, with
/// `disabled` conditions on its controls, so the order explains itself
/// without a stage ever becoming operable early.
struct ReconstructionSettings: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Group {
            switch appState.navigation.analysisMode {
            case .dpc:
                PatternStatisticsSection()   // DPC works from the live CBED
                DPCSettingsSection()
            case .singleslicePtychography:
                // Its own task, no parallax stage in front of it.
                SingleslicePtychographySection()
            case .ptychography:
                ParallaxStageSections()
                ParallaxProductSection()
                ParallaxRunDetailsSection()
            default:
                EmptyView()
            }
        }
        .disabledWhileRunning(appState)
    }
}

// MARK: - DPC & iDPC

private struct DPCSettingsSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var appState = appState
        @Bindable var dpc = appState.dpc
        InspectorSection("DPC & iDPC") {
            // S22b (O2): status first — what running DPC will produce NOW —
            // then the display choice, then the per-mode detail.
            //
            // The iDPC status is about iDPC. It is shown only while Display
            // is iDPC: the other modes are called quantitative by
            // `quantitativeStatus` (detector px, mrad, angle) or categorical
            // (colour wheel), and an orange "Qualitative iDPC" over them
            // contradicted the badge on the result (open-items, trust-fixes
            // residual, closed here). Their own caveats stay where they were:
            // the mrad row below, and the origin/rotation tip at the bottom.
            if dpc.dpcDisplay == .idpc, appState.idpcPhysicalCalibration != nil {
                Label("Physical iDPC ready — projected phase in rad",
                      systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if dpc.dpcDisplay == .idpc {
                // The true reason, not the requirements list: when every
                // requirement is met and the origin FIT is what the gate
                // refuses, listing requirements that are all satisfied would
                // misdirect the remedy. // v2 S7
                if let refusal = appState.idpcOriginFitRefusal {
                    InspectorWarning("Qualitative iDPC — " + refusal)
                } else {
                    // Status, not a requirements list — the readiness panel
                    // is the single owner of the full enumeration (#21);
                    // restating it here is the drift the ownership rule
                    // exists to prevent.
                    InspectorWarning("Qualitative iDPC — relative units. The Requirements section at the top of this inspector lists what quantitative iDPC needs.")
                }
            }
            // The remedy lives in Prepare; take the user there instead of
            // describing the journey. Offered where a calibration is what
            // is missing: iDPC without its physical calibration, and mrad
            // without its angular scale.
            if (dpc.dpcDisplay == .idpc && appState.idpcPhysicalCalibration == nil)
                || (dpc.dpcDisplay == .magnitudeMrad
                    && appState.dpcMilliradiansPerDetectorPixel == nil) {
                InspectorActionRow {
                    InspectorAdaptiveButton("Open Prepare to Calibrate", systemImage: "arrow.right.circle") {
                        appState.selectWorkspace(.prepare)
                    }
                    .accessibilityIdentifier("dpc.openPrepare")
                }
            }

            InspectorRow("Display") {
                Picker("Display", selection: $dpc.dpcDisplay) {
                    ForEach(DPCDisplayMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
            }

            if dpc.dpcDisplay == .magnitudeMrad {
                if let scale = appState.dpcMilliradiansPerDetectorPixel {
                    InspectorValueRow(
                        "Angular scale",
                        String(format: "%.5g mrad / detector px", locale: .autoupdatingCurrent, scale)
                    )
                } else {
                    InspectorWarning("mrad needs accelerating voltage and Q pixel calibration.")
                }
            }
            if dpc.dpcDisplay == .idpc {
                if let physical = appState.idpcPhysicalCalibration {
                    InspectorValueRow("Output", "Projected phase (rad)")
                    InspectorValueRow(
                        "Sampling",
                        "\(Num.sig(Double(physical.rowSamplingAngstrom), 4)) Å · "
                            + "Q \(Num.sig(Double(physical.reciprocalAngstromPerDetectorPixel), 4)) Å⁻¹/px"
                    )
                    InspectorValueRow("Boundary", "Symmetric zero pad · 2×")
                } else {
                    // The qualitative/physical status and its reason lead the
                    // section (S22b) — only the boundary fact is per-mode.
                    InspectorValueRow("Boundary", "Symmetric zero pad · 2×")
                }
            }
            if !appState.calibrationSession.calibration.hasFittedOrigin {
                InspectorNote("Tip: calibrate the origin first — DPC shifts are measured against the fitted beam position.")
            } else if !appState.calibrationSession.calibration.hasRotation {
                InspectorNote("Tip: calibrate the rotation for meaningful iDPC and vector direction.")
            }
        }
    }
}

// MARK: - Single-slice ptychography

struct SingleslicePtychographySection: View {
    @Environment(AppState.self) private var appState
    @SceneStorage private var showsAdvanced: Bool

    /// `advancedExpanded` is only the first-launch value of the remembered disclosure; a test hosts the view with it open to
    /// measure its rows (`InspectorWidthBudgetTests`, the same device `PhaseMappingSections` uses).
    init(advancedExpanded: Bool = false) {
        _showsAdvanced = SceneStorage(wrappedValue: advancedExpanded, "phase.settings.ptychographyAdvanced.isExpanded")
    }

    var body: some View {
        @Bindable var ptychography = appState.ptychography
        InspectorSection("Single-slice ptychography") {
            InspectorRow("Probe radius") {
                OptionalNumericField(
                    title: "Probe radius", value: appState.ptychographyProbeRadius.map(Double.init),
                    format: .number.precision(.fractionLength(0...2)), unit: "px", prompt: "calibrated"
                ) { typed in
                    guard let radius = ProbeRadiusEntry.radius(typed: typed, descriptor: appState.descriptor) else { return }
                    ptychography.typedProbeRadiusPixels = radius
                }
                .accessibilityIdentifier("ptychography.probeRadius")
            }
            .help("The bright-field disk's radius the starting probe is built with, as py4DSTEM's convergence semi-angle. It is the calibrated radius until you type another; a typed one is used for this task only.")
            if let offer = appState.ptychographyExpectedRadiusOffer() {
                Label {
                    Text(offer.note).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)   // the sentence beside it says the same
                }
                .accessibilityIdentifier("ptychography.radiusNote")
                if let radius = offer.radius {
                    InspectorActionRow {
                        InspectorAdaptiveButton(
                            "Use \(CalibrationUnitConversion.displayNumber(Double(radius), digits: 3)) px", systemImage: "circle.dashed",
                            help: "Takes the radius that the convergence angle, voltage and Q scale give, for this task only, as py4DSTEM's ptychography takes the convergence semi-angle."
                        ) {
                            ptychography.typedProbeRadiusPixels = radius
                        }
                        .accessibilityIdentifier("ptychography.useExpectedRadius")
                    }
                }
            }
            if ptychography.typedProbeRadiusPixels != nil, appState.calibrationSession.calibration.probeRadius != nil {
                InspectorActionRow {
                    InspectorAdaptiveButton(
                        "Use Calibrated Radius", systemImage: "arrow.uturn.backward",
                        help: "Forgets the typed radius and uses the one Calibrate Origin measured or the file holds."
                    ) {
                        ptychography.typedProbeRadiusPixels = nil
                    }
                    .accessibilityIdentifier("ptychography.useCalibratedRadius")
                }
            }
            InspectorRow("Defocus") {
                NumericField(
                    "Defocus",
                    value: $ptychography.defocusAngstrom,
                    format: .number.precision(.fractionLength(0...1)),
                    unit: "Å"
                )
                .labelsHidden()
                .accessibilityHint("The probe's defocus; zero is the in-focus aperture")
            }
            .help("The probe's defocus, as py4DSTEM's defocus argument: the probe's C10 is minus this number. A defocused probe needs it; 0 is the in-focus aperture.")
            InspectorActionRow {
                InspectorAdaptiveButton(
                    "Use Parallax Fit", systemImage: "arrow.down.circle",
                    help: "Fills Defocus and the astigmatism from the parallax aberration fit: defocus is minus the fit's C1 (py4DSTEM's forward model stores C10 = -defocus and its Parallax returns C1 = C10), astigmatism is the fit's C12a and C12b (checked with no transpose only). Valid on the rotation branch the fit used: if the calibrated rotation (Prepare's R–Q rotation) is about 180° from the Fitted rotation (both in py4DSTEM's sign, as the status line compares them), use the opposite defocus sign - the wrong branch reconstructs a conjugated object, and nothing checks it here.",
                    hint: "Fills defocus and astigmatism from the fit; check the rotation branch sign"
                ) {
                    appState.usePtychographyProbeFromParallaxFit()
                }
                .disabled(appState.isBusy || appState.phaseContrast.parallaxAberrationFit == nil)
            }
            InspectorActionRow {
                InspectorAdaptiveButton(
                    "Reconstruct Object", systemImage: "circle.hexagongrid",
                    help: "Runs the CPU exact-shape, full-batch py4DSTEM gradient-descent reference engine."
                ) {
                    PendingEdits.run { await appState.runSingleslicePtychography() }
                }
                .disabled(!ProductWorkflow.mayRun(
                    .singleslicePtychography,
                    readiness: appState.productWorkflowReadiness, isBusy: appState.isBusy
                ))
            }
            InspectorDisclosure("Advanced ptychography", isExpanded: $showsAdvanced) {
            InspectorRow("Iterations") {
                NumericField(
                    "Iterations",
                    value: $ptychography.iterations,
                    format: .number
                )
                .labelsHidden()
            }
            InspectorRow("Step") {
                NumericField(
                    "Step",
                    value: $ptychography.stepSize,
                    format: .number.precision(.fractionLength(0...3))
                )
                .labelsHidden()
            }
            InspectorRow("Norm min") {
                NumericField(
                    "Norm min",
                    value: $ptychography.normalizationMinimum,
                    format: .number.precision(.fractionLength(0...3))
                )
                .labelsHidden()
            }
            InspectorRow("Astigmatism C12a") {
                NumericField(
                    "Astigmatism C12a",
                    value: $ptychography.c12aAngstrom,
                    format: .number.precision(.fractionLength(0...1)),
                    unit: "Å"
                )
                .labelsHidden()
            }
            InspectorRow("Astigmatism C12b") {
                NumericField(
                    "Astigmatism C12b",
                    value: $ptychography.c12bAngstrom,
                    format: .number.precision(.fractionLength(0...1)),
                    unit: "Å"
                )
                .labelsHidden()
            }
            InspectorRow("Fix probe") {
                Toggle("Fix probe", isOn: $ptychography.fixProbe)
                    .labelsHidden()
            }
            InspectorRow("Limit object transmission to 1") {
                Toggle(
                    "Limit object transmission to 1",
                    isOn: $ptychography.constrainObjectAmplitude
                )
                .labelsHidden()
                .accessibilityHint("Limits the object amplitude to 1 on every iteration")
            }
            .help("On by default, as in py4DSTEM, which limits the object to |O| ≤ 1 on every iteration of a complex object. Off lets the amplitude grow above 1.")
            InspectorRow("Pure-phase object") {
                Toggle(
                    "Pure-phase object",
                    isOn: $ptychography.purePhaseObject
                )
                .labelsHidden()
                .accessibilityHint("Sets the object amplitude to one after every iteration")
            }
            .help("Sets reconstructed object amplitude to one after every iteration.")
            if !ptychography.fixProbe {
                InspectorRow("Recenter probe each iteration") {
                    Toggle(
                        "Recenter probe each iteration",
                        isOn: $ptychography.fixProbeCenterOfMass
                    )
                    .labelsHidden()
                }
                InspectorRow("Constrain probe support") {
                    Toggle(
                        "Constrain probe support",
                        isOn: $ptychography.constrainProbeAmplitude
                    )
                    .labelsHidden()
                }
                if ptychography.constrainProbeAmplitude {
                    InspectorRow("Support radius") {
                        NumericField(
                            "Support radius",
                            value: $ptychography.probeAmplitudeRadius,
                            format: .number.precision(.fractionLength(0...3))
                        )
                        .labelsHidden()
                    }
                    InspectorRow("Edge width") {
                        NumericField(
                            "Edge width",
                            value: $ptychography.probeAmplitudeWidth,
                            format: .number.precision(.fractionLength(0...3))
                        )
                        .labelsHidden()
                    }
                }
            }
        }
        }
    }
}

// MARK: - Parallax: the four stages

/// Stage 4 ("Inspect or reconstruct products")'s completeness: true once
/// either of its own two products exists — the KDE-upsampled bright-field
/// reconstruction (`parallaxSubpixel`, published by `upsampleParallaxBF()`)
/// or the depth-sectioned stack (`parallaxDepth`, published by
/// `computeParallaxDepthSections()`) — matching the two content blocks stage
/// 4's own body shows (below).
///
/// Gate D: this used to also read `singleslicePtychography != nil`, a
/// copy-paste survivor with nothing to do with parallax — single-slice
/// ptychography is a wholly independent task of `WorkspaceArea.reconstruct`
/// (`SingleslicePtychographySection`, above), with its own run method
/// (`runSingleslicePtychography()`) and result type. Running it alone, with
/// zero parallax stages ever run, made this stage's checkmark and
/// accessibility value read "Complete". Presentation-only: stage 4 is
/// already `active` (and so already enabled) in every case where its own
/// `complete` flag would otherwise matter, so no gate on what Core computes
/// depended on this; `ParallaxStage4CompletenessTests` pins both products.
func parallaxStage4IsComplete(_ phaseContrast: PhaseContrastProduct) -> Bool {
    phaseContrast.parallaxSubpixel != nil || phaseContrast.parallaxDepth != nil
}

/// Backlog #39. The four stages of the staged bright-field
/// reconstruction, one `InspectorSection` each, carrying a status glyph
/// (the same ✓/number glyph the old progress block drew) as the section's
/// first element, and the controls for that stage as its rows. A completed
/// stage keeps its controls — Reset Alignment, the fields — so the chain
/// stays revisitable.
///
/// Every control here already carried its own prerequisite in `disabled(…)`
/// or an enclosing `if`, so a later stage is visible and inert rather than
/// absent: no gate is loosened by showing it.
private struct ParallaxStageSections: View {
    @Environment(AppState.self) private var appState
    @State private var showsResetAlignmentConfirmation = false
    @SceneStorage("phase.settings.parallaxAdvancedReconstruction.isExpanded") private var showsAdvancedReconstruction = false
    @SceneStorage("phase.settings.parallaxAdvancedDepth.isExpanded") private var showsAdvancedDepth = false

    var body: some View {
        @Bindable var appState = appState
        // `phaseContrast` is a `let` on AppState (seam 1, no forwarding
        // properties), so a chained `$phaseContrast.…` binding has
        // no writable key path; bind the owner itself, as `ReconstructionSettings`
        // already does for `appState.ptychography` below.
        @Bindable var phaseContrast = appState.phaseContrast
        stageSection(1, "Prepare preview") {
            InspectorActionRow {
                InspectorAdaptiveButton(
                    "Prepare Parallax Preview", systemImage: "waveform.path.ecg.rectangle"
                ) {
                    PendingEdits.run { await appState.prepareParallaxPreview() }
                }
                // C4(a): this entry point could bypass the same
                // five-calibration gate the toolbar asks for `.ptychography`;
                // every later stage guards on the previous stage's own
                // in-memory product, which cannot exist unless this one
                // already ran with calibration satisfied.
                .disabled(!ProductWorkflow.mayRun(
                    .ptychography, readiness: appState.productWorkflowReadiness, isBusy: appState.isBusy
                ))
            }
        }
        stageSection(2, "Align bright-field stack") {
            InspectorActionRow {
                let alignReason = ParallaxActionReason.alignNextLevel(
                    isBusy: appState.isBusy,
                    hasPreview: appState.phaseContrast.parallaxPreprocess != nil,
                    isComplete: appState.phaseContrast.parallaxAlignment?.isComplete == true
                )
                InspectorAdaptiveButton(
                    "Align Next Level", systemImage: "align.horizontal.center",
                    help: alignReason ?? "Runs the next py4DSTEM coarse-to-fine alignment bin with factor-8 matrix-DFT subpixel correlation."
                ) {
                    PendingEdits.run { await appState.alignParallaxNextLevel() }
                }
                .disabled(alignReason != nil)
                .accessibilityValue(alignReason ?? "")

                if appState.phaseContrast.parallaxAlignment != nil {
                    InspectorAdaptiveButton(
                        "Reset Alignment", systemImage: "arrow.uturn.backward.circle",
                        help: "Discard completed alignment levels and return to the immutable preprocessed preview."
                    ) {
                        showsResetAlignmentConfirmation = true
                    }
                    .disabled(appState.isBusy)
                }
            }
        }
        stageSection(3, "Fit and correct phase") {
            InspectorActionRow {
                let fitReason = ParallaxActionReason.fitAberrations(
                    isBusy: appState.isBusy,
                    alignmentComplete: appState.phaseContrast.parallaxAlignment?.isComplete == true
                )
                InspectorAdaptiveButton(
                    "Fit Aberrations", systemImage: "waveform.path",
                    help: fitReason ?? "Fits py4DSTEM's low-order polar decomposition and default recursive higher-order gradient basis without changing calibration."
                ) {
                    appState.fitParallaxAberrations()
                }
                .disabled(fitReason != nil)
                .accessibilityValue(fitReason ?? "")
            }
            if appState.phaseContrast.parallaxHigherOrderFit != nil {
                InspectorRow("Low-pass") {
                    NumericField(
                        "Low-pass",
                        value: $phaseContrast.parallaxQLowpassInvAngstrom,
                        format: .number.precision(.fractionLength(0...4)),
                        unit: "Å⁻¹"
                    )
                    .labelsHidden()
                }
                InspectorRow("High-pass") {
                    NumericField(
                        "High-pass",
                        value: $phaseContrast.parallaxQHighpassInvAngstrom,
                        format: .number.precision(.fractionLength(0...4)),
                        unit: "Å⁻¹"
                    )
                    .labelsHidden()
                }
                InspectorActionRow {
                    InspectorAdaptiveButton(
                        "Correct Phase", systemImage: "wand.and.stars",
                        help: "Applies the fitted even/odd aberration CTF. Zero cutoff values disable the corresponding Butterworth filter."
                    ) {
                        PendingEdits.run { await appState.correctParallaxPhase() }
                    }
                    .disabled(appState.isBusy)
                }
            }
        }
        stageSection(4, "Inspect or reconstruct products") {
            if appState.phaseContrast.parallaxAlignment?.isComplete == true {
                InspectorRow("KDE σ") {
                    NumericField(
                        "KDE σ",
                        value: $phaseContrast.parallaxKDESigmaPixels,
                        format: .number.precision(.fractionLength(0...3)),
                        unit: "px"
                    )
                    .labelsHidden()
                }
                InspectorDisclosure("Advanced reconstruction", isExpanded: $showsAdvancedReconstruction) {
                    InspectorRow("Auto factor") {
                        NumericField(
                            "Auto factor",
                            value: $phaseContrast.parallaxKDEUpsampleFactor,
                            format: .number.precision(.fractionLength(0...3))
                        )
                        .labelsHidden()
                    }
                    InspectorRow("Lanczos (0=off)") {
                        NumericField(
                            "Lanczos (0=off)",
                            value: $phaseContrast.parallaxKDELanczosOrder,
                            format: .number
                        )
                        .labelsHidden()
                    }
                    InspectorRow("Position iters") {
                        NumericField(
                            "Position iters",
                            value: $phaseContrast.parallaxPositionCorrectionIterations,
                            format: .number
                        )
                        .labelsHidden()
                    }
                    InspectorRow("Sinc low-pass") {
                        Toggle("Sinc low-pass", isOn: $phaseContrast.parallaxKDELowpass)
                            .labelsHidden()
                    }
                    if appState.phaseContrast.parallaxPositionCorrectionIterations > 0 {
                        InspectorRow("Checkerboard position steps") {
                            Toggle(
                                "Checkerboard position steps",
                                isOn: $phaseContrast.parallaxPositionCorrectionCheckerboard
                            )
                            .labelsHidden()
                        }
                    }
                }
                InspectorActionRow {
                    InspectorAdaptiveButton(
                        "Upsample BF", systemImage: "arrow.up.left.and.arrow.down.right",
                        help: "Zero factor selects py4DSTEM's BF/DF sampling heuristic; σ is specified in input pixels."
                    ) {
                        PendingEdits.run { await appState.upsampleParallaxBF() }
                    }
                    .disabled(appState.isBusy)
                }
            }
            if appState.phaseContrast.parallaxHigherOrderFit != nil {
                InspectorRow("Depth start") {
                    NumericField(
                        "Depth start",
                        value: $phaseContrast.parallaxDepthStartAngstrom,
                        format: .number.precision(.fractionLength(0...1)),
                        unit: "Å"
                    )
                    .labelsHidden()
                }
                InspectorRow("Depth end") {
                    NumericField(
                        "Depth end",
                        value: $phaseContrast.parallaxDepthEndAngstrom,
                        format: .number.precision(.fractionLength(0...1)),
                        unit: "Å"
                    )
                    .labelsHidden()
                }
                InspectorRow("Info limit") {
                    NumericField(
                        "Info limit",
                        value: $phaseContrast.parallaxDepthInformationLimit,
                        format: .number.precision(.fractionLength(0...4)),
                        unit: "Å⁻¹"
                    )
                    .labelsHidden()
                }
                InspectorDisclosure("Advanced depth settings", isExpanded: $showsAdvancedDepth) {
                    InspectorRow("Planes") {
                        NumericField(
                            "Planes",
                            value: $phaseContrast.parallaxDepthPlaneCount,
                            format: .number
                        )
                        .labelsHidden()
                    }
                    InspectorRow("Power") {
                        NumericField(
                            "Power",
                            value: $phaseContrast.parallaxDepthInformationPower,
                            format: .number.precision(.fractionLength(0...2))
                        )
                        .labelsHidden()
                    }
                    InspectorRow("Use full fitted CTF") {
                        Toggle("Use full fitted CTF", isOn: $phaseContrast.parallaxDepthUseFullFit)
                            .labelsHidden()
                    }
                }
                InspectorActionRow {
                    InspectorAdaptiveButton("Compute Depth Stack", systemImage: "square.3.layers.3d") {
                        PendingEdits.run { await appState.computeParallaxDepthSections() }
                    }
                    .disabled(appState.isBusy)
                }
            }
        }
        .confirmationDialog(
            "Reset alignment?",
            isPresented: $showsResetAlignmentConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset Alignment", role: .destructive) {
                appState.resetParallaxAlignment()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The completed alignment levels will be discarded and the prepared preview retained.")
        }
    }

    @ViewBuilder
    private func stageSection<Content: View>(
        _ number: Int, _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        let complete = stageIsComplete(number)
        let active = number == currentStage
        // The status glyph — a filled checkmark once complete, the stage
        // number while pending or current — is always visible in the
        // header, not a row inside it, and the title reads emphasized while
        // this is the active stage: the pipeline's order is enforced HERE
        // and nowhere else (`upsampleParallaxBF()` guards only on a complete
        // alignment, `computeParallaxDepthSections()` only on the
        // higher-order fit, so Core would happily run stage 4 before Correct
        // Phase), and a collapsed, unemphasized, unmarked section would lose
        // the one place that order is explained. Showing every stage and
        // disabling it, rather than rendering nothing for a pending one, is
        // no looser — the constraint is enforced the same way, just visibly.
        InspectorSection(
            title,
            icon: Image(systemName: complete ? "checkmark.circle.fill" : "\(number).circle"),
            emphasized: active,
            status: RoomAccessibilityText.stageStatus(complete: complete, active: active)
        ) {
            content()
                .disabled(!(active || complete))
        }
        .announcing(complete ? RoomAccessibilityText.stageComplete(title: title) : nil)
        .accessibilityIdentifier("reconstruct.stage.\(number)")
    }

    private func stageIsComplete(_ number: Int) -> Bool {
        switch number {
        case 1: appState.phaseContrast.parallaxPreprocess != nil
        case 2: appState.phaseContrast.parallaxAlignment?.isComplete == true
        case 3: appState.phaseContrast.parallaxCorrection != nil
        default: parallaxStage4IsComplete(appState.phaseContrast)
        }
    }

    /// The stage the workflow is on — the first one not yet complete.
    private var currentStage: Int {
        (1...4).first { !stageIsComplete($0) } ?? 4
    }
}

// MARK: - Parallax: what is on screen

/// The displayed-product pickers deliberately stay outside the stages,
/// because they choose what is on screen right now rather than
/// parameterising a step.
private struct ParallaxProductSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if !appState.availableParallaxProducts.isEmpty {
            // Untitled at HEAD (a bare `Section`), and left that way: this
            // picker isn't a group of settings with a name of its own, and
            // "Product" collided with the Info tab's own "Product" section
            // before `inspectorScope` scoped the two apart (F1) — moot now,
            // but a title here would still invent a name this picker never
            // had (F6, `InspectorGroup`).
            InspectorGroup {
                InspectorRow("Displayed product") {
                    Picker(
                        "Displayed product",
                        selection: Binding(
                            get: { appState.phaseContrast.parallaxResultProduct },
                            set: appState.showParallaxProduct
                        )
                    ) {
                        ForEach(appState.availableParallaxProducts) { product in
                            Text(product.rawValue).tag(product)
                        }
                    }
                    .labelsHidden()
                }
                if let depth = appState.phaseContrast.parallaxDepth {
                    InspectorRow("Depth plane") {
                        Picker(
                            "Depth plane",
                            selection: Binding(
                                get: { appState.phaseContrast.parallaxDepthSelectedIndex },
                                set: appState.selectParallaxDepthPlane
                            )
                        ) {
                            ForEach(depth.depthsAngstrom.indices, id: \.self) { index in
                                Text(String(format: "%.1f Å", locale: .autoupdatingCurrent, depth.depthsAngstrom[index]))
                                    .tag(index)
                            }
                        }
                        .labelsHidden()
                    }
                }
                if let iterative = appState.phaseContrast.singleslicePtychography {
                    InspectorValueRow(
                        "Ptychography",
                        "\(iterative.errorHistory.count) iterations"
                    )
                    ScientificHistoryPlot(
                        title: "Gradient descent error",
                        values: iterative.errorHistory,
                        scale: .logarithmic
                    )
                }
            }
        }
    }
}

// MARK: - Parallax: run details

private struct ParallaxRunDetailsSection: View {
    @Environment(AppState.self) private var appState
    @SceneStorage("phase.settings.runDetails.isExpanded") private var showsRunDetails = false

    var body: some View {
        if let preview = appState.phaseContrast.parallaxPreprocess {
            InspectorSection("Run details", expanded: $showsRunDetails) {
                InspectorValueRow("BF detector pixels",
                                   "\(preview.brightFieldPixelCount)")
                InspectorValueRow(
                    "Stack",
                    "\(preview.brightFieldPixelCount) × \(preview.stackHeight) × \(preview.stackWidth)"
                )
                InspectorValueRow(
                    "Stack memory",
                    displayByteString(preview.residentStackByteCount)
                )
                InspectorValueRow(
                    "Electron wavelength",
                    String(format: "%.5f Å", locale: .autoupdatingCurrent, preview.calibration.wavelengthAngstrom)
                )
                InspectorValueRow(
                    "Probe-angle extent",
                    String(format: "%.2f mrad", locale: .autoupdatingCurrent, preview.maximumProbeAngleMrad)
                )
                InspectorValueRow(
                    "Initial mismatch",
                    String(format: "%.4f", locale: .autoupdatingCurrent, preview.initialError)
                )
                if let alignment = appState.phaseContrast.parallaxAlignment {
                    ParallaxAlignmentDetails(alignment: alignment)
                }
            }
        } else {
            // R27 (owner decision): stateful and SPECIFIC. The generic
            // orange sentence sat under a green "Core calibrated" badge and
            // read as a false alarm — while the actual gap (ptychography also
            // needs the R scale and voltage, beyond "core") stayed invisible.
            // Name what is missing; go quiet gray when nothing is.
            let missingForPtycho = ProductWorkflow.prerequisites(
                for: .ptychography,
                readiness: appState.productWorkflowReadiness
            )
            InspectorSection("Run details") {
                if missingForPtycho.isEmpty {
                    InspectorNote("All reconstruction requirements are met.")
                } else {
                    // The enumeration itself belongs to Requirements at the
                    // top of this same column (#21, one owner). What is NOT
                    // said there, and is the scientific point, is that the
                    // missing values are refused rather than assumed.
                    InspectorNote("Missing values are rejected rather than guessed — see Requirements above.")
                }
            }
        }
    }
}

/// The alignment half of "Run details", split out so the type-checker sees
/// two modest bodies rather than one very large one.
private struct ParallaxAlignmentDetails: View {
    @Environment(AppState.self) private var appState
    let alignment: ParallaxAlignmentResult

    var body: some View {
        InspectorValueRow(
            "Aligned level",
            "\(alignment.completedBins.count)/\(alignment.alignmentSchedule.count) · bin \(alignment.alignmentBin) · \(alignment.groups.count) groups"
        )
        InspectorValueRow(
            "Bin schedule",
            alignment.alignmentSchedule
                .map(String.init).joined(separator: " → ")
        )
        InspectorValueRow(
            "Correlation",
            "matrix DFT ×\(alignment.upsampleFactor)"
        )
        InspectorValueRow(
            "Maximum shift",
            String(format: "%.2f px", locale: .autoupdatingCurrent, alignment.maximumShiftPixels)
        )
        InspectorValueRow(
            "Aligned mismatch",
            String(format: "%.4f", locale: .autoupdatingCurrent, alignment.currentError)
        )
        ScientificHistoryPlot(
            title: "Alignment mismatch",
            values: alignment.errorHistory,
            scale: .logarithmic,
            xName: "alignment step"
        )
        InspectorNote(alignment.isComplete
             ? "Coarse-to-fine alignment schedule complete; aberration fitting and correction remain pending."
             : "Continue with the next bin; cancellation retains this completed level.")
        if let fit = appState.phaseContrast.parallaxAberrationFit {
            InspectorValueRow(
                "Fitted rotation",
                RQRotationConvention.degreesText(fit.rotationRad * 180 / .pi, decimals: 2)
            )
            InspectorValueRow("C1", String(format: "%.1f Å", locale: .autoupdatingCurrent, fit.c1Angstrom))
            InspectorValueRow(
                "C12a / C12b",
                "\(Num.fixed(Double(fit.c12aAngstrom), 1)) / \(Num.fixed(Double(fit.c12bAngstrom), 1)) Å"
            )
            // No shift-fit residual row (review b4, 2026-10-02): zero by construction on every dataset (lane R4, the status line's
            // comment in AppState+PhaseContrast.fitParallaxAberrations), a number that cannot move.
            InspectorNote("Diagnostic fit only; calibration and aligned data are unchanged.")
            ParallaxFitDetails()
        }
    }
}

/// The higher-order fit, the correction and the KDE reconstruction.
private struct ParallaxFitDetails: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if let higher = appState.phaseContrast.parallaxHigherOrderFit {
            InspectorValueRow(
                "Higher-order fit",
                "\(higher.terms.count) terms · \(higher.fitMethod.rawValue)"
            )
            InspectorValueRow(
                "Higher-order RMS",
                String(format: "%.4f Å", locale: .autoupdatingCurrent, higher.rmsResidualAngstrom)
            )
            let coefficients = zip(higher.terms, higher.coefficientsAngstrom)
                .map { term, coefficient in
                    "C\(term.radialOrder)\(term.angularOrder)\(term.component == 0 ? "a" : "b") \(String(format: "%.1f", locale: .autoupdatingCurrent, coefficient))"
                }
                .joined(separator: " · ")
            Text(coefficients)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .selectableText(coefficients)
        }
        if let correction = appState.phaseContrast.parallaxCorrection {
            InspectorValueRow(
                "Phase correction",
                correction.usedFullFit
                    ? "full CTF · DC removed"
                    : "C1 fallback · DC removed"
            )
        }
        if let subpixel = appState.phaseContrast.parallaxSubpixel {
            InspectorValueRow(
                "KDE reconstruction",
                "×\(Num.fixed(Double(subpixel.upsampleFactor), 2)) · \(Num.fixed(Double(subpixel.outputSamplingAngstrom), 4)) Å/px"
            )
            InspectorValueRow(
                "KDE output",
                // Width × height, UI's one order for a shape.
                "\(subpixel.croppedBF.width) × \(subpixel.croppedBF.height)"
            )
            if !subpixel.positionCorrectionScores.isEmpty {
                ScientificHistoryPlot(
                    title: "Position correction score",
                    values: subpixel.positionCorrectionScores,
                    xName: "position iteration"
                )
            }
        }
    }
}

// MARK: - Diagnostic history plot

/// Compact interactive plot for a retained analysis history — the alignment
/// mismatch, the ptychography error, the position-correction score.
///
/// Scientific drawing, so it draws: dragging selects an existing finite
/// sample, and gaps stay visible where a sample is not finite (or not
/// positive on a log scale) rather than being interpolated over. The geometry
/// itself is `Core`'s `ScientificSeriesGeometry`, so what is plotted is
/// decided outside the view. Its one height comes from `LayoutPolicy`.
private struct ScientificHistoryPlot: View {
    let title: String
    let values: [Float]
    var scale: ScientificSeriesScale = .linear
    /// What one sample is (the x axis): "iteration", "alignment iteration".
    var xName = "iteration"
    @State private var selectedIndex: Int?

    private var geometry: ScientificSeriesGeometry {
        ScientificSeriesGeometry.make(values: values, scale: scale)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.caption)
                Spacer()
                Text(selectionLabel)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                Canvas { context, size in
                    let inset = CGRect(x: 3, y: 3, width: max(0, size.width - 6),
                                       height: max(0, size.height - 6))
                    for fraction in [0.0, 0.5, 1.0] {
                        let y = inset.maxY - inset.height * fraction
                        context.stroke(Path { path in
                            path.move(to: CGPoint(x: inset.minX, y: y))
                            path.addLine(to: CGPoint(x: inset.maxX, y: y))
                        }, with: .color(.secondary.opacity(0.15)), lineWidth: 0.5)
                    }
                    for segment in geometry.segments where !segment.isEmpty {
                        let path = Path { path in
                            for (offset, point) in segment.enumerated() {
                                let mapped = CGPoint(
                                    x: inset.minX + inset.width * point.x,
                                    y: inset.maxY - inset.height * point.y
                                )
                                offset == 0 ? path.move(to: mapped) : path.addLine(to: mapped)
                            }
                        }
                        context.stroke(path, with: .color(.accentColor), lineWidth: 1.5)
                    }
                    if let point = geometry.point(at: effectiveSelection) {
                        let center = CGPoint(x: inset.minX + inset.width * point.x,
                                             y: inset.maxY - inset.height * point.y)
                        context.fill(
                            Path(ellipseIn: CGRect(x: center.x - 3, y: center.y - 3,
                                                   width: 6, height: 6)),
                            with: .color(.accentColor)
                        )
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    let x = min(1, max(0, value.location.x / max(1, proxy.size.width)))
                    selectedIndex = geometry.nearestIndex(toUnitX: x)
                })
            }
            .frame(height: LayoutPolicy.diagnosticPlotHeight)
            // Full keyboard access: Tab to the plot (the system focus ring shows), Left / Right step the selected sample, as the
            // VoiceOver adjustable action below does. A held key repeats.
            .focusable()
            .onKeyPress(phases: [.down, .repeat]) { press in
                switch press.key {
                case .leftArrow: return stepSelection(by: -1)
                case .rightArrow: return stepSelection(by: 1)
                default: return .ignored
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(selectionLabel)
            .accessibilityHint("Adjust to inspect finite samples")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: _ = stepSelection(by: 1)
                case .decrement: _ = stepSelection(by: -1)
                @unknown default: break
                }
            }
            // The axes in words, under the plot: the y range of the finite samples (the plot's bottom and top) and the x name.
            HStack(spacing: 8) {
                Text(HistoryAxisText.yRange(geometry, scale: scale) ?? "No finite samples")
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 4)
                Text(HistoryAxisText.xCount(geometry.points.count, name: xName))
                    .lineLimit(1)
                    .fixedSize()
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("history.axes")
        }
        .onChange(of: values) { selectedIndex = nil }
    }

    private var effectiveSelection: Int? { selectedIndex ?? geometry.points.last?.index }

    /// Move the selection by one finite sample; `.ignored` when the plot has none (the key then passes on).
    private func stepSelection(by offset: Int) -> KeyPress.Result {
        guard let next = RoomAccessibilityText.steppedSample(
            finiteIndices: geometry.points.map(\.index), current: effectiveSelection, offset: offset) else { return .ignored }
        selectedIndex = next
        return .handled
    }

    private var selectionLabel: String {
        guard let point = geometry.point(at: effectiveSelection) else { return "No finite samples" }
        return "#\(point.index)  \(String(format: "%.5g", locale: .autoupdatingCurrent, point.value))"
    }
}

/// The history plot's axes as words: the y range (the plot spans the finite samples' minimum to maximum, on a log scale of their
/// log) and what the x axis counts. Pure, so a test pins the numbers; the plot only prints them.
nonisolated enum HistoryAxisText {
    /// "0.0021 – 0.84 · log scale", or nil when no sample is finite (and positive, on a log scale).
    static func yRange(_ geometry: ScientificSeriesGeometry, scale: ScientificSeriesScale) -> String? {
        let values = geometry.points.map(\.value)
        guard let low = values.min(), let high = values.max() else { return nil }
        let range = "\(String(format: "%.3g", locale: .autoupdatingCurrent, low)) – \(String(format: "%.3g", locale: .autoupdatingCurrent, high))"
        return scale == .logarithmic ? "\(range) · log scale" : "\(range) · linear"
    }

    /// "42 iterations", "1 iteration" (the samples plotted, gaps not counted).
    static func xCount(_ count: Int, name: String) -> String {
        "\(count) \(name)\(count == 1 ? "" : "s")"
    }
}

/// Why a parallax stage button is dimmed (drive 14: Align Next Level and Fit Aberrations dimmed with no reason).
/// `.disabled` binds to the same nil-ness, so the reason and the state cannot disagree.
nonisolated enum ParallaxActionReason {
    static func alignNextLevel(isBusy: Bool, hasPreview: Bool, isComplete: Bool) -> String? {
        if isBusy { return ResultsActionReason.busy }
        if !hasPreview { return "Prepare the parallax preview first." }
        return isComplete ? "Every alignment level is done; Reset Alignment starts again." : nil
    }

    static func fitAberrations(isBusy: Bool, alignmentComplete: Bool) -> String? {
        if isBusy { return ResultsActionReason.busy }
        return alignmentComplete ? nil : "Align every level first (Align Next Level)."
    }
}
