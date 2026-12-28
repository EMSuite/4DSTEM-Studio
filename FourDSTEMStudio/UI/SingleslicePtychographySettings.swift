//
//  SingleslicePtychographySettings.swift
//  Single-slice ptychography in the inspector.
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
