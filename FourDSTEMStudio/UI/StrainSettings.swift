//
//  StrainSettings.swift
//  Strain in the inspector: the basis, the reference and the maps.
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

// MARK: - Strain

struct StrainSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var strain = appState.strain
        InspectorSection("Strain") {
            failureRemedy

            InspectorRow("Reference") {
                Picker("Reference", selection: $strain.referenceMode) {
                    ForEach(StrainReferenceMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                .accessibilityIdentifier("strain.reference")
            }
            // These two pickers ARE the scientific decision, so they say
            // what they decide rather than only what they are set to.
            InspectorNote(appState.strain.referenceMode == .selectedRegion
                 ? "Defines zero strain: the visible \(appState.realSpaceShape.rawValue.lowercased()) ROI around the selected scan point is treated as unstrained."
                 : "Defines zero strain: the median lattice of the whole scan, after outliers are left out, is treated as unstrained.")

            InspectorRow("Basis") {
                Picker("Basis", selection: $strain.basisMode) {
                    ForEach(StrainBasisMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                .accessibilityIdentifier("strain.basis")
                .help("The g₁ / g₂ pair every position is indexed against.")
            }

            if appState.strain.basisMode == .manual {
                // The unit stays *visible* rather than moving to hover:
                // these are bare numbers, and a basis vector read in the
                // wrong unit is a silently wrong strain map. Four rows, one
                // component each.
                ManualBasisRow(title: "g₁ x", value: $strain.g1X)
                ManualBasisRow(title: "g₁ y", value: $strain.g1Y)
                ManualBasisRow(title: "g₂ x", value: $strain.g2X)
                ManualBasisRow(title: "g₂ y", value: $strain.g2Y)
            }

            InspectorActionRow {
                InspectorAdaptiveButton(
                    "Compute Strain Map", systemImage: "arrow.up.left.and.arrow.down.right"
                ) {
                    PendingEdits.run { await appState.runStrainMapping() }
                }
                // C4(a): was `appState.isBusy || !appState.hasCurrentBraggVectors`
                // — `hasCurrentBraggVectors` is exactly the readiness this button
                // now asks for instead, so the two paths cannot drift again.
                .disabled(!ProductWorkflow.mayRun(
                    .strain, readiness: appState.productWorkflowReadiness, isBusy: appState.isBusy
                ))
            }

            if appState.productWorkflowReadiness.needsSeparateStaleDisksNote(settingsAreStale: appState.diskDetectionSettingsAreStale) {
                DetectionSettingsStaleWarning(reason: "before strain")
            }

            if appState.strain.map != nil {
                InspectorRow("Component") {
                    Picker("Component", selection: $strain.component) {
                        ForEach(StrainComponent.allCases) { component in
                            Text(ResultWords.name(component.rawValue)).tag(component)
                        }
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("strain.component")
                }
                // The frame the tensor components are expressed in — the map
                // is drawn over scan axes, so a detector-frame εxx read as
                // "along the map's horizontal" is silently wrong under a
                // large R–Q rotation. One wording authority:
                // StrainPresentationFrame.displayLabel.
                Text(appState.strainPresentationFrame.displayLabel)
                    .font(.caption)
                    .foregroundStyle(
                        appState.strainPresentationFrame == .detector
                            ? AnyShapeStyle(.orange)
                            : AnyShapeStyle(.secondary)
                    )
                    .accessibilityIdentifier("strain.frame")
                if let map = appState.strain.map {
                    InspectorValueRow(
                        map.diagnostics.automaticBasis
                            ? "Basis consensus" : "Basis support",
                        StrainBasisText.support(fraction: Double(map.diagnostics.basisSupportFraction),
                                                supporting: map.diagnostics.basisSupportCount,
                                                of: map.diagnostics.basisObservationCount)
                    )
                    .accessibilityIdentifier("strain.diagnostics.basisSupport")
                    InspectorValueRow(
                        "Basis fit",
                        "RMS \(Num.sig(Double(map.diagnostics.basisResidualPixels), 3)) px · "
                            + "κ \(Num.fixed(Double(map.diagnostics.basisConditionNumber), 2))"
                    )
                    .accessibilityIdentifier("strain.diagnostics.basisFit")
                    InspectorValueRow(
                        "Local fits",
                        "\(Num.fixed(Double(map.indexedFraction) * 100, 0))% indexed · "
                            + "median RMS \(Num.sig(Double(map.diagnostics.localResidualMedianPixels), 3)) px"
                    )
                    .accessibilityIdentifier("strain.diagnostics.localFits")
                    InspectorValueRow(
                        "Reference inliers",
                        StrainBasisText.inliers(map.referencePositionCount, of: map.diagnostics.referenceCandidateCount)
                    )
                    .accessibilityIdentifier("strain.diagnostics.referenceInliers")
                }
            }
        }
    }

    /// After a failed strain run, offer the *one* control that addresses the
    /// cause rather than restating both possibilities.
    @ViewBuilder
    private var failureRemedy: some View {
        switch appState.strain.failureCause {
        case .starvedInput(let medianPeaks, let emptyPercent):
            Group {
                InspectorWarning(
                    "Too few peaks: median \(Num.fixed(Double(medianPeaks), 1)) per pattern, \(emptyPercent)% empty"
                )
                InspectorNote("The lattice fit needs at least 5 indexed disks at a position, as py4DSTEM's fit_lattice_vectors. "
                     + "Lower the detection thresholds, not the reference.")
                InspectorActionRow {
                    InspectorAdaptiveButton("Go to Bragg Disks", systemImage: "circle.grid.cross") {
                        appState.changeMode(.disks)
                    }
                    .accessibilityIdentifier("strain.remedy.disks")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("strain.remedy")

        case .illConditionedBasis:
            Group {
                InspectorWarning("No single lattice fits the whole reference")
                if appState.strain.referenceMode == .wholeScan {
                    InspectorNote("The peak population is healthy. Averaging the whole scan "
                         + "mixes regions with different lattices — pick an "
                         + "unstrained region instead.")
                    InspectorActionRow {
                        InspectorAdaptiveButton("Use the current ROI as the reference", systemImage: "viewfinder") {
                            appState.strain.referenceMode = .selectedRegion
                        }
                        .accessibilityIdentifier("strain.remedy.useROI")
                    }
                } else {
                    InspectorNote("Move or resize the reference region onto an unstrained "
                         + "area, or set g₁ and g₂ manually.")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("strain.remedy")

        case nil:
            EmptyView()
        }
    }
}

/// One component of the manual g₁ / g₂ basis. The unit is on screen, not in
/// the tooltip; the tooltip says what frame the number is in.
private struct ManualBasisRow: View {
    let title: String
    @Binding var value: Float

    var body: some View {
        InspectorRow(title) {
            NumericField(
                title,
                value: $value,
                format: .number.precision(.fractionLength(3)),
                unit: "px"
            )
        }
        .help("Detector x/y offsets in calibrated pixels.")
    }
}

/// The strain panel's "Basis support" value. Its counts read "43388/43495 peaks": grouped as the Mac's Region writes them.
enum StrainBasisText {
    /// "Reference inliers": it read "1119/1309".
    static func inliers(_ inliers: Int, of candidates: Int, locale: Locale = .autoupdatingCurrent) -> String {
        "\(CalibrationUnitConversion.displayCount(inliers, locale: locale)) of \(CalibrationUnitConversion.displayCount(candidates, locale: locale))"
    }

    static func support(fraction: Double, supporting: Int, of observations: Int, locale: Locale = .autoupdatingCurrent) -> String {
        "\(Num.fixed(fraction * 100, 0))% \u{00B7} "
            + "\(CalibrationUnitConversion.displayCount(supporting, locale: locale)) of "
            + "\(CalibrationUnitConversion.displayCount(observations, locale: locale)) peaks"
    }
}
