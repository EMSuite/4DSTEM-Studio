import ShellControls
import ShellInspector
import ShellLayout
import SwiftUI
import DiffractoGeometry   // the ellipse fit's members (model, profile, residual...): DiffractoKit's
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

/// Prepare's controls, as inspector sections in the shared card vocabulary
/// (`InspectorSection` / `InspectorRow` / `InspectorValueRow` /
/// `InspectorActionRow` / `InspectorAdaptiveButton` / `InspectorStatusRow` /
/// `InspectorNote`, `UI/InspectorRows.swift`) — the same kit as the other
/// five rooms. This room drove two additions to that kit, both now shared
/// (`InspectorRows.swift`, not a one-room draft): `InspectorAdaptiveButton`,
/// so a narrow column gets a whole icon-only button rather than a truncated
/// label, and `InspectorStatusRow`, so a calibration item's short status
/// word can't wrap or float detached from its label. Kept from the earlier
/// draft: the readiness line that counts the six steps (`readinessSummary`).
///
/// Migrated from `UI/PrepareSidebar`, `UI/CalibrationReadinessView` and
/// `UI/CalibrationDetailsView`. Everything scientific is carried over
/// unchanged — the same properties, the same provenance vocabulary, the same
/// formats, the same refusals and the same accessibility identifiers. Three
/// things are presentation-only and did change:
///
/// - Every readiness row is a real `LabeledContent` now. The old view built
///   the row by hand (`VStack` + `Spacer` + `fixedSize`) because it was hosted
///   in the sidebar's `List`, where `LabeledContent` laid the kind, the detail
///   and the provenance on one truncated line. In a grouped `Form` the label
///   stacks for us, so the hand-built stack is gone and the row reads the same.
/// - "Compute Mean / Max" no longer waits for the diffraction pane to be the
///   active one. The statistics are a property of the cube, not of which pane
///   has focus, and UI has no pane focus model.
/// - Manual Q/R editors remain reachable after a valid manual value makes the
///   readiness row green. R has no in-app measurement path; Q's editor stays
///   available for manual provenance alongside its crystal route.
struct PrepareSettings: View {
    @Environment(AppState.self) private var appState
    // Advanced disclosures are presentation state, remembered per window so
    // returning to Prepare does not reopen a wall of py4DSTEM kwargs. Passed
    // to InspectorSection's own `expanded` binding rather than its default
    // @SceneStorage key, so these two keys (unchanged since before this
    // conversion) keep whatever a returning window already remembered.
    @SceneStorage("prepare.settings.advancedCorrection.isExpanded") private var showsDiagnostics = false
    // The key is `EllipseFitAnnulus`'s too: the diffraction pane draws the fit annulus while this section is open.
    @SceneStorage(EllipseFitAnnulus.sectionStorageKey) private var showsEllipse = false
    /// Destructive, so it asks first — the same pattern as "Reset Recommended
    /// Settings" and "Reset Alignment". Plain `@State`: a half-open dialog is
    /// not worth remembering across a window.
    @State private var showsClearConfirmation = false
    /// The manual ellipse as typed, before Apply Ellipse. Nil shows the
    /// ellipse in use, so the fields open on it and editing is a tweak;
    /// cleared whenever the calibration's ellipse changes. UI draft only:
    /// nothing reaches the calibration except through Apply.
    @State private var ellipseDraftA: Double?
    @State private var ellipseDraftB: Double?
    @State private var ellipseDraftThetaDegrees: Double?
    @State private var rotationDraftDegrees: Double?
    @State private var rotationDraftTranspose: Bool?

    /// The pipeline order of the calibration steps; the readiness line
    /// counts them in this order and it is the one place the order is stated.
    static let stepOrder: [CalibrationReadinessKind] = [.originProbe, .ellipse, .rotation, .qScale, .rScale]

    /// The readiness line: how many of the six steps are set, and what is
    /// still in the way. Six, not five — the accelerating voltage is the
    /// sixth and the verdict counts it (`CalibrationSession.verdict`).
    static func readinessSummary(readyCount: Int, blockers: [String]) -> String {
        let total = stepOrder.count + 1
        if blockers.isEmpty { return "Quantitative — all \(total) steps set" }
        // The count only: each row above already says what it still needs.
        return "Quantitative in \(readyCount) of \(total) steps"
    }

    /// core-data-05: the excluded-fraction disclosure obeys the shared
    /// policy floor, not the retired 0.5% — readiness and the refusal path
    /// already use `excludedFractionDisclosureFloor`, and Gate B measured
    /// 0.5% as inside the trim's own false-positive range.
    static func disclosesExcludedFraction(_ excluded: Float) -> Bool {
        excluded > Calibration.excludedFractionDisclosureFloor
    }

    /// What the missing voltage holds up, under its row. Disks, strain and phase maps work on the detected vectors alone.
    static let voltageNotSetNote = "Needed for Reconstruction only (DPC, parallax, ptychography)."

    /// The "Positions used" value. When the origin fit's per-position validity
    /// mask is present it shows the absolute count — "142 of 150 positions" —
    /// which localises the disclosure the scalar cannot; a restored session
    /// carries no mask (not persisted, D3) and falls back to the percentage.
    /// Mirrors `WorkspaceInspector.validityLabel`'s "N of M positions" wording
    /// so the count reads identically across the app (ADR 033).
    static func positionsUsedValue(excludedFraction excluded: Float, validity: [Bool]?) -> String {
        let excludedPercent = Double(excluded) * 100
        if let validity, !validity.isEmpty {
            let total = validity.count
            let kept = validity.reduce(0) { $0 + ($1 ? 1 : 0) }
            return String(format: "%@ of %@ positions (%.0f%% excluded as outliers)",
                          CalibrationUnitConversion.displayCount(kept), CalibrationUnitConversion.displayCount(total), excludedPercent)
        }
        return String(format: "%.0f%% (%.0f%% excluded as outliers)",
                      (1 - Double(excluded)) * 100, excludedPercent)
    }

    /// After a reopen the fit's own record (`lastEllipseFit`) is gone, so the
    /// sector count is absent and is not printed as "0/36".
    static func fitAnywayNote(occupiedBins: Int?) -> String {
        let sectors = occupiedBins.map { " on \($0)/36 sectors" } ?? ""
        return "Fitted anyway\(sectors) — rests on your assertion that the annulus held one ring."
    }

    /// Manual Q/R editing stays reachable after the value becomes ready, for
    /// every provenance but one. R has no measurement path in this app. Q's
    /// imported value is exactly the one worth overriding — py4DSTEM's own DM
    /// reader documents Gatan files whose calibration is invalid — and a
    /// restored session value must not lock its editor either (an earlier
    /// version locked both; tests caught it). Only a Q measured in the app
    /// from a known crystal keeps the field away: that number was earned
    /// here, and overriding it is a re-measure, not a typo.
    static func shouldShowManualScaleEditor(
        for kind: CalibrationReadinessKind,
        status: CalibrationReadinessStatus
    ) -> Bool {
        switch kind {
        case .rScale:
            return true
        case .qScale:
            if case .ready(.measuredInApp) = status { return false }
            return true
        case .originProbe, .ellipse, .rotation:
            return false
        }
    }

    /// The manual field's hover text: what entering a value does to the value
    /// already there, so an imported or restored scale is overridden knowingly.
    static func manualScaleHelp(status: CalibrationReadinessStatus, otherwise: String) -> String {
        guard case .ready(let provenance) = status else { return otherwise }
        // Manual is the field's own state; `otherwise` describes what the field
        // offers before there is a value (for Q, the known-crystal button).
        if provenance == .manual { return "Your value. Entering another replaces it." }
        return "Replaces the value \(provenance.rawValue.lowercased()); provenance becomes Manual."
    }

    private var report: CalibrationReadinessReport {
        appState.calibrationSession.readiness
    }

    var body: some View {
        @Bindable var session = appState.calibrationSession

        Group {
        PatternStatisticsSection()

        InspectorSection("Calibration") {
            Group {
                // How the file was read, where the scan's scales are set: a scan taken as a square, pixel sizes that were not taken over.
                if let note = appState.descriptor?.openingNote {
                    InspectorNote(note)
                        .accessibilityIdentifier("calibration.openingNote")
                }
                if let note = CalibrationCarryNotes.sectionNote(
                    invalidated: appState.loadedView.invalidatedCalibration
                ) {
                    InspectorWarning(note)
                        .accessibilityIdentifier("calibration.notCarried.session")
                }
                ForEach(report.items) { item in
                    readinessRow(item)
                }
                // The accelerating voltage is calibration — DPC, parallax and
                // ptychography all consume it — so it lives with the other
                // physical scales, not inside one consumer's workflow.
                // Identifier unchanged on purpose.
                InspectorRow("Voltage") {
                    OptionalNumericField(
                        title: "Accelerating voltage (kV)",
                        value: appState.calibrationSession.acceleratingVoltage,
                        format: .number.precision(.fractionLength(0...2)),
                        unit: "kV",
                        onCommit: appState.setManualAcceleratingVoltage
                    )
                    .labelsHidden()
                    .accessibilityIdentifier("calibration.acceleratingVoltage")
                }
                // The convergence semi-angle (#511): with the voltage and the Q scale, the Origin & probe row shows the probe
                // radius the optics imply and flags a typed radius more than 20 % off it.
                InspectorRow("Convergence") {
                    OptionalNumericField(
                        title: "Convergence semi-angle (mrad)",
                        value: appState.calibrationSession.convergenceSemiAngleMrad,
                        format: .number.precision(.fractionLength(0...3)),
                        unit: "mrad",
                        onCommit: appState.setConvergenceSemiAngle
                    )
                    .labelsHidden()
                    .accessibilityIdentifier("calibration.convergenceSemiAngle")
                    .help("The probe's convergence semi-angle α. With the voltage and the Q scale it gives the expected probe radius "
                          + "(α/λ in reciprocal space), which the Origin & probe row shows and checks a typed radius against.")
                }
                // "Not set" alone left open whether anything was wrong (a scan whose file states no voltage, 5.3.0 walk).
                if !session.hasUsableVoltage {
                    InspectorNote(Self.voltageNotSetNote)
                }
                // The same verdict the dataset card shows.
                let verdict = session.verdict
                let ready = report.items.filter { $0.status.isReady }.count
                    + (session.hasUsableVoltage ? 1 : 0)
                // Colour on the symbol only; the sentence stays primary text.
                Label {
                    Text(Self.readinessSummary(readyCount: ready, blockers: verdict.blockers))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: verdict.quantitative ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(verdict.quantitative ? Color.green : Color.orange)
                        .accessibilityHidden(true)   // the sentence beside it says the same
                }
                .accessibilityIdentifier(verdict.quantitative ? "calibration.ready" : "calibration.notQuantitative")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("calibration.readiness")

            // The open item this closes: a measured calibration could not be
            // taken back in the app — a wrong ellipse fit or a mistyped scale
            // meant reloading the file. Offered only when there is something
            // to remove, as "Reset Alignment" and "Restore Fitted Origin" are:
            // a control that would do nothing is not a control.
            if session.hasAnyCalibrationValue {
                InspectorActionRow {
                    InspectorAdaptiveButton("Clear Calibration", systemImage: "xmark.circle") {
                        showsClearConfirmation = true
                    }
                    .disabled(appState.isBusy)
                    .accessibilityIdentifier("calibration.clear")
                    .help("Returns every calibration above to Not set, without reloading the file.")
                }
            }
        }
        .confirmationDialog(
            "Clear all calibration values?",
            isPresented: $showsClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear Calibration", role: .destructive) {
                appState.clearCalibrationAndRecord()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Origin & probe, ellipse distortion, R–Q rotation and the Q and R "
               + "pixel scales all go back to Not set, whether they were measured "
               + "here or came from the file. The accelerating voltage stays, and "
               + "the data is not reloaded. The orientation map, any parallax "
               + "alignment and the ptychography reconstruction are discarded because "
               + "they were computed against these values; strain and phase maps are "
               + "kept, and should be rerun after you recalibrate.")
        }

        diagnosticsSection
        ellipseCorrectionSection
        }
        .disabledWhileRunning(appState)
    }

    /// A section of `body`, factored out only so it reads as one unit; no
    /// logic moved, nothing renamed.
    @ViewBuilder
    private var diagnosticsSection: some View {
        @Bindable var session = appState.calibrationSession
        let calibration = session.calibration
        // Diagnostic and fitting controls that supplement the single readiness
        // path. Physical Q/R values are intentionally edited only in the
        // readiness rows, so the same value, unit, provenance and consequence
        // cannot drift between duplicate controls.
        InspectorSection("Fit diagnostics & advanced correction", expanded: $showsDiagnostics) {
            InspectorValueRow("Origin source", calibration.originProvenance.displayName)
                .help("Where the origin comes from: a fit, the file, the session, or a centre set by hand. Per-position fitted origins are reported separately.")

            InspectorRow("Origin fit") {
                Picker("Origin fit", selection: $session.originFitFunction) {
                    ForEach(OriginFitFunction.allCases) { fit in
                        Text(fit.rawValue).tag(fit)
                    }
                }
                .labelsHidden()
            }
            InspectorRow("Fit over") {
                Picker("Fit over", selection: $session.originFitScope) {
                    ForEach(OriginFitScope.allCases) { scope in
                        Text(scope.rawValue).tag(scope)
                    }
                }
                .labelsHidden()
                .accessibilityIdentifier("calibration.originFitScope")
                .tooltip("Which scan positions the origin surface is fitted over (py4DSTEM fit_origin's mask). The surface is "
                    + "extended to the whole scan either way.",
                    hint: "Fit the origin over the vacuum around a particle")
                .onChange(of: session.originFitScope) { _, scope in
                    if scope == .selectedRegion, appState.realSpaceShape == .point { appState.realSpaceShape = .rectangle }
                }
            }
            if session.originFitScope == .selectedRegion {
                ScanRegionRows(appState: appState)
                InspectorNote(appState.realSpaceShape == .point
                    ? "One point fixes no origin surface. Choose a rectangle or a circle."
                    : "Fits the origin only over the ROI on the scan image and extends it to the whole scan. Place it on vacuum, or where "
                        + "the beam is clear, and make it as large as you can.")
            }
            InspectorRow("Origin method") {
                Picker("Origin method", selection: $session.originMethod) {
                    ForEach(OriginMethod.allCases, id: \.self) { method in
                        Text(method.label).tag(method)
                    }
                }
                .labelsHidden()
                .tooltip("Centre of mass is the fast default. Friedel finds the beam through a "
                    + "beamstop by the pattern's own symmetry, auto-masking the stop (py4DSTEM "
                    + "get_origin_friedel + get_beamstop_mask). Slower — an FFT per pattern — and "
                    + "opt-in for data whose direct beam is occluded.",
                    hint: "Centre of mass is fast; Friedel is for an occluded direct beam")
            }
            InspectorActionRow {
                Button {
                    PendingEdits.run { await appState.calibrateOrigin() }
                } label: {
                    Label("Calibrate Origin", systemImage: "scope")
                }
                .disabled(appState.isBusy)
                .accessibilityIdentifier("calibration.calibrateOrigin")
                Button {
                    PendingEdits.run { await appState.originFromBraggPeaksInOneStep() }
                } label: {
                    Label("Origin from Bragg Peaks", systemImage: "circle.grid.cross")
                }
                .disabled(appState.isBusy)
                .accessibilityIdentifier("calibration.originFromBraggPeaks")
                .tooltip("Follows the direct beam among the detected Bragg disks (py4DSTEM measure_origin + "
                    + "fit_origin) instead of the centre of mass. For crystals whose strong disks pull the centre of "
                    + "mass off the beam. Runs Detect All Disks first when there is no current detection.",
                    hint: "For crystals whose strong disks pull the centre of mass")
                Button {
                    PendingEdits.run { await appState.calibrateRotation() }
                } label: {
                    Label("Measure R–Q Rotation", systemImage: "rotate.3d")
                }
                .disabled(appState.isBusy)
            }
            // mac4DSTEM#210: the distortion of a single-crystal scan, measured on the matrix's own spots. One button alone,
            // full width; the result is a value row and is applied only by the user's second click (preview, then commit).
            InspectorActionRow {
                Button {
                    PendingEdits.run { await appState.fitDistortionFromSpots() }
                } label: {
                    Label("Fit Distortion from Spots", systemImage: "oval")
                }
                .disabled(appState.isBusy || appState.spotDistortionBlocker != nil)
                .accessibilityIdentifier("calibration.fitDistortionFromSpots")
                .tooltip(appState.spotDistortionBlocker
                    ?? "Measures the detector's stretch on the matrix crystal's own spots: the predicted spots of the "
                    + "matrix (Phase mapping's, else the Orientation task's crystal) against the detected disks, by least "
                    + "squares. For a scan of one crystal, "
                    + "which has no ring for Fit Detector Ellipse. Nothing changes until you apply it.",
                    hint: "For a single-crystal scan without a ring")
            }
            // Why the button is grey, in sight: a tooltip on a disabled button is found by nobody (seen on the 5.3.0 walk).
            if let blocker = appState.spotDistortionBlocker, !appState.isBusy {
                InspectorNote("Fit Distortion from Spots: " + blocker.prefix(1).lowercased() + blocker.dropFirst())
            }
            if let refusal = appState.spotDistortion.refusal, !appState.isBusy {
                InspectorNote(refusal)
            }
            if let fit = appState.spotDistortion.pending {
                InspectorValueRow("Spot distortion", fit.summary())
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("calibration.spotDistortion")
                    .help("Stretch of the long over the short axis, the long axis' direction on the detector (from the column "
                        + "axis towards the row axis), and how far the detected spots are from the fitted ones, with the "
                        + "stretch and with rotation and scale alone. From \(fit.pairCount) spots at \(fit.positionCount) positions.")
                InspectorActionRow {
                    Button {
                        appState.applySpotDistortion()
                    } label: {
                        Label("Apply Distortion", systemImage: "checkmark.circle")
                    }
                    .disabled(appState.isBusy)
                    .accessibilityIdentifier("calibration.applySpotDistortion")
                    .tooltip("Sets the ellipse correction to this fit and the Q pixel scale to the one that belongs to the "
                        + "corrected pattern (the correction scales the long axis down to the short one). Clear Calibration "
                        + "or the Ellipse correction section undo it.",
                        hint: "Sets the ellipse correction and the matching Q scale")
                }
            }

            if let radius = calibration.probeRadius {
                InspectorValueRow("Probe radius", CalibrationUnitConversion.displayNumber(Double(radius), digits: 3) + "\u{00A0}px")
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("calibration.probeRadius")
                    .accessibilityValue(String(format: "%.1f", locale: .autoupdatingCurrent, radius))
            }
            // The residual the GATE judged, over every scan position the fit was asked to describe — one number for one decision.
            if let residual = calibration.judgedOriginResidual {
                InspectorValueRow("Fit residual", String(format: "%.3f px RMS", locale: .autoupdatingCurrent, residual))
            }
            if let fit = calibration.origin?.regionFit {
                InspectorValueRow("Fitted over", "\(CalibrationUnitConversion.displayCount(fit.positions)) positions (ROI)")
                    .help("The origin's surface was fitted to these scan positions only and extended to the others.")
                InspectorValueRow("Standard error up to", String(format: "%.3f px", locale: .autoupdatingCurrent, fit.largestError))
                    .help("The standard error of the fitted surface at the scan position where it is largest, from the scatter of the "
                        + "origins inside the ROI. It holds only if the origin moves over the rest of the scan as the chosen Origin fit "
                        + "says: a movement the ROI doesn't show is not in it. A larger ROI makes it smaller.")
            }
            // The excluded fraction, where the reader who sees the number sees it: the surface was fitted without these positions,
            // and the residual above still counts them.
            if let origin = calibration.origin,
               let excluded = origin.excludedFraction,
               Self.disclosesExcludedFraction(excluded) {
                InspectorValueRow(
                    "Positions used",
                    Self.positionsUsedValue(excludedFraction: excluded,
                                             validity: origin.originValidity)
                )
                .help("The origin fit is robust: scan positions whose measured origin sits far "
                    + "from the fitted surface are excluded and the surface refitted. Excluding "
                    + "nothing means there was no outlier tail to remove, not that every "
                    + "position measured well.")
            }
            if let summary = appState.qCalibration.selfCheckSummary {
                InspectorValueRow("Q shell check", summary)
                    .help("The reciprocal scale assumes the innermost detected peak is the "
                        + "innermost allowed reflection. With two shells visible the app checks "
                        + "that assumption against the crystal; with one it cannot, and says so "
                        + "rather than passing silently.")
            }
            if let estimate = appState.zoneAxisEstimateInForce {
                InspectorValueRow("Q from zone axis", QCalibrationRun.zoneAxisText(estimate))
                    .help(estimate.explanation)
            }
            if let rotation = calibration.rotationRad {
                let transposed = (calibration.transposeQR ?? false) ? " ⊤" : ""
                InspectorValueRow(
                    "R–Q rotation",
                    RQRotationConvention.displayText(fromApp: rotation) + transposed
                )
                InspectorActionRow {
                    Button {
                        appState.flipRotation180()
                    } label: {
                        Label("Flip 180°", systemImage: "arrow.uturn.left.circle")
                    }
                    .accessibilityIdentifier("calibration.action.flipRotation180")
                    .tooltip("The curl method cannot distinguish θ from θ + 180°. If iDPC contrast is inverted, flip it here.",
                             hint: "Flips inverted iDPC contrast")
                }
            }
            manualRotationRows(calibration)
        }
    }

    /// The R–Q rotation typed by hand (#275): py4DSTEM's QR_rotation_degrees and QR_flip, the convention the "R–Q rotation"
    /// row shows, applied only by the button, as the typed ellipse is. For a dataset whose centre-of-mass field cannot decide
    /// the rotation, or a value known from another tool.
    @ViewBuilder
    private func manualRotationRows(_ calibration: Calibration) -> some View {
        let degrees = rotationDraftDegrees
            ?? calibration.rotationRad.map { RQRotationConvention.displayDegrees(fromApp: $0) } ?? 0
        let transpose = rotationDraftTranspose ?? calibration.transposeQR ?? false
        let help = "Enter the R–Q rotation by hand in py4DSTEM's convention (QR_rotation_degrees; the file's QR_rotation is in radians) and whether the detector axes are transposed (QR_flip): the numbers the R–Q rotation row shows. It replaces a measured rotation; DPC, strain and parallax follow it."
        InspectorRow("Typed θ") {
            NumericField(
                "R–Q rotation in degrees",
                value: Binding(get: { degrees }, set: { rotationDraftDegrees = $0 }),
                format: .number.precision(.fractionLength(0...3)),
                unit: "°"
            )
            .labelsHidden()
            .accessibilityIdentifier("calibration.rotation.manualTheta")
        }
        .help(help)
        InspectorRow("Transposed") {
            Toggle("Detector axes transposed", isOn: Binding(get: { transpose }, set: { rotationDraftTranspose = $0 }))
                .labelsHidden()
                .accessibilityIdentifier("calibration.rotation.manualTranspose")
        }
        .help(help)
        InspectorActionRow {
            Button {
                appState.applyManualRotation(py4DSTEMDegrees: degrees, transpose: transpose)
            } label: {
                Label("Apply Rotation", systemImage: "checkmark.circle")
            }
            .disabled(appState.isBusy || !appState.hasDataset)
            .accessibilityIdentifier("calibration.rotation.applyManual")
            .tooltip(help, hint: "Applies the rotation entered above")
        }
        .onChange(of: calibration.rotationRad) {
            rotationDraftDegrees = nil
            rotationDraftTranspose = nil
        }
        .onChange(of: calibration.transposeQR) {
            rotationDraftDegrees = nil
            rotationDraftTranspose = nil
        }
    }

    /// A section of `body`, factored out — see `diagnosticsSection`.
    @ViewBuilder
    private var ellipseCorrectionSection: some View {
        @Bindable var session = appState.calibrationSession
        let calibration = session.calibration
        InspectorSection("Ellipse correction", expanded: $showsEllipse) {
            // Value, unit: one row per radius, because two fields beside one
            // label do not fit the column's minimum width.
            InspectorRow("Fit annulus inner") {
                NumericField(
                    "Inner fit radius in pixels",
                    value: $session.ellipseFitInnerRadius,
                    format: .number.precision(.fractionLength(0...2)),
                    unit: "px"
                )
                .labelsHidden()
            }
            InspectorRow("Fit annulus outer") {
                NumericField(
                    "Outer fit radius in pixels",
                    value: $session.ellipseFitOuterRadius,
                    format: .number.precision(.fractionLength(0...2)),
                    unit: "px"
                )
                .labelsHidden()
            }
            InspectorActionRow {
                Button {
                    PendingEdits.run { await appState.calibrateEllipse() }
                } label: {
                    Label("Fit Ellipse", systemImage: "oval")
                }
                .disabled(appState.isBusy)
                .tooltip("Fits the detector-shaped Bragg map when displayed; otherwise fits the scan-mean diffraction pattern. The annulus must contain a ring with broad angular coverage.",
                         hint: "The annulus must contain a ring with broad angular coverage")
            }

            // Offered only while the last fit was refused for coverage between
            // the sparse floor and the degeneracy bound — a "fit anyway" retry
            // could succeed on the caller's assertion that the annulus holds
            // one ring (`CalibrationSession.refuseEllipseFit`).
            if let offeredBins = session.ellipseFitAnywayOffer {
                InspectorActionRow {
                    Button {
                        PendingEdits.run { await appState.calibrateEllipse(acceptSparseCoverage: true) }
                    } label: {
                        Label("Fit Anyway", systemImage: "exclamationmark.triangle")
                    }
                    .disabled(appState.isBusy)
                    .help("Only \(offeredBins) of 36 sectors carry ring signal, so an ellipse is underdetermined: spots from a few grains fit one as well as a distorted detector does. Fit anyway only if this annulus holds exactly one ring. The result is marked “Fit anyway” and is used by strain and ACOM.")
                }
                InspectorNote("Refused: ring signal in \(offeredBins) of 36 sectors. Fit Anyway accepts it if the annulus holds one ring.")
            }

            manualEllipseRows(calibration)

            if calibration.hasEllipse,
               let a = calibration.ellipseA,
               let b = calibration.ellipseB,
               let theta = calibration.ellipseTheta {
                InspectorValueRow(
                    "Correction",
                    CalibrationUnitConversion.ellipseSummary(a: a, b: b, thetaDegrees: theta * 180 / .pi)
                )
                .help("Applied to calibrated Bragg maps, strain, and ACOM in py4DSTEM's qx/qy convention.")
                if session.provenance.ellipse == .fitAnyway {
                    InspectorNote(Self.fitAnywayNote(occupiedBins: session.lastEllipseFit?.occupiedAngularBins))
                }
                if let fit = session.lastEllipseFit {
                    InspectorValueRow("Model", fit.model.rawValue)
                    InspectorValueRow(
                        "Residual",
                        String(format: "%.3f · %d/36 sectors", locale: .autoupdatingCurrent, fit.normalizedResidual, fit.occupiedAngularBins)
                    )
                    if let profile = fit.profile {
                        InspectorValueRow(
                            "Ring widths",
                            String(format: "inner %.3g · outer %.3g px", locale: .autoupdatingCurrent, profile.innerSigma, profile.outerSigma)
                        )
                    } else if let reason = fit.profileFallbackReason {
                        InspectorNote("Profile fallback: \(reason)")
                    }
                }
            }
        }
    }

    /// The ellipse typed by hand (owner decision 5, 2026-09-28): py4DSTEM's
    /// a, b and θ, in the convention the "Correction" line shows, applied
    /// only by the button. One row per value, like the fit annulus.
    @ViewBuilder
    private func manualEllipseRows(_ calibration: Calibration) -> some View {
        let a = ellipseDraftA ?? calibration.ellipseA ?? 0
        let b = ellipseDraftB ?? calibration.ellipseB ?? 0
        let thetaDegrees = ellipseDraftThetaDegrees
            ?? calibration.ellipseTheta.map { $0 * 180 / .pi } ?? 0
        let help = "Enter an ellipse by hand in py4DSTEM's convention: semi-axes a (the longer) and b in detector pixels, θ the tilt of the a axis from qx (the row axis) in degrees — the numbers the Correction line shows. Only b/a and θ change the correction; a and b size the drawn ring."
        InspectorRow("Semi-axis a") {
            NumericField(
                "Semi-axis a in pixels",
                value: Binding(get: { a }, set: { ellipseDraftA = $0 }),
                format: .number.precision(.fractionLength(0...4)),
                unit: "px"
            )
            .labelsHidden()
            .accessibilityIdentifier("calibration.ellipse.manualA")
        }
        .help(help)
        InspectorRow("Semi-axis b") {
            NumericField(
                "Semi-axis b in pixels",
                value: Binding(get: { b }, set: { ellipseDraftB = $0 }),
                format: .number.precision(.fractionLength(0...4)),
                unit: "px"
            )
            .labelsHidden()
            .accessibilityIdentifier("calibration.ellipse.manualB")
        }
        .help(help)
        InspectorRow("θ") {
            NumericField(
                "Ellipse angle θ in degrees",
                value: Binding(get: { thetaDegrees }, set: { ellipseDraftThetaDegrees = $0 }),
                format: .number.precision(.fractionLength(0...3)),
                unit: "°"
            )
            .labelsHidden()
            .accessibilityIdentifier("calibration.ellipse.manualTheta")
        }
        .help(help)
        InspectorActionRow {
            Button {
                appState.applyManualEllipse(a: a, b: b, thetaDegrees: thetaDegrees)
            } label: {
                Label("Apply Ellipse", systemImage: "checkmark.circle")
            }
            .disabled(appState.isBusy || !(a > 0 && b > 0))
            .accessibilityIdentifier("calibration.ellipse.applyManual")
            .tooltip(help, hint: "Applies the ellipse entered above")
        }
        .onChange(of: [calibration.ellipseA, calibration.ellipseB, calibration.ellipseTheta]) {
            ellipseDraftA = nil
            ellipseDraftB = nil
            ellipseDraftThetaDegrees = nil
        }
    }

    // MARK: - Readiness

    /// One calibration's readiness row — shared with `ExportSheet` as
    /// `CalibrationReadinessRow.row` (previously hand-copied in both files;
    /// ExportSheet's copy had silently dropped the "fit anyway" orange
    /// warning).
    @ViewBuilder
    private func readinessRow(_ item: CalibrationReadinessItem) -> some View {
        CalibrationReadinessRow.row(
            item, appState: appState,
            rScaleFilenameConflict: rScaleFilenameConflict,
            qScaleUnavailableReason: qScaleUnavailableReason,
            inPrepare: true
        )
    }

    /// A scan-step token in the filename that disagrees with the R pixel scale
    /// actually in use, if both exist and they differ materially.
    ///
    /// File metadata rightly wins over a filename — but a user reading
    /// `…ss30nm…` while the app quietly uses an imported 49.5 nm/px gets no
    /// hint the two disagree, and R scale silently rescales every real-space
    /// axis and scale bar. This surfaces the disagreement without changing the
    /// precedence. Comparison is done in Å/px so a token in nm and a value in
    /// Å are not reported as a conflict merely for being in different units.
    private var rScaleFilenameConflict: String? {
        guard let path = appState.descriptor?.filePath,
              let size = appState.calibrationSession.calibration.rPixelSize,
              let inUse = CalibrationUnitConversion.realAngstromPerPixel(
                  value: size, units: appState.calibrationSession.calibration.rPixelUnits
              ),
              let token = Self.scanStepAngstromPerPixel(inFilename: path)
        else { return nil }

        // 5% absorbs rounding in an abbreviated filename token (a file written
        // as "ss30nm" for a true 30.4 nm step is not a conflict); a genuine
        // mismatch like 30 vs 49.5 nm is 65% out and still reported.
        let tolerance = 0.05
        guard abs(token.angstromPerPixel - inUse) > tolerance * max(token.angstromPerPixel, inUse)
        else { return nil }

        return "Filename says \(token.text) per scan step, but \(CalibrationUnitConversion.isPixelUnit(appState.calibrationSession.calibration.rPixelUnits) ? "the value in use" : "the imported value") is different. File metadata takes precedence — check which is right before trusting real-space scales."
    }

    /// Parses a `ss<number><unit>` scan-step token (e.g. `ss30nm`) from a
    /// filename. Returns nil when absent or unparseable, which is the common
    /// case — most filenames carry no such token and must not be flagged.
    ///
    /// The body is the one `CalibrationReadinessFilenameTests` pins against
    /// the old type; that test keeps testing the old type, and this copy must
    /// not drift from it while both exist.
    static func scanStepAngstromPerPixel(
        inFilename path: String
    ) -> (angstromPerPixel: Double, text: String)? {
        let name = (path as NSString).lastPathComponent
        // ui-09: the token must not start mid-word — unanchored, this
        // matched `ss30nm` inside `thickness30nm` and flagged a correct
        // imported calibration as conflicting with its own filename.
        guard let match = name.range(
            of: #"(?<![A-Za-z0-9])ss(\d+(?:[.,]\d+)?)(nm|pm|um|µm|a|å)"#,
            options: [.regularExpression, .caseInsensitive]
        ) else { return nil }

        let token = String(name[match])
        let digits = token.dropFirst(2).prefix { $0.isNumber || $0 == "." || $0 == "," }
        let unit = token.dropFirst(2 + digits.count).lowercased()
        guard let value = Double(digits.replacingOccurrences(of: ",", with: ".")) else { return nil }

        // µm has no `realAngstromPerPixel` spelling; fold it here rather than
        // widening a Core conversion for a filename-parsing convenience.
        let angstrom: Double?
        if unit == "um" || unit == "µm" {
            angstrom = value * 10_000
        } else {
            angstrom = CalibrationUnitConversion.realAngstromPerPixel(value: value, units: unit)
        }
        guard let angstrom else { return nil }
        return (angstrom, "\(digits)\(unit)")
    }

    /// Two-part condition (`hasCurrentBraggVectors && resolvedACOMModel != nil`)
    /// gets a caption naming whichever half is actually missing, so a user who
    /// has already detected disks isn't told to redo a step they've finished.
    private var qScaleUnavailableReason: String {
        if !appState.hasCurrentBraggVectors {
            return "Detect disks and choose a phase model to calibrate Q from a known crystal."
        } else {
            return "Choose a phase model to calibrate Q from a known crystal."
        }
    }
}

/// "Compute Mean / Max", offered while the statistics do not exist yet.
///
/// Shared by every settings surface whose diffraction pane works from the live
/// CBED — Prepare and DPC. One view, so the condition cannot diverge between
/// them: the old app had one `ComputePatternStatisticsSection` for the same
/// reason. Once mean and max exist the pane's own Current | Mean | Max control
/// is the ONLY switcher.
///
/// Uses `InspectorAdaptiveButton`: a narrow inspector column truncates a
/// plain `Label`-based button's text mid-word ("Compute M…"), and the
/// adaptive button's icon-only fallback stays whole and legible, so DPC
/// gets the same fix Prepare does.
struct PatternStatisticsSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if appState.meanPattern == nil {
            InspectorSection("Pattern") {
                InspectorActionRow {
                    InspectorAdaptiveButton(
                        "Compute Mean / Max", systemImage: "sum",
                        help: "Compute Mean / Max — one pass over the cube; also computed by origin calibration."
                    ) {
                        PendingEdits.run { await appState.computeDPStatistics() }
                    }
                    .disabled(appState.isBusy)
                }
            }
        }
    }
}
