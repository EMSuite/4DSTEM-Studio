//
//  PhaseMappingSettings.swift
//  Role: Crystal Maps' third task (ADR 046) — vector-matched phase mapping.
//        The phase list, the two settings groups, the run, and the evidence
//        for the selected position.
//
//  Two things here are deliberate and are the difference between a phase map
//  a user can defend and a picture:
//
//  • THE PHASE LIST IS THE LEGEND. One row per phase, carrying the swatch the
//    map is drawn with and the fraction of the scan it claimed. There is no
//    second legend to fall out of step with the first, and the row a user
//    edits is the row they read the answer off.
//  • EVERY POSITION CAN BE TAKEN APART. `Evidence` names the phase, how many
//    of the surviving vectors it explained, the mean distance in Å⁻¹, how many
//    the matrix took, and what came second. That line is the whole argument
//    for the colour at the selected position, in physical units.
//

import ShellControls
import ShellInspector
import ShellLayout
import SwiftUI
import UniformTypeIdentifiers
#if canImport(DSTEMCore)
import DSTEMCore
import DSTEMSession
#endif
import simd
import DiffractoOrientation

struct PhaseMappingSections: View {
    @Environment(AppState.self) private var appState
    @State private var showCIFImporter = false
    @State private var showAddPhaseSheet = false
    @SceneStorage private var showsAdvanced: Bool
    /// The Phases section's own Advanced disclosure (typed zone axes, mac4DSTEM#184).
    @SceneStorage("aiAnalysis.phaseMapping.phasesAdvanced.isExpanded") private var showsPhasesAdvanced = false
    @SceneStorage("aiAnalysis.phaseMapping.variantRanking.isExpanded") private var showsVariantRanking = false

    /// `advancedExpanded` is only the first-launch value of the remembered
    /// disclosure; a test hosts the view with it open to measure its rows.
    init(advancedExpanded: Bool = false) {
        _showsAdvanced = SceneStorage(wrappedValue: advancedExpanded,
                                      "aiAnalysis.phaseMapping.advanced.isExpanded")
    }

    /// Same reasoning as ACOM's importer: nothing on a stock macOS declares
    /// `.cif`, so this resolves to the same dynamic type a `.cif` on disk gets.
    private var cifTypes: [UTType] { [UTType(filenameExtension: "cif") ?? .data] }

    var body: some View {
        @Bindable var product = appState.phaseMapping
        // Typed zone axes are the optional way since 5.3 (mac4DSTEM#184): their controls show only when switched on.
        let typed = product.orientationSource == .typedZones
        // Grains and phases (#252): no matrix, so no matrix controls and no vector-matching tolerances.
        let grains = product.orientationSource == .grains

        // This room speaks the inspector's shared vocabulary
        // (`InspectorRows.swift`): collapsible `InspectorSection`s with a
        // hairline divider and a consistent label column, not a nested
        // `Form` with its own headers and dividers. The outer inspector
        // (`WorkspaceInspector.swift`) supplies the scroll container.
        InspectorSection("Phases") {
            // An empty list is named once, by the Requirements section (the
            // phases are a prerequisite since 2026-09-30), not again here.
            // A reopened session's run, when this window holds no map of it (#128).
            if let saved = appState.savedPhaseMappingRunNote {
                InspectorNote(saved).accessibilityIdentifier("phaseMapping.savedRun")
            }
            // One method offered (Grains and phases is held back, mac4DSTEM#468): no picker with a single choice.
            if PhaseMappingMethod.offered.count > 1 {
                InspectorRow("Method") {
                    Picker("Method", selection: $product.method) {
                        ForEach(PhaseMappingMethod.offered, id: \.self) { method in
                            Text(method.title).tag(method)
                        }
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("phaseMapping.method")
                }
                .help("Matrix with precipitates: one phase is the matrix, its spots are removed and the other phases are looked "
                      + "for in what is left (Thronsen et al. 2024). Grains and phases: every position is matched against each "
                      + "phase's templates and the best phase wins, with a reliability (ASTAR, Rauch & Dupuy 2005).")
            }
            ForEach(Array(product.phases.enumerated()), id: \.element.id) { index, slot in
                PhaseRow(index: index, slot: slot)
            }
            if product.phases.count > 1, !grains {
                InspectorRow("Matrix") {
                    Picker("Matrix", selection: matrixSelection) {
                        // Two slots of one structure (the preset's two β″)
                        // read identically by name; the zone axis tells them apart.
                        let labels = PhaseMappingSlot.pickerLabels(product.phases)
                        ForEach(Array(product.phases.enumerated()), id: \.element.id) { index, slot in
                            Text(labels[index]).tag(slot.id)
                        }
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("phaseMapping.matrix")
                }
                .help("The matrix is stated, not found: its reflections are removed "
                      + "from every pattern and it is the answer where too little is left.")

                if typed {
                // Which AXIS it is viewed down is not stated — it is measured.
                // A matrix viewed down an axis it is not on presents no
                // reflections to remove, so nothing is removed and every
                // position comes back "not indexed", which looks exactly like
                // a method that does not work.
                InspectorActionRow {
                    // No disks, stale disks (mac4DSTEM#69) or no physical Q
                    // scale (every axis would read "at chance", drive
                    // 2026-09-24): disabled, and the help says which.
                    let refusal = appState.matrixZoneAxisRefusal
                    InspectorAdaptiveButton("Find Matrix Zone Axis", systemImage: "scope",
                                             help: refusal ?? ("Ranks the low-index zone axes by how much of the detected "
                                                 + "pattern each explains. Symmetry-equivalent axes are one row.")) {
                        PendingEdits.run { _ = await appState.findMatrixZoneAxis() }
                    }
                    .disabled(appState.isBusy || refusal != nil)
                    .accessibilityIdentifier("phaseMapping.findZoneAxis")
                }

                // A percentage alone cannot be read: at a tight tolerance an
                // axis explains a few percent of ANY vectors, indistinguishable
                // on screen from a real fit (⟨112⟩ at 8 %, measured 2026-09-14).
                // Each row says whether it beats chance by the matcher's own
                // multiple; the first also whether it is clear of the best axis
                // of another symmetry family (the kit's `reliability`, #341) —
                // the second is what marks the ⟨112⟩, which shares reflections
                // with the true axis.
                // A ranking from another Q scale, origin or ellipse is not
                // offered: only a new fit answers for the live calibration.
                let staleRanking = appState.zoneAxisStaleness
                if let staleRanking {
                    InspectorWarning(staleRanking, systemImage: "clock.arrow.circlepath")
                        .accessibilityIdentifier("phaseMapping.zoneAxisStale")
                }
                ForEach(staleRanking == nil ? Array(product.zoneAxisFits.enumerated()) : [],
                        id: \.offset) { rank, fit in
                    let aboveChance = fit.isAboveChance(
                        multiple: appState.phaseMapping.matching.chanceMatchMultiple)
                    InspectorRow("⟨\(fit.zoneAxis.x) \(fit.zoneAxis.y) \(fit.zoneAxis.z)⟩", emphasized: rank == 0) {
                        HStack(spacing: 6) {
                            Text("\(Num.fixed(100 * Double(fit.explainedFraction), 0)) % · \(Num.fixed(Double(fit.meanDistance), 4)) Å⁻¹")
                                .monospacedDigit()
                                .foregroundStyle(rank == 0 ? .primary : .secondary)
                            // The caveat's colour sits on its symbol; the words stay primary text (HIG, Color).
                            if !aboveChance {
                                caveatWord("at chance")
                            } else if rank == 0, !fit.isAboveSweep {
                                caveatWord("too close to another axis")
                            }
                        }
                        .labelsHidden()
                    }
                }
                if staleRanking == nil, let top = product.zoneAxisFits.first,
                   !top.isAboveChance(
                       multiple: appState.phaseMapping.matching.chanceMatchMultiple) {
                    InspectorWarning("No axis beats chance here. A reference set "
                                + "this dense could match up to about \(Num.fixed(100 * Double(top.chanceFraction), 1)) % of vectors "
                                + "pointing nowhere in particular, and the best axis "
                                + "explains \(Num.fixed(100 * Double(top.explainedFraction), 1)) %. Treat the ranking as undecided.")
                } else if staleRanking == nil, let top = product.zoneAxisFits.first, !top.isAboveSweep {
                    InspectorWarning("No axis stands out here. The best explains "
                                + "\(Num.fixed(100 * Double(top.explainedFraction), 0)) %"
                                + (top.rivalFraction.map { " and the best other axis \(Num.fixed(100 * $0, 0)) %" } ?? "")
                                + "; two axes of one crystal share reflections, so a small lead "
                                + "does not decide. Treat the ranking as undecided.")
                }
                }
            }
            InspectorActionRow {
                addPhaseMenu
            }
            if !grains {
            InspectorDisclosure("Advanced", isExpanded: $showsPhasesAdvanced) {
                InspectorRow("Typed zone axes") {
                    Toggle("Typed zone axes", isOn: Binding(
                        get: { product.orientationSource == .typedZones },
                        set: { product.orientationSource = $0 ? .typedZones : .structures }))
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .accessibilityIdentifier("phaseMapping.typedZones")
                }
                .help("Off: the orientations of every phase are found from its structure. On: each phase is "
                      + "matched at the zone axis typed for it against a reference library "
                      + "(Thronsen et al. 2024), as before version 5.3.")
            }
            }
        }

        if typed {
        InspectorSection("Reference library") {
            InspectorRow("Orientations") {
                Text("\(product.projectedEntryCount)")
                    .monospacedDigit()
                    .foregroundStyle(product.projectedEntryCount > product.reference.maximumEntries
                                     ? .orange : .primary)
                    .labelsHidden()
            }
            parameterField("Max |q|", value: $product.reference.kMaxInvAngstrom,
                           units: "Å⁻¹", format: "%.2f")
            parameterField("In-plane step", value: $product.reference.inPlaneStepDeg,
                           units: "°", format: "%.1f")
            InspectorDisclosure("Advanced", isExpanded: $showsAdvanced) {
                intField("Vectors per orientation",
                         value: $product.reference.maximumVectorsPerEntry,
                         help: "A library holding every allowed reflection matches "
                             + "anything. The cap is what keeps a match informative.")
                parameterField("Min. intensity",
                               value: $product.reference.minimumIntensityFraction,
                               units: "of max", format: "%.3f",
                               help: "Reflections weaker than this fraction of an orientation's "
                                   + "strongest are dropped. Only bites when it removes more than "
                                   + "the cap (vectors per orientation) already does.")
                parameterField("Excitation slab",
                               value: $product.reference.excitationSlabInvAngstrom,
                               units: "Å⁻¹", format: "%.3f")
            }
        }
        }

        InspectorSection("Matching") {
            // Switching the rule resets the library's "Min. intensity" to
            // the rule's own default (`PhaseMappingRuleDefaults`) — the user
            // can still edit it afterwards. A pure function, not a listener
            // on the settings struct, so the reset happens exactly once, at
            // the moment of the switch, and not on every unrelated edit.
            if !typed {
                parameterField("Max |q|", value: $product.reference.kMaxInvAngstrom,
                               units: "Å⁻¹", format: "%.2f",
                               help: "The structures are searched out to this, or to the detector's edge when that is nearer.")
            }
            if typed {
            InspectorRow("Classifier") {
                Picker("Classifier", selection: $product.matching.classificationRule) {
                    ForEach(PhaseVectorSettings.ClassificationRule.allCases, id: \.self) { rule in
                        Text(classifierLabel(rule)).tag(rule)
                    }
                }
                .labelsHidden()
                .onChange(of: product.matching.classificationRule) { _, newRule in
                    product.reference.minimumIntensityFraction =
                        PhaseMappingRuleDefaults.minimumIntensityFraction(for: newRule)
                }
                .accessibilityIdentifier("phaseMapping.classifierPicker")
            }
            }

            if !grains {
            parameterField("Pair radius", value: $product.matching.pairRadiusInvAngstrom,
                           units: "Å⁻¹", format: "%.3f")
            parameterField("Matrix removal", value: $product.matching.matrixToleranceInvAngstrom,
                           units: "Å⁻¹", format: "%.3f")
            }
            if !typed, !grains {
                InspectorRow("Fit distortion") {
                    Toggle("Fit distortion", isOn: $product.fitsMatrixDistortion)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .accessibilityIdentifier("phaseMapping.fitMatrixDistortion")
                }
                .help("Fits the detector's stretch and scale error on the matrix disks and corrects the disk positions with it "
                      + "before the matrix disks are removed, so outer matrix disks are not left behind. "
                      + "The Output says what was fitted.")
            }

            // `.knownVariants` (Thronsen et al.'s own rule) has no floors and
            // no "not indexed above" cliff — every survivor is scored and the
            // residual cutoff alone decides — so that row is replaced, not
            // merely supplemented, and the resolution-in-pixels block below
            // (which exists only to explain THOSE floors) does not apply
            // either.
            if grains {
                // The templates are scored by correlation, not by distance: no cutoff here; the reliability is the Result's.
            } else if !typed {
                parameterField("Residual cutoff",
                               value: $product.matching.residualCutoffInvAngstrom,
                               units: "Å⁻¹", format: "%.3f",
                               help: "A position whose best orientation leaves a mean distance above this "
                                   + "between its vectors and the predicted spots is not indexed.")
            } else if product.matching.classificationRule == .knownVariants {
                parameterField("Residual cutoff",
                               value: $product.matching.residualCutoffInvAngstrom,
                               units: "Å⁻¹", format: "%.3f",
                               help: "Known variants: every surviving vector is "
                                   + "scored; no floors (Thronsen et al. 2024).")
                intField("Direct matrix, max",
                         value: $product.matching.directMatrixMaximumVectors,
                         help: "Direct matrix up to this many vectors: a position whose "
                             + "surviving vectors number at or below it is the matrix, by "
                             + "exclusion (Thronsen et al.'s direct_Al = 1).")
                intField("Specific reflections, min",
                         value: $product.matching.knownVariantsMinimumSpecificReflections,
                         help: "A winner that matches fewer reflections the matrix does not also "
                             + "have falls back to the matrix. 1 is shipped (measured on Thronsen "
                             + "et al.'s dataset A: fewer Al → precipitate false calls at the 0.1–0.2 % "
                             + "detection floors, a 5-position cost at 0.5 %); 0 turns it off.")
            } else {
                parameterField("Not indexed above",
                               value: $product.matching.notIndexedAboveInvAngstrom,
                               units: "Å⁻¹", format: "%.3f")
            }

            // The data's reach: a masked or cropped pattern ends before the
            // detector does, and its edge is a ring of maxima no phase
            // explains (Thronsen step 3). 0 = the detector.
            parameterField("Ignore peaks beyond",
                           value: $product.matching.maximumVectorInvAngstrom,
                           units: "Å⁻¹", format: "%.2f",
                           help: "0 = the detector's edge. A masked or cropped pattern ends "
                               + "before the detector does, and its edge is a ring of maxima "
                               + "no phase explains (Thronsen step 3).")

            // These are set in Å⁻¹ but met on a pixel grid, and the two can
            // silently disagree: at 0.44 of one detector pixel (measured),
            // matrix removal removes nothing and the map comes back empty.
            // Pair radius and matrix removal are used by BOTH classifiers
            // (Known variants too: the Al–Mg–Si preset mapped Paul's bin-4
            // cube 100 % not indexed with no warning, issue #100); only the
            // "not indexed above" cliff is Search's own.
            if !grains, let resolution = appState.phaseVectorResolution {
                InspectorRow("On this detector") {
                    Text(Self.detectorResolutionText(resolution, rule: typed ? product.matching.classificationRule : .knownVariants))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)   // the advice below carries the warning, on its symbol
                        .labelsHidden()
                }
                if let advice = resolution.advice {
                    InspectorWarning(advice, systemImage: "exclamationmark.triangle")
                    InspectorActionRow {
                        InspectorAdaptiveButton("Scale to This Detector", systemImage: "arrow.left.and.right") {
                            appState.scalePhaseMatchingToDetector()
                        }
                        .disabled(appState.isBusy)
                        .accessibilityIdentifier("phaseMapping.scaleToDetector")
                    }
                }
            }
        }

        // Untitled at HEAD, and left that way: a title here would invent a
        // name this run button never had, and "Run" now also collides with
        // the bottom pane's own Run tab (F6, `InspectorGroup` — no header,
        // not collapsible).
        InspectorGroup {
            // What blocks the run is named once, by the Requirements section
            // at the top of the inspector (Bragg vectors, Q scale, the phase
            // list — `ProductWorkflow.prerequisiteItems`), which also carries
            // the buttons that resolve it; repeating it here said it twice
            // (polish drive 2026-10-01). The button below is disabled by the
            // same conditions.
            InspectorActionRow {
                InspectorAdaptiveButton("Map Phases", systemImage: "square.grid.3x3.topleft.filled") {
                    PendingEdits.run { _ = await appState.runPhaseMapping() }
                }
                // C4(a): the toolbar's own readiness (Bragg vectors current,
                // a physical Q scale), plus the phase list's own refusal.
                .disabled(product.runRefusal != nil || !ProductWorkflow.mayRun(
                    .phaseMapping, readiness: appState.productWorkflowReadiness,
                    isBusy: appState.isBusy))
                .accessibilityIdentifier("phaseMapping.run")
            }
        }

        if let map = product.map, let run = product.lastRun {
            resultSection(map: map, run: run, product: product)
            PrecipitateObjectsSection()
        }
    }

    // MARK: Result

    @ViewBuilder
    private func resultSection(map: PhaseMap, run: PhaseMappingProduct.RunRecord,
                               product: PhaseMappingProduct) -> some View {
        InspectorSection("Result") {
            if product.isStale {
                InspectorWarning("From an earlier run — the phases or the settings have "
                      + "changed since. Map Phases again to update it.", systemImage: "clock.arrow.circlepath")
            }

            ForEach(Array(PhaseMapPresentation.legend(map, detail: product.runDetail).enumerated()), id: \.offset) { _, row in
                // The label is a phase's own name, so it truncates rather than
                // pushing the inspector's minimum width up (`InspectorDataRow`).
                InspectorDataRow(row.label) {
                    HStack(spacing: 6) {
                        swatch(row)
                        Text(String(format: "%.1f %%", locale: .autoupdatingCurrent, 100 * row.fraction))
                            .monospacedDigit()
                            .fixedSize()
                    }
                }
            }

            // How much of the matrix fraction above rests on a full
            // explanation. A matrix verdict is reached both when almost
            // nothing survived removal and when the matrix out-fitted every
            // candidate, and the fraction above says neither. Reported, NOT
            // thresholded: a 0.90 bar measured on one dataset marked 46 % of
            // another whose every acceptance clause passes (measured
            // 2026-09-16, see `open-items.md`), so the number is given and
            // the reader judges.
            if let explained = PhaseMapPresentation.medianMatrixExplainedFraction(map) {
                InspectorRow("Matrix evidence") {
                    Text(String(format: "%.0f %% of vectors, median", locale: .autoupdatingCurrent, 100 * explained))
                        .monospacedDigit()
                        .labelsHidden()
                        .accessibilityHint("How much of each matrix position's signal the matrix explains; there is no threshold")
                }
                .help("How much of each matrix position's detected signal the matrix "
                      + "itself accounts for. Near 100 % the matrix explains the pattern; "
                      + "well below it, the position is matrix because nothing else fitted, "
                      + "not because the matrix did. There is no threshold here — the "
                      + "number falls as detection admits more noise, so read it against "
                      + "this dataset's own settings.")
            }

            if let region = run.region {
                InspectorNote("Covers part of the scan only: \(region.text). Map Phases maps the whole scan.")
            }

            if let diagnosis = appState.phaseMappingDiagnosis {
                // A map that found nothing is a result about the SETTINGS, and
                // on screen it looks exactly like a result about the specimen.
                InspectorWarning(diagnosis, systemImage: "questionmark.circle")
            }

            if let evidence = appState.phaseMappingEvidenceLine {
                InspectorRow("Evidence") {
                    Text(evidence)
                        .font(.caption)
                        .multilineTextAlignment(.trailing)
                        .labelsHidden()
                        .accessibilityHint(RoomAccessibilityText.briefHint(from: PhaseMapPresentation.evidenceHelp))
                }
                .help(PhaseMapPresentation.evidenceHelp)
            }
            if run.orientationSource == .structures {
                InspectorDisclosure("Match at This Position", isExpanded: $showsVariantRanking) { PhaseVariantRankingView() }
            }

            InspectorActionRow {
                // Reads "Show Phase Map" while the distance is on screen — the
                // way back, without a second row.
                // A grains run scores by correlation, not distance: its companion is the reliability (#252).
                if run.orientationSource == .grains {
                    let control = PhaseResultPicture.control(
                        owning: .reliability, displayedKind: appState.displayedProduct?.kind)
                    InspectorAdaptiveButton(control.title, systemImage: control.systemImage,
                                            help: "How far each position's phase is ahead of the best other phase, "
                                                + "0 to 100 (ASTAR's phase reliability)") {
                        appState.showPhaseResult(control.target)
                    }
                    .disabled(appState.isBusy || appState.phaseOrientationField == nil)
                    .accessibilityIdentifier("phaseMapping.showReliability")
                } else {
                    let control = PhaseResultPicture.control(
                        owning: .distance, displayedKind: appState.displayedProduct?.kind)
                    InspectorAdaptiveButton(control.title, systemImage: control.systemImage) {
                        appState.showPhaseResult(control.target)
                    }
                    .disabled(appState.isBusy)
                    .accessibilityIdentifier("phaseMapping.showDistance")
                }
                if run.orientationSource != .typedZones {
                    // The orientation each position's phase was found at (#293): the second button of the pair,
                    // reading "Show Phase Map" while its picture is on screen.
                    let orientation = PhaseResultPicture.control(
                        owning: .orientation, displayedKind: appState.displayedProduct?.kind)
                    let blocker = appState.phaseOrientationBlocker
                    InspectorAdaptiveButton(orientation.title, systemImage: orientation.systemImage,
                                            help: blocker ?? "Each position of the phase chosen below coloured by its orientation "
                                                + "(the beam direction in the crystal, IPF-Z); the other phases grey") {
                        appState.showPhaseResult(orientation.target)
                    }
                    .disabled(appState.isBusy || blocker != nil)
                    .accessibilityIdentifier("phaseMapping.showOrientation")
                }
            }
            if run.orientationSource != .typedZones, let map = appState.phaseMapping.map, map.phaseNames.count > 1,
               let shown = appState.resolvedOrientationPhase {
                InspectorRow("Orientation of") {
                    Picker("Orientation of", selection: Binding(get: { shown },
                                                               set: { appState.selectOrientationPhase($0) })) {
                        ForEach(Array(map.phaseNames.enumerated()), id: \.offset) { index, name in
                            Text(name).tag(index)
                        }
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("phaseMapping.orientationPhase")
                }
                .help("The phase whose orientations Show Orientation draws.")
            }

            if run.orientationSource == .grains {
                parameterField("Reliable above", value: Binding(
                    get: { appState.phaseMapping.grainsReliableAbove },
                    set: { value in
                        appState.phaseMapping.grainsReliableAbove = min(100, max(0, value))
                        appState.grainsReliabilityDidChange()
                    }),
                               units: "of 100", format: "%.0f",
                               help: "A position is drawn as its best phase when that phase is at least this far ahead of the "
                                   + "best other one (100 · (1 − runner-up / winner)); below it the position is not indexed. "
                                   + "15 is ASTAR's published reading of a sure phase. Moving it redraws; nothing is matched again.")
            }
            if run.orientationSource == .typedZones {
                InspectorValueRow("Chance match at max |q|",
                                   String(format: "%.1f %%", locale: .autoupdatingCurrent, run.worstChanceMatchPercent))
                InspectorValueRow("Orientations", "\(run.libraryEntryCount)")
            }
            if run.matrixInPlaneDegrees.isFinite {
                InspectorValueRow("Matrix in-plane",
                                   "\(Num.fixed(Double(run.matrixInPlaneDegrees), 0))° (mod symmetry)")
            }
            if !run.qScaleIsPhysical {
                InspectorWarning("The Å⁻¹ scale is exploratory, not calibrated — every "
                                 + "distance above is only as good as it.")
            }
        }
    }

    /// A short caveat beside a value: the orange triangle carries the colour, the words stay primary text.
    private func caveatWord(_ text: String) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }

    private func swatch(_ row: PhaseMapPresentation.LegendRow) -> some View {
        LegendSwatch(color: row.color, stripe: row.stripe)
    }

    // MARK: Phase list

    private var matrixSelection: Binding<String> {
        Binding(
            get: { appState.phaseMapping.phases.first(where: \.isMatrix)?.id ?? "" },
            set: { newID in
                for index in appState.phaseMapping.phases.indices {
                    appState.phaseMapping.phases[index].isMatrix =
                        appState.phaseMapping.phases[index].id == newID
                }
            }
        )
    }

    /// The "On this detector" row: the tolerances the classifier uses, in detector pixels. Known variants has no
    /// "not indexed above" cliff, so it shows pair radius and matrix removal only.
    static func detectorResolutionText(_ resolution: PhaseVectorResolution,
                                       rule: PhaseVectorSettings.ClassificationRule,
                                       locale: Locale = .autoupdatingCurrent) -> String {
        var values = [resolution.pairRadiusPixels, resolution.matrixRemovalPixels]
        if rule != .knownVariants { values.append(resolution.notIndexedAbovePixels) }
        return values.map { Num.fixed($0, 2, locale: locale) }.joined(separator: " · ") + " px"
    }

    /// The phases come from the shared phase library (#513): Add Phase… opens
    /// its sheet (the Materials Project, or My Phases), From CIF file… a file,
    /// kept in My Phases too; then the window's models. The built-in crystals
    /// are no choice here (`CrystalModelLibrary.models`).
    private var addPhaseMenu: some View {
        InspectorAdaptiveMenu("Add Phase", systemImage: "plus") {
            Button("Add Phase…") { showAddPhaseSheet = true }
            Button("From CIF file…") { showCIFImporter = true }
            if !appState.acomSession.importedCrystalModels.isEmpty {
                Divider()
                ForEach(appState.acomSession.importedCrystalModels) { model in
                    Button(addPhaseMenuLabel(model, alreadyAdded: appState.phaseMapping.phases.contains { $0.model.id == model.id })) {
                        add(model)
                    }
                }
            }
        }
        .accessibilityIdentifier("phaseMapping.addPhase")
        .fileImporter(isPresented: $showCIFImporter,
                      allowedContentTypes: cifTypes,
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                // The import is held in the window's models, which ACOM
                // shares, kept in My Phases, and added as a phase.
                appState.importCIFIntoLibrary(from: url, as: .phase)
            case .failure(let error):
                appState.present(error)
            }
        }
        .libraryAddPhaseSheet(isPresented: $showAddPhaseSheet, as: .phase) { showCIFImporter = true }
    }

    /// `AppState.addPhaseMappingSlot(_:)` (`App/PhaseServices.swift`) is the
    /// one duplicate/matrix rule, shared with the Add Phase sheet and the door.
    private func add(_ model: CrystalModel) {
        appState.addPhaseMappingSlot(model)
    }

    private struct PhaseRow: View {
        @Environment(AppState.self) private var appState
        let index: Int
        let slot: PhaseMappingSlot
        @State private var draft = ""
        @State private var orientationDraft = ""
        /// The minus button registers its undo here (Edit > Undo Remove Phase).
        @Environment(\.undoManager) private var undoManager

        /// The matrix picker's own label (`pickerLabels`): a name another slot
        /// shares carries its zone axis, so no two rows read the same.
        /// Typed zone axes switched on: the zone, relationship and slab rows show (mac4DSTEM#184).
        private var typed: Bool { appState.phaseMapping.orientationSource == .typedZones }
        /// Grains and phases (#252): no phase is the matrix, and no excitation slab is used (the templates carry their own).
        private var grains: Bool { appState.phaseMapping.orientationSource == .grains }

        private var rowName: String {
            let labels = PhaseMappingSlot.pickerLabels(appState.phaseMapping.phases)
            return labels.indices.contains(index) ? labels[index] : slot.model.displayName
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(color)
                    .frame(width: LayoutPolicy.legendSwatch, height: LayoutPolicy.legendSwatch)
                VStack(alignment: .leading, spacing: 1) {
                    Text(rowName)
                    if typed {
                        Text(slot.isMatrix ? "matrix · zone \(slot.zoneAxisText)"
                                           : "zone \(slot.zoneAxisText)")
                            .font(.caption2).foregroundStyle(.secondary)
                    } else if slot.isMatrix, !grains {
                        Text("matrix").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                Button {
                    // Out of the list at once, and back by Edit > Undo; removing the matrix promotes the first phase.
                    appState.removePhaseMappingSlot(slotID: slot.slotID, undoManager: undoManager)
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("Remove \(slot.model.displayName)")
                .accessibilityLabel("Remove \(slot.model.displayName)")
                .accessibilityIdentifier("phaseMapping.phase.remove")
            }
            if typed {
            zoneAxisField
                .announcing(RoomAccessibilityText.malformedCaption(
                    draft: draft, parses: PhaseMappingSlot.parseZoneAxis(draft) != nil,
                    caption: RoomAccessibilityText.zoneAxisMalformed), after: .seconds(1.5))
            if !draft.isEmpty, PhaseMappingSlot.parseZoneAxis(draft) == nil {
                InspectorWarning(RoomAccessibilityText.zoneAxisMalformed)
            }
            if !slot.isMatrix {
                orientationRelationshipField
                    .announcing(RoomAccessibilityText.malformedCaption(
                        draft: orientationDraft,
                        parses: PhaseMappingSlot.parseOrientationRelationships(orientationDraft) != nil,
                        caption: RoomAccessibilityText.relationshipMalformed), after: .seconds(1.5))
                excitationSlabField
                if !orientationDraft.isEmpty,
                   PhaseMappingSlot.parseOrientationRelationships(orientationDraft) == nil {
                    InspectorWarning(RoomAccessibilityText.relationshipMalformed)
                } else if let warning = appState.phaseMapping.relationshipWarning(for: slot) {
                    InspectorWarning(warning, systemImage: "exclamationmark.triangle")
                }
            }
            } else if !slot.isMatrix, !grains {
                excitationSlabField
            }
            }
            .onAppear {
                if draft.isEmpty { draft = "\(slot.u) \(slot.v) \(slot.w)" }
                if orientationDraft.isEmpty {
                    orientationDraft = slot.orientationRelationshipText
                }
            }
            // The axis can change UNDER the field — Find Matrix Zone Axis writes
            // the fitted [u v w] into the slot — so a draft filled once on
            // appear can go stale and disagree with the row's own label.
            // Refresh only when the field's own text no longer means the
            // slot's axis, so "0-12" stays as typed.
            .onChange(of: slot.zoneAxis) { _, axis in
                if PhaseMappingSlot.parseZoneAxis(draft) != axis {
                    draft = "\(axis.x) \(axis.y) \(axis.z)"
                }
            }
            // Same reasoning as the zone axis: refresh only when the slot's
            // text no longer matches what the draft holds, so a keystroke
            // mid-typo is never clobbered by this view's own last write.
            .onChange(of: slot.orientationRelationshipText) { _, text in
                if orientationDraft != text { orientationDraft = text }
            }
        }

        private var color: Color {
            // The run's colours: no matrix in a grains run, so every phase takes a hue of its own.
            let matrixIndex = grains ? -1 : appState.phaseMapping.phases.firstIndex(where: \.isMatrix) ?? 0
            let rgb = PhaseMapPresentation.color(phaseIndex: index, matrixPhaseIndex: matrixIndex)
            return Color(red: Double(rgb.r) / 255, green: Double(rgb.g) / 255,
                         blue: Double(rgb.b) / 255)
        }

        /// One field for the whole zone axis rather than three integer boxes.
        /// Three boxes cannot fit an inspector column without a fixed width,
        /// and "0 1 0" is how a crystallographer writes it anyway. A string
        /// that does not parse leaves the last valid axis in place and says so
        /// on the row, rather than silently becoming [0 0 0].
        private var zoneAxisField: some View {
            @Bindable var product = appState.phaseMapping
            return InspectorRow("Zone axis") {
                TextField("u v w", text: Binding(
                    get: { draft },
                    set: { text in
                        draft = text
                        guard let parsed = PhaseMappingSlot.parseZoneAxis(text) else { return }
                        product.updatePhase(id: slot.id) {
                            $0.u = parsed.x; $0.v = parsed.y; $0.w = parsed.z
                        }
                    }
                ))
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .labelsHidden()
                // The title string is the placeholder; without this VoiceOver names the field "u v w".
                .accessibilityLabel("Zone axis")
                .accessibilityIdentifier("phaseMapping.phase.zoneAxis")
            }
        }

        /// This phase's own excitation slab, or empty for the library's global
        /// value (Reference library › Advanced), which the empty field shows
        /// greyed. A thin plate's reflections stay excited much further from
        /// the Bragg condition than the matrix's — θ′ edge-on at 0.3 Å⁻¹ in the
        /// Thronsen recipe — so one global value cannot serve every phase.
        private var excitationSlabField: some View {
            @Bindable var product = appState.phaseMapping
            // Typed zones: the library's global value. A structures run: the one default for every phase.
            let global = typed ? product.reference.excitationSlabInvAngstrom : PhaseMappingProduct.structuresExcitationSlabDefault
            let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(3))
            return InspectorRow("Excitation slab") {
                HStack(spacing: 6) {
                    // By the slot's id, not `index`: `PendingEdits` keeps this closure
                    // as it was at the last keystroke, and by the time a toolbar
                    // verb flushes it an earlier phase may have been removed —
                    // the index would then name a different phase.
                    let slotID = slot.id
                    NumberEntryField(title: "Excitation slab", value: slot.excitationSlabInvAngstrom,
                                     format: format, prompt: DecimalEntryFormat(format).format(global),
                                     emptyClears: true) { value in
                        product.updatePhase(id: slotID) { $0.excitationSlabInvAngstrom = value }
                    }
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: LayoutPolicy.numericFieldWidth)
                    .accessibilityIdentifier("phaseMapping.phase.excitationSlab")
                    // The grey prompt that shows the global value is not spoken; a hint, not a value, so what is typed is still read.
                    .accessibilityHint(RoomAccessibilityText.globalFallbackHint(
                        isEmpty: slot.excitationSlabInvAngstrom == nil,
                        globalText: DecimalEntryFormat(format).format(global), unit: "per ångström"))
                    Text("Å⁻¹")
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                .accessibilityLabel("Excitation slab")
            }
            .help("How far from the Bragg condition this phase's reflections still "
                  + "count as excited. A thin plate or needle needs more than a bulk crystal. "
                  + "Empty = the default, shown grey. Changing it marks the map as needing a re-run.")
        }

        /// The orientation relationship to the matrix, in the form a paper
        /// states it — pairs of parallel lattice vectors. Kept as free text
        /// like the zone axis field, and for the same reason: a malformed
        /// entry stays visible with its own caption rather than silently
        /// reverting, and the last valid parse (here, the empty list) is what
        /// the run actually uses.
        private var orientationRelationshipField: some View {
            @Bindable var product = appState.phaseMapping
            return InspectorRow("Parallel to matrix") {
                TextField("Any rotation", text: Binding(
                    get: { orientationDraft },
                    set: { text in
                        orientationDraft = text
                        product.updatePhase(id: slot.id) { $0.orientationRelationshipText = text }
                    }
                ))
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .labelsHidden()
                // The title string is the placeholder; without this VoiceOver names the field "Any rotation".
                .accessibilityLabel("Parallel to matrix")
                .accessibilityHint("A plane or direction parallel to the matrix's; empty allows any rotation")
                .accessibilityIdentifier("phaseMapping.phase.relationship")
            }
            .help("This phase's plane (hkl) or direction [uvw] that lies parallel "
                  + "to the matrix's, as an orientation relationship is written; "
                  + "list each variant, e.g. (002) ∥ (200), (002) ∥ (020). Empty = "
                  + "any in-plane rotation. Applied once the matrix orientation "
                  + "is fitted.")
        }
    }

    // MARK: Small controls

    /// `NumericField` is the one place a UI form control takes a width
    /// (`LayoutPolicy.swift`, presentation contract rule 4) — these wrap it so
    /// the panel spells no frame of its own.
    ///
    /// `help`, when given, is the row's own explanatory paragraph — an
    /// Xcode-style tooltip on the row it explains, rather than inline prose.
    /// The caller's printf precision (`"%.2f"` → 2 decimals) as the field's
    /// display format. It is the MINIMUM number of decimals, up to six, so the
    /// field shows the stored value's own digits instead of rounding what the
    /// reader sees (0.0275 is not shown as 0,03). A display choice only: the
    /// field no longer commits the text it shows (`NumberEntryField.resolve`).
    /// (`1,600` in a German locale read as sixteen hundred; `1,60` and `2,0`
    /// do not.) Pure and `static` so the output is unit-tested.
    static func displayFormat(_ printf: String) -> FloatingPointFormatStyle<Double> {
        let digits = printf.split(separator: ".").last
            .flatMap { Int($0.prefix { $0.isNumber }) } ?? 3
        let minimum = min(max(digits, 0), 6)
        return .number.precision(.fractionLength(minimum...6))
    }

    @ViewBuilder
    private func parameterField(_ title: String, value: Binding<Double>,
                                units: String, format: String, help: String? = nil) -> some View {
        if let help {
            InspectorRow(title) {
                NumericField(title, value: value,
                             format: Self.displayFormat(format), unit: units)
                    .labelsHidden()
                    .accessibilityHint(RoomAccessibilityText.briefHint(from: help))
            }
            .help(help)
        } else {
            InspectorRow(title) {
                NumericField(title, value: value,
                             format: Self.displayFormat(format), unit: units)
                    .labelsHidden()
            }
        }
    }

    @ViewBuilder
    private func intField(_ title: String, value: Binding<Int>, help: String? = nil) -> some View {
        if let help {
            InspectorRow(title) {
                NumericField(title, value: value, format: .number)
                    .labelsHidden()
                    .accessibilityHint(RoomAccessibilityText.briefHint(from: help))
            }
            .help(help)
        } else {
            InspectorRow(title) {
                NumericField(title, value: value, format: .number)
                    .labelsHidden()
            }
        }
    }

    /// `PhaseVectorSettings.ClassificationRule`'s raw values are the Core
    /// enum's Swift case names (`search`, `knownVariants`); this is a
    /// presentation label only, kept here rather than on the Core type
    /// itself so a picker word choice never touches `Core/`.
    private func classifierLabel(_ rule: PhaseVectorSettings.ClassificationRule) -> String {
        switch rule {
        case .search: "Search"
        case .knownVariants: "Known variants"
        }
    }
}

/// One colour key square of a phase-map legend row, solid or striped exactly as
/// the map paints it. Shared by the inspector's result list and the map pane's
/// footer legend, so the two cannot drift apart.
struct LegendSwatch: View {
    let color: PhaseMapPresentation.RGB
    /// The second stripe tone; nil = solid.
    let stripe: PhaseMapPresentation.RGB?

    var body: some View {
        func tone(_ c: PhaseMapPresentation.RGB) -> Color {
            Color(red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255)
        }
        let side = LayoutPolicy.legendSwatch
        let shape = RoundedRectangle(cornerRadius: 2)
        return Canvas { context, _ in
            guard let second = stripe else {
                context.fill(Path(CGRect(x: 0, y: 0, width: side, height: side)),
                             with: .color(tone(color)))
                return
            }
            // The map's stripe (`isFirstStripeTone`: first tone where
            // (x + y) % period < period / 2) at 1 pt per map pixel, so the
            // swatch shows exactly the two tones and the orientation the map
            // draws; a 12-pt swatch carries four periods.
            let period = CGFloat(PhaseMapPresentation.stripePeriod)
            context.fill(Path(CGRect(x: 0, y: 0, width: side, height: side)),
                         with: .color(tone(second)))
            var band = Path()
            var k: CGFloat = 0
            while k < 2 * side {
                band.move(to: CGPoint(x: k, y: 0))
                band.addLine(to: CGPoint(x: k + period / 2, y: 0))
                band.addLine(to: CGPoint(x: 0, y: k + period / 2))
                band.addLine(to: CGPoint(x: 0, y: k))
                band.closeSubpath()
                k += period
            }
            context.fill(band, with: .color(tone(color)))
        }
        .frame(width: side, height: side)
        .clipShape(shape)
    }
}

/// The "Add Phase" menu's label for an imported model: a model already in the phase list says why it is offered again
/// (a second zone axis of one structure is a second phase — `PhaseMappingProduct.add`).
func addPhaseMenuLabel(_ model: CrystalModel, alreadyAdded: Bool) -> String {
    let label = importedCrystalModelLabel(model)
    return alreadyAdded ? "\(label) (another zone axis)" : label
}
