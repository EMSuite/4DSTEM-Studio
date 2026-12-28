//
//  AdvancedDiskDetectionSettings.swift
//  Bragg Disks in the inspector: the advanced detection parameters, and their bindings to the fields with their limits.
//

import ShellControls
import ShellInspector
import ShellLayout
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DiffractoCore
import DSTEMCore
import DSTEMSession
#endif

/// The less commonly changed signal/filter parameters, as their own collapsed
/// section — a sibling of the basic rows, not a child of them.
struct AdvancedDiskDetectionSection: View {
    @Environment(AppState.self) private var appState
    @SceneStorage("map.settings.advancedDetection.isExpanded") private var showsAdvanced = false
    @State private var showsResetConfirmation = false

    private var detectorMinimum: Int {
        guard let descriptor = appState.descriptor else { return 1 }
        return max(1, min(descriptor.qx, descriptor.qy))
    }

    private var maximumEdgeBoundary: Int {
        appState.diskDetectionContext?.maximumEdgeBoundary
            ?? max(1, (detectorMinimum - 1) / 2)
    }

    var body: some View {
        InspectorSection("Advanced detection", expanded: $showsAdvanced) {
            // These are py4DSTEM algorithm kwargs without a physical unit:
            // keep them together behind the remembered Advanced disclosure.
            AdjustmentSlider(
                DiskDetectionParameterID.correlationPower.title,
                value: doubleBinding(floatBinding(
                    appState, \.corrPower, in: floatEditorRange(.correlationPower)
                )),
                in: DiskDetectionParameterID.correlationPower.editorRange ?? 0...1,
                step: DiskDetectionParameterID.correlationPower.editorStep,
                format: .number.precision(.fractionLength(2))
            )
            .help(DiskDetectionParameterID.correlationPower.explanation)

            InspectorRow(DiskDetectionParameterID.subpixel.title) {
                Picker(
                    DiskDetectionParameterID.subpixel.title,
                    selection: parameterBinding(appState, \.subpixel)
                ) {
                    ForEach(SubpixelMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                .help(DiskDetectionParameterID.subpixel.explanation)
            }

            InspectorRow(DiskDetectionParameterID.maximumPeaks.title) {
                Stepper(value: maximumPeaksBinding(appState), in: 1...500) {
                    Text("\(appState.diskDetection.diskParams.maxNumPeaks)")
                }
                .accessibilityLabel(DiskDetectionParameterID.maximumPeaks.title)
                .accessibilityValue("\(appState.diskDetection.diskParams.maxNumPeaks)")
            }
            .help(DiskDetectionParameterID.maximumPeaks.explanation)

            // Signal conditioning.
            AdjustmentSlider(
                DiskDetectionParameterID.patternSigma.title,
                value: doubleBinding(floatBinding(
                    appState, \.sigmaDP, in: floatEditorRange(.patternSigma)
                )),
                in: DiskDetectionParameterID.patternSigma.editorRange ?? 0...1,
                step: DiskDetectionParameterID.patternSigma.editorStep,
                format: .number.precision(.fractionLength(1)),
                unit: "px"
            )
            .help(DiskDetectionParameterID.patternSigma.explanation)

            AdjustmentSlider(
                DiskDetectionParameterID.correlationSigma.title,
                value: doubleBinding(floatBinding(
                    appState, \.sigmaCC, in: floatEditorRange(.correlationSigma)
                )),
                in: DiskDetectionParameterID.correlationSigma.editorRange ?? 0...1,
                step: DiskDetectionParameterID.correlationSigma.editorStep,
                format: .number.precision(.fractionLength(1)),
                unit: "px"
            )
            .help(DiskDetectionParameterID.correlationSigma.explanation)

            // Peak acceptance.
            InspectorRow(DiskDetectionParameterID.minimumAbsoluteIntensity.title) {
                NumericField(
                    DiskDetectionParameterID.minimumAbsoluteIntensity.title,
                    value: nonnegativeFloatBinding(appState, \.minAbsoluteIntensity),
                    format: .number.precision(.significantDigits(1...5)),
                    unit: "CC"
                )
            }
            .help(DiskDetectionParameterID.minimumAbsoluteIntensity.explanation)

            InspectorRow(DiskDetectionParameterID.minimumRelativeIntensity.title) {
                NumericField(
                    DiskDetectionParameterID.minimumRelativeIntensity.title,
                    value: relativeIntensityPercentBinding(appState),
                    format: .number.precision(.fractionLength(0...3)),
                    unit: "%"
                )
            }
            .help(DiskDetectionParameterID.minimumRelativeIntensity.explanation)

            InspectorRow(DiskDetectionParameterID.relativeReferencePeak.title) {
                Stepper(
                    value: relativePeakRankBinding(appState),
                    in: 1...max(1, appState.diskDetection.diskParams.maxNumPeaks)
                ) {
                    Text("#\(appState.diskDetection.diskParams.relativeToPeak + 1)")
                }
                .accessibilityLabel(DiskDetectionParameterID.relativeReferencePeak.title)
                .accessibilityValue(RoomAccessibilityText.referencePeak(
                    zeroBasedIndex: appState.diskDetection.diskParams.relativeToPeak))
            }
            .help(DiskDetectionParameterID.relativeReferencePeak.explanation)

            // On a pattern whose direct beam saturates, "0.5% of the
            // maximum" is 0.5% of a plateau. The reference can exclude the
            // beam; 0 keeps py4DSTEM's rule and nothing shipped moves.
            InspectorRow(DiskDetectionParameterID.relativeReferenceMinimumRadius.title) {
                Stepper(
                    value: floatBinding(appState, \.relativeReferenceMinimumRadiusPx, in: 0...Float(detectorMinimum)),
                    in: 0...Float(detectorMinimum),
                    step: 1
                ) {
                    Text(String(
                        format: "%.0f px",
                        appState.diskDetection.diskParams.relativeReferenceMinimumRadiusPx
                    ))
                }
                .accessibilityLabel(DiskDetectionParameterID.relativeReferenceMinimumRadius.title)
                .accessibilityValue(RoomAccessibilityText.pixels(
                    Double(appState.diskDetection.diskParams.relativeReferenceMinimumRadiusPx.rounded())))
            }
            .help(DiskDetectionParameterID.relativeReferenceMinimumRadius.explanation)

            InspectorRow(DiskDetectionParameterID.minimumPeakSpacing.title) {
                Stepper(
                    value: floatBinding(appState, \.minPeakSpacing, in: 0...Float(detectorMinimum)),
                    in: 0...Float(detectorMinimum),
                    step: 1
                ) {
                    Text(String(
                        format: "%.0f px",
                        appState.diskDetection.diskParams.minPeakSpacing
                    ))
                }
                .accessibilityLabel(DiskDetectionParameterID.minimumPeakSpacing.title)
                .accessibilityValue(RoomAccessibilityText.pixels(
                    Double(appState.diskDetection.diskParams.minPeakSpacing.rounded())))
            }
            .help(DiskDetectionParameterID.minimumPeakSpacing.explanation)

            InspectorRow(DiskDetectionParameterID.edgeBoundary.title) {
                Stepper(
                    value: intBinding(appState, \.edgeBoundary, in: 1...maximumEdgeBoundary),
                    in: 1...maximumEdgeBoundary
                ) {
                    Text("\(appState.diskDetection.diskParams.edgeBoundary) px")
                }
                .accessibilityLabel(DiskDetectionParameterID.edgeBoundary.title)
                .accessibilityValue(RoomAccessibilityText.pixels(Double(appState.diskDetection.diskParams.edgeBoundary)))
            }
            .help(DiskDetectionParameterID.edgeBoundary.explanation)

            // Fourier localization.
            if appState.diskDetection.diskParams.subpixel == .multicorr {
                InspectorRow(DiskDetectionParameterID.upsampleFactor.title) {
                    Stepper(
                        value: intBinding(appState, \.upsampleFactor, in: 4...64),
                        in: 4...64,
                        step: 4
                    ) {
                        Text("\(appState.diskDetection.diskParams.upsampleFactor)×")
                    }
                    .accessibilityLabel(DiskDetectionParameterID.upsampleFactor.title)
                    .accessibilityValue(RoomAccessibilityText.upsampleFactor(appState.diskDetection.diskParams.upsampleFactor))
                }
                .help(DiskDetectionParameterID.upsampleFactor.explanation)
            }

            InspectorNote("Changes update the rings on the current CBED. Run the toolbar's full-scan action to apply them to strain and ACOM.")

            InspectorActionRow {
                InspectorAdaptiveButton("Reset Recommended Settings", systemImage: "arrow.counterclockwise") {
                    showsResetConfirmation = true
                }
                .disabled(appState.isBusy)
                .accessibilityIdentifier("disk.resetParameters")
            }
        }
        .accessibilityIdentifier("disk.advancedDisclosure")
        .confirmationDialog(
            "Reset recommended detection settings?",
            isPresented: $showsResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset Recommended Settings", role: .destructive) {
                appState.resetDiskDetectionParams()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The current disk detection parameters will be replaced with the recommended defaults.")
        }
    }
}

/// Bridges a `Float` parameter binding to the `Double` `AdjustmentSlider`
/// expects; the clamping stays in the wrapped `Float` binding, unchanged.
private func doubleBinding(_ floatBinding: Binding<Float>) -> Binding<Double> {
    Binding(
        get: { Double(floatBinding.wrappedValue) },
        set: { floatBinding.wrappedValue = Float($0) }
    )
}

private func floatEditorRange(
    _ parameter: DiskDetectionParameterID
) -> ClosedRange<Float> {
    let range = parameter.editorRange ?? 0...1
    return Float(range.lowerBound)...Float(range.upperBound)
}

private func parameterBinding<Value>(
    _ appState: AppState,
    _ keyPath: WritableKeyPath<DiskDetectionParams, Value>
) -> Binding<Value> {
    Binding(
        get: { appState.diskDetection.diskParams[keyPath: keyPath] },
        set: { value in
            var params = appState.diskDetection.diskParams
            params[keyPath: keyPath] = value
            appState.diskDetection.diskParams = params
        }
    )
}

private func floatBinding(
    _ appState: AppState,
    _ keyPath: WritableKeyPath<DiskDetectionParams, Float>,
    in range: ClosedRange<Float>
) -> Binding<Float> {
    Binding(
        get: { appState.diskDetection.diskParams[keyPath: keyPath] },
        set: { value in
            var params = appState.diskDetection.diskParams
            params[keyPath: keyPath] = min(max(value, range.lowerBound), range.upperBound)
            appState.diskDetection.diskParams = params
        }
    )
}

private func nonnegativeFloatBinding(
    _ appState: AppState,
    _ keyPath: WritableKeyPath<DiskDetectionParams, Float>
) -> Binding<Float> {
    Binding(
        get: { appState.diskDetection.diskParams[keyPath: keyPath] },
        set: { value in
            var params = appState.diskDetection.diskParams
            params[keyPath: keyPath] = value.isFinite ? max(0, value) : 0
            appState.diskDetection.diskParams = params
        }
    )
}

private func intBinding(
    _ appState: AppState,
    _ keyPath: WritableKeyPath<DiskDetectionParams, Int>,
    in range: ClosedRange<Int>
) -> Binding<Int> {
    Binding(
        get: { appState.diskDetection.diskParams[keyPath: keyPath] },
        set: { value in
            var params = appState.diskDetection.diskParams
            params[keyPath: keyPath] = min(max(value, range.lowerBound), range.upperBound)
            appState.diskDetection.diskParams = params
        }
    )
}

private func maximumPeaksBinding(_ appState: AppState) -> Binding<Int> {
    Binding(
        get: { appState.diskDetection.diskParams.maxNumPeaks },
        set: { value in
            var params = appState.diskDetection.diskParams
            params.maxNumPeaks = min(max(value, 1), 500)
            params.relativeToPeak = min(params.relativeToPeak, params.maxNumPeaks - 1)
            appState.diskDetection.diskParams = params
        }
    )
}

/// py4DSTEM stores this value as a fraction. Percent is easier to reason
/// about in a compact UI while preserving the exact underlying parameter.
private func relativeIntensityPercentBinding(_ appState: AppState) -> Binding<Double> {
    Binding(
        get: { Double(appState.diskDetection.diskParams.minRelativeIntensity) * 100 },
        set: { value in
            var params = appState.diskDetection.diskParams
            let finite = value.isFinite ? value : 0
            params.minRelativeIntensity = Float(min(max(finite, 0), 100) / 100)
            appState.diskDetection.diskParams = params
        }
    )
}

private func relativePeakRankBinding(_ appState: AppState) -> Binding<Int> {
    Binding(
        get: { appState.diskDetection.diskParams.relativeToPeak + 1 },
        set: { rank in
            var params = appState.diskDetection.diskParams
            params.relativeToPeak = min(
                max(0, rank - 1), max(0, params.maxNumPeaks - 1)
            )
            appState.diskDetection.diskParams = params
        }
    )
}
