//
//  OrientationSettings.swift
//  Orientation (ACOM) in the inspector: the phase, the scan range, the engine and the maps.
//

import ShellControls
import ShellInspector
import ShellLayout
import SwiftUI
import UniformTypeIdentifiers
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DiffractoCore
import DiffractoScattering
import DSTEMCore
import DSTEMSession
#endif

// MARK: - ACOM

/// The ACOM "Source" row's label for a resolved phase model. Exhaustive over
/// `CrystalModelSource` on purpose: `.builtIn` and `.custom` used to fall
/// through to `EmptyView()` in the row's own `switch`, so a session restored
/// from a recipe that resolved to a built-in or custom-cubic model (still
/// live for replay — see `CrystalModelLibrary`'s doc comment — even though
/// neither is offered from the picker any more) showed no Source line at
/// all. `internal` (not `private`), so `ACOMPhaseModelSourceLabelTests` can
/// pin every case directly rather than through the view.
func acomPhaseModelSourceLabel(source: CrystalModelSource, id: String) -> String {
    switch source {
    case .imported: return "Imported CIF"
    case .materialsProject: return "Materials Project \(id)"
    case .builtIn: return "Built-in library"
    case .custom: return "Custom cell"
    }
}

/// ACOM's Area picker and, for a selected region, its centre and half-size. A child view on purpose:
/// the reads here (`scope`, `descriptor`, `selectedScan`, `regionRadius`) invalidate this body only. Read
/// inline in `ACOMSections.body` they re-ran the whole ACOM section on every scan-position change
/// (review O5a, 2026-10-12).
private struct ACOMScopeControls: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var session = appState.acomSession
        // A menu, not three segments: the segmented row does not fit the
        // column (measured 2026-09-03).
        InspectorRow("Area") {
            Picker("Area", selection: $session.scope) {
                ForEach(ACOMRunScope.allCases) { scope in
                    Text(scope.rawValue).tag(scope)
                }
            }
            .labelsHidden()
            .accessibilityIdentifier("acom.scope")
        }

        if appState.acomSession.scope == .selectedRegion, let descriptor = appState.descriptor {
            InspectorRow("Center X") {
                Stepper(
                    value: Binding(
                        get: { appState.selectedScan.x },
                        set: { appState.selectScan(x: $0, y: appState.selectedScan.y) }
                    ),
                    in: 0...max(0, descriptor.rx - 1)
                ) {
                    Text("\(appState.selectedScan.x)")
                }
                .accessibilityLabel("Center X")
                .accessibilityValue("\(appState.selectedScan.x)")
            }
            InspectorRow("Center Y") {
                Stepper(
                    value: Binding(
                        get: { appState.selectedScan.y },
                        set: { appState.selectScan(x: appState.selectedScan.x, y: $0) }
                    ),
                    in: 0...max(0, descriptor.ry - 1)
                ) {
                    Text("\(appState.selectedScan.y)")
                }
                .accessibilityLabel("Center Y")
                .accessibilityValue("\(appState.selectedScan.y)")
            }
            InspectorRow("Half-size") {
                Stepper(
                    value: $session.regionRadius,
                    in: 4...max(4, min(descriptor.rx, descriptor.ry) / 2)
                ) {
                    Text("\(appState.acomSession.regionRadius) px")
                }
                .accessibilityLabel("Half-size")
                .accessibilityValue(RoomAccessibilityText.pixels(Double(appState.acomSession.regionRadius)))
            }
            InspectorNote("The square on the map is matched at full spatial resolution.")
        } else if appState.acomSession.scope == .preview {
            InspectorNote("Samples at most 32 × 32 positions, then expands coarse blocks for a rapid whole-field check.")
        }
    }
}

/// ACOM's complete user-facing contract. Keeping material, scale semantics,
/// work scope, and result diagnostics together prevents a physically labelled
/// output from being assembled out of unrelated controls elsewhere.
/// ACOM's Work and Expected rows and the full-scan suggestion. Their reads reach `selectedScan` through
/// `acomWorkPositionCount` (a preview is centred on the scan position), so they sit in a child view: a
/// scan-position scrub re-runs only this body. Read inline in `ACOMSections.body` they kept the whole
/// section depending on the scan position (review O5a, 2026-10-12; the earlier split f431f0b1 claimed
/// this and was incomplete).
private struct ACOMWorkControls: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        InspectorValueRow("Work", appState.acomWorkSummary)
            .accessibilityIdentifier("acom.work")
        InspectorValueRow("Expected", appState.acomEstimatedDurationText)
            .accessibilityIdentifier("acom.expected")
        if let suggestion = appState.acomFullScanSuggestion {
            // The sentence wraps as a caption; the button stays short.
            InspectorNote(suggestion)
            InspectorActionRow {
                InspectorAdaptiveButton("Use Full Scan", systemImage: "square.grid.3x3") {
                    appState.acomSession.scope = .fullScan
                }
                .disabled(appState.isBusy)
                .accessibilityIdentifier("acom.suggestFullScan")
            }
        }
    }
}

struct ACOMSections: View {
    @Environment(AppState.self) private var appState
    @State private var showCIFImporter = false
    @State private var showAddPhaseSheet = false
    @SceneStorage("map.settings.acomEngine.isExpanded") private var showsEngine = false

    /// Nothing on a stock macOS declares `.cif`, so this resolves to the
    /// dynamic type `dyn.ah62d4rv4ge80g4pg` — which is also what a `.cif` file
    /// on disk resolves to, so the picker matches it. The fallback must be
    /// `.data`, not `.plainText`: a `.cif` file does *not* conform to
    /// `public.plain-text`, so a `.plainText` fallback would grey out every
    /// CIF in the picker.
    private var cifTypes: [UTType] {
        [UTType(filenameExtension: "cif") ?? .data]
    }

    var body: some View {
        @Bindable var session = appState.acomSession
        InspectorSection("ACOM (orientation)") {
            // The phases come from the shared phase library (#513): Add Phase…
            // opens its sheet (the Materials Project, or My Phases), Import
            // CIF… a file, which is kept in My Phases too. The built-in
            // crystals are no choice here (`CrystalModelLibrary.models`).
            // Switching between the window's models is the `Menu` case of
            // `phaseModelValue`.
            InspectorRow("Phase model") {
                phaseModelValue
            }

            InspectorActionRow {
                InspectorAdaptiveButton("Add Phase…", systemImage: "plus") {
                    showAddPhaseSheet = true
                }
                .accessibilityIdentifier("acom.addPhase")
                .libraryAddPhaseSheet(isPresented: $showAddPhaseSheet, as: .acom) { showCIFImporter = true }

                InspectorAdaptiveButton("Import CIF…", systemImage: "square.and.arrow.down") {
                    showCIFImporter = true
                }
                .accessibilityIdentifier("acom.importCIF")
            }
            .fileImporter(
                isPresented: $showCIFImporter,
                allowedContentTypes: cifTypes,
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first { appState.importCIFIntoLibrary(from: url, as: .acom) }
                case .failure(let error):
                    appState.present(error)
                }
            }

            if appState.acomSession.modelSelection == .none {
                // The Requirements list already says "choose a phase model".
            } else if let reason = appState.acomSession.modelSelectionIssue {
                InspectorWarning(reason, systemImage: "nosign")
            } else if let model = appState.resolvedACOMModel {
                InspectorValueRow("Symmetry", model.symmetry.displayName)
                InspectorValueRow("Source", acomPhaseModelSourceLabel(source: model.source, id: model.id))
                InspectorNote("The phase model is selected explicitly; \(AppName.display) never infers it from the dataset name.")
            }

            if appState.acomSession.modelSelection == .customCubic {
                customCrystalEditor
            }

            InspectorRow("Quality") {
                Picker("Quality", selection: $session.quality) {
                    ForEach(ACOMQualityPreset.allCases) { quality in
                        Text(quality.rawValue).tag(quality)
                    }
                }
                .labelsHidden()
            }
            InspectorNote(appState.acomSession.quality.detail)
            // The app's only measured figure for how well it orients, so a
            // user reads it before trusting a zone axis to the degree.
            // Planted aluminium patterns, measured 2026-09-15 with the since
            // retired `tools/acom-groundtruth` (restore: the archived notes
            // tools-retired-2026-09-23.md); no other phase has been measured.
            // Static on purpose: a number with its date and scope, not a promise.
            InspectorNote(ACOMAccuracy.note)   // the badge on an angle map reads the same source
                .help("Measured on 136 planted aluminium patterns across nine zone axes and two azimuthal bins of in-plane rotation (2026-09-15). The angles are the total error against the planted axis: the template bank's own spacing accounts for at most 0.8° of the 13.6°; the rest comes from the score preferring a wrong template when the true one's ring groups straddle an azimuthal bin.")

            ACOMScopeControls()
            ACOMWorkControls()
        }

        InspectorSection("Engine & Q scale", expanded: $showsEngine) {
            engineControls
            qScaleControls
        }

        InspectorSection("Result") {
            prerequisiteStatus
            resultControls
        }
    }

    /// The "Phase model" row's value: the current selection's name (via
    /// `selectedModelForDisplay`, so a `.library`/`.customCubic` selection —
    /// never offered below, but still resolvable for replay/tests — still
    /// reads correctly), wrapped in a `Menu` once there is more than one
    /// already-imported model to switch between. "None chosen" is plain
    /// text, not a control: nothing is chosen from this row any more, only
    /// from the "Materials Project…" / "Import CIF…" buttons below.
    @ViewBuilder
    private var phaseModelValue: some View {
        let imported = appState.acomSession.importedCrystalModels
        if let model = selectedModelForDisplay {
            if imported.count >= 2 {
                Menu {
                    ForEach(imported) { candidate in
                        Button(importedCrystalModelLabel(candidate)) {
                            appState.acomSession.modelSelection = .imported(candidate.id)
                        }
                    }
                } label: {
                    Text(acomPhaseModelValueText(model))
                }
                .accessibilityLabel("Phase model")
                .accessibilityValue(acomPhaseModelValueText(model))
                .accessibilityIdentifier("acom.phaseModelName")
            } else {
                Text(acomPhaseModelValueText(model))
                    .accessibilityIdentifier("acom.phaseModelName")
            }
        } else {
            Text("None chosen")
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("acom.phaseModelName")
        }
    }

    /// Resolves `modelSelection` to a `CrystalModel` for display only —
    /// unlike `AppState.resolvedACOMModel`, this does NOT gate on `isUsable`
    /// / `supportsOrientationMapping`, because an unusable or non-mappable
    /// selection still has a name to show; `modelSelectionIssue` (below,
    /// unchanged) is what tells the user it can't be used.
    private var selectedModelForDisplay: CrystalModel? {
        switch appState.acomSession.modelSelection {
        case .none:
            return nil
        case .library(let id):
            return CrystalModelLibrary.model(id: id)
        case .customCubic:
            return CrystalModelLibrary.customCubic(
                structure: appState.acomSession.customStructure,
                latticeA: appState.acomSession.customLatticeA,
                atomicNumber: appState.acomSession.customZ
            )
        case .imported(let id):
            return appState.acomSession.importedCrystalModels.first { $0.id == id }
        }
    }

    @ViewBuilder
    private var customCrystalEditor: some View {
        @Bindable var session = appState.acomSession
        InspectorRow("Element") {
            Picker("Element", selection: $session.customZ) {
                ForEach(Array(1...ElectronScatteringFactors.maximumAtomicNumber), id: \.self) { z in
                    Text("\(Element.symbol(forAtomicNumber: z) ?? "?")  (Z=\(z))").tag(z)
                }
            }
            .labelsHidden()
        }
        InspectorRow("Structure") {
            Picker("Structure", selection: $session.customStructure) {
                ForEach(CrystalPresets.CubicFamily.allCases, id: \.self) { structure in
                    Text(structure.rawValue).tag(structure)
                }
            }
            .labelsHidden()
        }
        InspectorRow("a") {
            NumericField(
                "Lattice parameter a",
                value: $session.customLatticeA,
                format: .number.precision(.fractionLength(0...4)),
                unit: "Å"
            )
        }
        InspectorNote("Custom models are single-element cubic cells; other phases need a validated model.")
    }

    @ViewBuilder
    private var engineControls: some View {
        @Bindable var session = appState.acomSession
        InspectorRow("Engine") {
            Picker("Engine", selection: $session.backend) {
                ForEach(ACOMMatchingBackend.allCases) { backend in
                    Text(backend.rawValue).tag(backend)
                }
            }
            .labelsHidden()
        }
        InspectorValueRow("Will use", appState.acomSession.effectiveBackend.rawValue)
        Toggle("Refine in-plane angle", isOn: $session.refinesInPlaneAngle)
            .help("Places the in-plane angle at the vertex of a parabola through the correlation peak instead of the 128-bin step (DiffractoKit 0.9; off by default). Measured on planted off-grid patterns: fewer wrong orientations.")
            .accessibilityIdentifier("acom.refineInPlane")
        if appState.acomSession.refinesInPlaneAngle, appState.acomSession.effectiveBackend == .metal {
            InspectorNote("Refinement runs on the CPU scan only: the Metal engine keeps the bin.")
        }
        if appState.acomSession.backend == .automatic {
            InspectorNote("Automatic currently uses the real-data-verified Accelerate CPU backend.")
        }
    }

    @ViewBuilder
    private var qScaleControls: some View {
        @Bindable var session = appState.acomSession
        let semantics = appState.acomScaleSemantics
        InspectorRow("Interpretation") {
            // Colour on the symbol only (HIG, Color): the word says the same in text.
            Label {
                Text(appState.acomInterpretationLabel)
            } icon: {
                Image(systemName: semantics.provenance.isPhysical
                      ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(semantics.provenance.isPhysical ? Color.green : Color.orange)
            }
        }
        InspectorValueRow(
            "Q scale",
            ACOMQScaleReadout.text(semantics.invAngstromPerPixel)
        )
        InspectorValueRow("Provenance", semantics.provenance.displayName)

        // **Prepare owns Q calibration.** What lives here is the read-out —
        // interpretation, Q scale, provenance — because ACOM's results are
        // labelled by it, plus a route to the owner. The link is
        // unconditional: when the scale is *not* physical is exactly when a
        // user most needs to be told where to fix it.
        InspectorActionRow {
            InspectorAdaptiveButton("Review Q Calibration in Prepare", systemImage: "checkmark.seal") {
                appState.selectWorkspace(.prepare)
            }
            .accessibilityIdentifier("acom.reviewQCalibration")
        }

        if !semantics.provenance.isPhysical {
            // An AdjustmentSlider row, not InspectorValueRow: this is a
            // scientifically live control, not a read-out.
            AdjustmentSlider(
                "Exploratory scale",
                value: $session.exploratoryScale,
                in: 0.001...0.05,
                format: .number.precision(.fractionLength(4)),
                unit: "Å⁻¹/px"
            )
            InspectorWarning("This can help inspect correlation, but it is not physical calibration and every result remains Exploratory.")
        }

        if appState.acomSession.hasOrientationPlan, let plan = appState.acomSession.orientationPlan {
            InspectorValueRow("Cached plan", "\(plan.count) templates")
        }
    }

    @ViewBuilder
    private var prerequisiteStatus: some View {
        if appState.diskDetectionSettingsAreStale {
            DetectionSettingsStaleWarning(reason: "before ACOM")
        }
    }

    @ViewBuilder
    private var resultControls: some View {
        if appState.acomSession.hasOrientationMap {
            if let semantics = appState.acomSession.lastRunSemantics {
                Label {
                    Text(semantics.scale.provenance.isPhysical
                         ? "Physical Q scale" : "Exploratory Q scale")
                } icon: {
                    Image(systemName: semantics.scale.provenance.isPhysical
                          ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(semantics.scale.provenance.isPhysical ? Color.green : Color.orange)
                }
            }
            // Routed through `selectACOMDisplay` rather than bound directly, so
            // an explicit choice here is recorded and a later completed map
            // never silently promotes IPF·Z over it.
            InspectorRow("Display") {
                Picker("ACOM display mode", selection: Binding(
                    get: { appState.acomSession.display },
                    set: { appState.selectACOMDisplay($0) }
                )) {
                    ForEach(ACOMDisplayMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                // "Display" alone collides with a section header of the same name, so the hidden title says
                // "ACOM display mode"; it is the spoken name (an .accessibilityLabel would be appended: "Display, …").
                .accessibilityIdentifier("acom.display")
            }
            // Owner card S2 (a), 2026-10-02: label now, settle the convention after v4.1.
            if appState.acomSession.display == .inPlane {
                InspectorNote(ACOMDisplayMode.inPlaneConventionNote)
            }
            // The IPF colour key is drawn over the image, keyed on the
            // *displayed* result actually being an IPF-Z map — a legend
            // belongs with the pixels it decodes, never here.
            if let text = appState.selectedEulerText {
                InspectorValueRow(
                    "\(appState.acomSession.orientationMap?.symmetry.displayName ?? "Symmetry") FZ Euler",
                    text
                )
                if let mirrored = appState.selectedMirroredText {
                    InspectorValueRow("Mirrored", mirrored)
                        .help("Yes: the pattern matched the mirror image of the template (the matcher's conjugated pass).")
                }
            }
        }
    }
}

/// The ACOM Q-scale read-out in the locale's own decimal mark. `String(format:)`
/// printed a period beside the comma fields of a German region (polish drive
/// 2026-10-04). Six significant digits, as the old `%.6g` gave, trailing zeros dropped.
nonisolated enum ACOMQScaleReadout {
    static func text(_ invAngstromPerPixel: Double, locale: Locale = .current) -> String {
        invAngstromPerPixel.formatted(.number.precision(.significantDigits(1...6)).locale(locale)) + " Å⁻¹/px"
    }
}
