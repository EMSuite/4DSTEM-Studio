//
//  ParallaxSettings.swift
//  Parallax in the inspector: its four stages, the image on screen and the details of the run.
//

import ShellControls
import ShellInspector
import ShellLayout
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import CuboPhase
import DSTEMCore
import DSTEMSession
import enum CuboParallax.ParallaxAberrationFitMethod
import struct CuboParallax.ParallaxAberrationFitResult
import struct CuboParallax.ParallaxAberrationTerm
import struct CuboParallax.ParallaxHigherOrderAberrationFitResult
import struct CuboParallax.ParallaxHigherOrderAberrationOptions
import struct CuboParallax.ParallaxLowOrderAberrationOptions
import struct CuboParallax.ParallaxPhysicalShift
#endif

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
/// (`SingleslicePtychographySection`), with its own run method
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
struct ParallaxStageSections: View {
    @Environment(AppState.self) private var appState
    @State private var showsResetAlignmentConfirmation = false
    @SceneStorage("phase.settings.parallaxAdvancedReconstruction.isExpanded") private var showsAdvancedReconstruction = false
    @SceneStorage("phase.settings.parallaxAdvancedDepth.isExpanded") private var showsAdvancedDepth = false

    var body: some View {
        @Bindable var appState = appState
        // `phaseContrast` is a `let` on AppState (seam 1, no forwarding
        // properties), so a chained `$phaseContrast.…` binding has
        // no writable key path; bind the owner itself, as
        // `SingleslicePtychographySection` does for `appState.ptychography`.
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
struct ParallaxProductSection: View {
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

struct ParallaxRunDetailsSection: View {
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
            xName: "Alignment step"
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
                    xName: "Position iteration"
                )
            }
        }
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
