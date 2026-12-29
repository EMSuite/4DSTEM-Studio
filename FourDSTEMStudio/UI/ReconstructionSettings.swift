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
