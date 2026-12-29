//
//  CalibrationReadinessRow.swift
//  Role: the one spelling of a calibration item's readiness-row body, shared
//        between `ExportSheet`'s `Form` and `PrepareSettings`'s `Section`s.
//        `appState`, the kind, the status, and the one string that differs
//        between the two hosts (`qScaleUnavailableReason`) are passed in
//        explicitly, so the function stays host-agnostic and both callers
//        keep their own `Form`/`Section` container unchanged.
//
//  `row`'s `LabeledContent` reads `.ready(.fitAnyway)` (and an origin whose fit a
//  dragged aperture centre set aside, `isWarning`) as a warning — both
//  hosts must agree on this, since two hand-copied versions once drifted and
//  let the same calibration show as a plain green success in one and a
//  warning in the other. It is built on `InspectorStatusRow`
//  (`UI/InspectorRows.swift`), the shared status-line component built for
//  this row's two failure modes (a detached, wrapping status word; a
//  mid-word wrap on the status itself): the status word alone, fixed,
//  trailing; kind name and detail leading, under the title.
//

import ShellControls
import ShellInspector
import ShellLayout
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

enum CalibrationReadinessRow {
    /// One calibration's full readiness row: the `LabeledContent` line (kind,
    /// ready/warning glyph, provenance, calibrated value), the R-scale
    /// filename-conflict note when present, and the row's action below it.
    /// `.ready(.fitAnyway)` reads as a warning (orange, not green) — the
    /// value is used the same as any other ready value, but the assertion
    /// behind it is the user's, not the fit's. Built on `InspectorStatusRow`:
    /// the state's colour on the symbol, the calibrated value as a wrapping
    /// caption under the title.
    @ViewBuilder
    static func row(
        _ item: CalibrationReadinessItem,
        appState: AppState,
        rScaleFilenameConflict: String?,
        qScaleUnavailableReason: String,
        inPrepare: Bool = false
    ) -> some View {
        // The symbol carries the state's colour (the status word is plain
        // secondary text): a "fit anyway" result is ready but caveated, so
        // it gets the warning triangle, never the green check.
        let isWarning = Self.isWarning(item, canRestoreFittedOrigin: appState.canRestoreFittedOrigin)
        let symbol = !item.status.isReady ? "exclamationmark.circle.fill"
            : isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
        let tint: Color = item.status.isReady && !isWarning ? .green : .orange
        // `item.detail` (the calibrated value and its units — the scientific
        // content of the row) is on screen unconditionally, wrapping never
        // truncating (S22d: the tail is the caveat) — `InspectorStatusRow`'s
        // `detail` parameter wraps by construction, being ordinary `Text`.
        let setAsideOrigin = item.kind == .originProbe && appState.canRestoreFittedOrigin
        InspectorStatusRow(
            title: item.kind.rawValue,
            systemImage: symbol,
            tint: tint,
            detail: Self.keepingUnitsWithNumbers(setAsideOrigin
                ? item.detail + "\n" + originReplacedDetail(displaced: appState.setAsideOriginProvenance)
                : item.detail),
            status: item.status.displayName,
            hint: item.kind.unlockSummary   // on the status element: VoiceOver does not read a `.contain` parent's hint from its child
        )
        // `unlockSummary` says what this calibration *enables*: on hover and
        // in the accessibility description, not permanently under six rows.
        .help("\(item.detail)\n\n\(item.kind.unlockSummary)")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calibration.item.\(item.kind.id)")

        // The row's own warning and controls indent to its title, so they
        // read as this row's, not the section's.
        VStack(alignment: .leading, spacing: LayoutPolicy.inspectorRowSpacing) {
            // Outside the `!isReady` branch: an imported R scale that disagrees
            // with the filename is *ready*, and exactly the case worth a warning.
            if item.kind == .rScale, let conflict = rScaleFilenameConflict {
                Label {
                    Text(conflict)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .font(.caption)
                .accessibilityIdentifier("calibration.rScale.filenameConflict")
            }
            // The fit a dragged centre set aside comes back from here — the
            // row that says it is gone — not from a collapsed disclosure.
            if setAsideOrigin {
                InspectorActionRow {
                    Button {
                        appState.restoreFittedOrigin()
                    } label: {
                        Label("Restore Fitted Origin", systemImage: "arrow.uturn.backward.circle")
                    }
                    .disabled(appState.isBusy)
                    .accessibilityIdentifier("calibration.action.restoreFittedOrigin")
                    .help("Reinstates the origin the manual centre set aside — the fitted per-position maps and the file's recorded center — and recenters the aperture on it.")
                }
                // The centre by hand stays editable while it is in force (#348).
                if inPrepare { manualOriginFields(appState: appState) }
            }
            // The radius the beam's own profile gives, where the one in force disagrees (#611). Here and not in `action`, which a
            // row with a set-aside origin does not carry.
            if inPrepare, item.kind == .originProbe, let radius = CalibrationReadinessReport.probeRadiusOffer(
                calibration: appState.calibrationSession.calibration, provenance: appState.calibrationSession.provenance
            ) {
                InspectorActionRow {
                    InspectorAdaptiveButton(
                        "Use \(CalibrationUnitConversion.displayNumber(Double(radius), digits: 3)) px", systemImage: "circle.dashed",
                        help: "Takes the beam's radius at half maximum as the probe radius, as if you had typed it, and rebuilds a "
                            + "synthetic kernel already built. The origin must lie in the beam's middle for it. In Bragg Disks the "
                            + "circles on the detected disks show whether a radius fits."
                    ) {
                        PendingEdits.run { await appState.useProbeRadius(radius) }
                    }
                    .disabled(appState.isBusy)
                    .accessibilityIdentifier("calibration.action.useProbeHalfMaximum")
                }
            }
            // Prepare only: the same view's Info tab says why the saved
            // calibration was not carried (Info is far down; the row is here).
            if inPrepare, let note = CalibrationCarryNotes.rowNote(
                kind: item.kind, invalidated: appState.loadedView.invalidatedCalibration
            ) {
                InspectorWarning(note)
                    .accessibilityIdentifier("calibration.notCarried.\(item.kind.id)")
            }
            if showsAction(
                kind: item.kind, status: item.status,
                canRestoreFittedOrigin: appState.canRestoreFittedOrigin,
                offersRemeasure: inPrepare
            ) {
                action(
                    appState: appState, kind: item.kind, status: item.status,
                    qScaleUnavailableReason: qScaleUnavailableReason, inPrepare: inPrepare
                )
            }
        }
        .padding(.leading, InspectorStatusRow.childIndent)
    }

    /// A ready value that carries a caveat: the ellipse fitted anyway (the
    /// assertion behind it is the user's), and an origin that a dragged aperture
    /// centre put in place of a fit (owner decision 1, 2026-09-30 night) — its
    /// status reads "Mixed" or "Manual", which no reader takes for a loss.
    /// Warned only while the fit is parked (`canRestoreFittedOrigin`): a manual
    /// centre with nothing set aside destroyed nothing, and is not orange.
    static func isWarning(_ item: CalibrationReadinessItem, canRestoreFittedOrigin: Bool) -> Bool {
        if item.status == .ready(.fitAnyway) { return true }
        if item.flag != nil { return true }   // #511: a flagged centre of mass is a caveat on a value that may read ready
        return item.kind == .originProbe && item.status.isReady && canRestoreFittedOrigin
    }

    /// The sentence the origin row adds while its origin is set aside. A file's own
    /// origin (its fitted maps or its recorded mean) is called the file's, which Restore
    /// returns whole (owner, ADR 050 card A1 — the drag parks the recorded centre too);
    /// anything else is the fitted origin.
    static func originReplacedDetail(displaced: OriginProvenance?) -> String {
        switch displaced {
        case .fileMean, .fileMaps:
            return "A manual centre replaced the file's origin."
        default:
            return "A manual centre replaced the fitted origin."
        }
    }

    /// A number and its `px` stay on one line: the origin detail wrapped with "px" alone on
    /// the last line (drive 3). A no-break space between the digit and the unit, display only.
    static func keepingUnitsWithNumbers(_ text: String) -> String {
        text.replacingOccurrences(of: #"(\d) px\b"#, with: "$1\u{00A0}px", options: .regularExpression)
    }

    /// The origin row's action verb, the toolbar's own words: a first calibration, or a re-calibration once an
    /// origin exists (the same action either way).
    static func originActionTitle(status: CalibrationReadinessStatus) -> String {
        status.isReady ? "Re-calibrate Origin" : "Calibrate Origin"
    }

    /// Whether the row carries its action. A row that is not ready always does;
    /// the scale rows keep their manual editor; and Prepare (not the export
    /// sheet) keeps a re-measure on a ready origin — unless "Restore Fitted
    /// Origin" is the row's action, which is what the reader needs then.
    static func showsAction(
        kind: CalibrationReadinessKind, status: CalibrationReadinessStatus,
        canRestoreFittedOrigin: Bool, offersRemeasure: Bool
    ) -> Bool {
        if !status.isReady { return true }
        if PrepareSettings.shouldShowManualScaleEditor(for: kind, status: status) { return true }
        return kind == .originProbe && offersRemeasure && !canRestoreFittedOrigin
    }

    @ViewBuilder
    static func action(
        appState: AppState,
        kind: CalibrationReadinessKind,
        status: CalibrationReadinessStatus,
        qScaleUnavailableReason: String,
        inPrepare: Bool = false
    ) -> some View {
        switch kind {
        case .originProbe:
            // A flagged centre of mass (#511): the spot pattern's route, one click from the row that flags it.
            if CalibrationReadinessReport.originIsFlagged(calibration: appState.calibrationSession.calibration,
                                                          provenance: appState.calibrationSession.provenance) {
                InspectorActionRow {
                    Button("Origin from Bragg Peaks") {
                        PendingEdits.run { await appState.originFromBraggPeaksInOneStep() }
                    }
                    .disabled(appState.isBusy)
                    .accessibilityIdentifier("calibration.action.originFromBraggPeaks")
                    .help("Detects all disks (when no current detection exists), then follows the direct beam among them, as "
                          + "py4DSTEM measure_origin and fit_origin: the origin a spot pattern needs.")
                }
            }
            InspectorActionRow {
                Button(originActionTitle(status: status)) {
                    PendingEdits.run { await appState.calibrateOrigin() }
                }
                .disabled(appState.isBusy)
                .accessibilityIdentifier("calibration.action.originProbe")
                // A centre by hand is set here on purpose (#348): placing a virtual detector no longer moves the origin.
                Button("Use Detector Centre as Origin") {
                    appState.useDetectorCentreAsOrigin()
                }
                .disabled(appState.isBusy || !appState.hasDataset)
                .accessibilityIdentifier("calibration.action.originFromDetector")
                .help("Sets the origin to the virtual detector's centre: put the detector on the direct beam first. A centre by hand is "
                      + "not a measurement; quantitative steps still ask for Calibrate Origin.")
            }
            manualOriginFields(appState: appState)
        case .ellipse:
            InspectorActionRow {
                Button("Fit Detector Ellipse") {
                    PendingEdits.run { await appState.calibrateEllipse() }
                }
                .disabled(appState.isBusy)
                .accessibilityIdentifier("calibration.action.ellipse")
            }
        case .rotation:
            InspectorActionRow {
                Button("Measure R–Q Rotation") {
                    PendingEdits.run { await appState.calibrateRotation() }
                }
                .disabled(appState.isBusy)
                .accessibilityIdentifier("calibration.action.rotation")
            }
        case .qScale:
            if appState.hasCurrentBraggVectors, let model = appState.resolvedACOMModel {
                InspectorActionRow {
                    Button("Calibrate from Selected Material") {
                        PendingEdits.run { await appState.calibrateQFromCrystal() }
                    }
                    .disabled(appState.isBusy)
                    .accessibilityIdentifier("calibration.action.qCrystal")
                    .tooltip("Selected ACOM phase model: \(model.displayName)",
                             hint: "Calibrates the Q scale from \(model.displayName)")
                }
                manualScale(
                    name: "Q pixel size",
                    value: appState.manualQPixelSize,
                    units: appState.manualQPixelUnits,
                    unitOptions: CalibrationUnitConversion.editableReciprocalUnits,
                    identifier: "calibration.action.qManual",
                    help: PrepareSettings.manualScaleHelp(status: status, otherwise: "Or enter the reciprocal pixel size by hand."),
                    status: status,
                    onChange: appState.setManualQPixelSize,
                    onUnitChange: appState.setManualQPixelUnits
                )
            } else {
                // Why the crystal route is unavailable is guidance about a
                // path you cannot take yet: on hover and in the hint.
                manualScale(
                    name: "Q pixel size",
                    value: appState.manualQPixelSize,
                    units: appState.manualQPixelUnits,
                    unitOptions: CalibrationUnitConversion.editableReciprocalUnits,
                    identifier: "calibration.action.qManual",
                    help: PrepareSettings.manualScaleHelp(status: status, otherwise: qScaleUnavailableReason),
                    status: status,
                    onChange: appState.setManualQPixelSize,
                    onUnitChange: appState.setManualQPixelUnits
                )
            }
            // Its crystal is Phase mapping's matrix or the Orientation task's, so it doesn't hang on the button above.
            if inPrepare, appState.hasCurrentBraggVectors { zoneAxisScaleFields(appState: appState) }
        case .rScale:
            // R scale is the one calibration with no measurement path in the
            // app; the field is the only control offered, and the sentence
            // is on hover.
            manualScale(
                name: "R pixel size",
                value: appState.manualRPixelSize,
                units: appState.manualRPixelUnits,
                unitOptions: CalibrationUnitConversion.editableRealUnits,
                identifier: "calibration.action.rManual",
                help: PrepareSettings.manualScaleHelp(status: status, otherwise: "R pixel scale cannot be measured from the data — enter it from the acquisition parameters."),
                status: status,
                onChange: appState.setManualRPixelSize,
                onUnitChange: appState.setManualRPixelUnits
            )
        }
    }

    /// The Q scale from one crystal's spots on a stated zone axis (#517).
    @ViewBuilder
    static func zoneAxisScaleFields(appState: AppState) -> some View {
        let run = appState.qCalibration
        let blocker = appState.zoneAxisScaleBlocker
        DisclosureGroup("From a Zone Axis") {
            InspectorRow("Zone axis") {
                TextField("Zone axis", text: Binding(get: { run.zoneAxisInput.zoneAxis }, set: { run.zoneAxisInput.zoneAxis = $0 }),
                          prompt: Text("u v w"))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .labelsHidden()
                    .accessibilityIdentifier("calibration.zoneAxisScale.axis")
            }
            .help("The axis of the crystal the beam runs along.")
            InspectorRow("Hidden radius") {
                OptionalNumericField(title: "Hidden radius", value: run.zoneAxisInput.hiddenRadiusPixels,
                                     format: .number.precision(.fractionLength(0...1)), unit: "px") { run.zoneAxisInput.hiddenRadiusPixels = max(0, $0) }
                    .labelsHidden()
                    .accessibilityIdentifier("calibration.zoneAxisScale.hiddenRadius")
            }
            .help("Around the centre, the radius in which a beam stop, a mask or the central disk hides spots; 0 when nothing is hidden. "
                  + "A hidden inner ring can make the scale √2 wrong.")
            InspectorRow("Positions") {
                Picker("Positions", selection: Binding(get: { run.zoneAxisInput.selectedPositionOnly },
                                                       set: { run.zoneAxisInput.selectedPositionOnly = $0 })) {
                    Text("Whole scan").tag(false)
                    Text("Selected position").tag(true)
                }
                .labelsHidden()
                .accessibilityIdentifier("calibration.zoneAxisScale.positions")
            }
            .help("The disks must come from one crystal in one orientation. Take the selected position when the scan holds more.")
            InspectorActionRow {
                Button("Calibrate from Zone Axis") {
                    PendingEdits.run { await appState.calibrateQFromZoneAxis() }
                }
                .disabled(appState.isBusy || blocker != nil)
                .accessibilityIdentifier("calibration.zoneAxisScale.run")
            }
            if let blocker, !appState.isBusy { InspectorNote(blocker) }
        }
    }

    /// Typed origin, x (column) and y (row) in detector pixels (#348). The fields show the manual centre in force, empty otherwise;
    /// committing one keeps the other at the current origin.
    @ViewBuilder
    static func manualOriginFields(appState: AppState) -> some View {
        let calibration = appState.calibrationSession.calibration
        let manual = calibration.originProvenance == .manual ? calibration.recordedMeanOrigin : nil
        let current: (x: Float, y: Float)? = appState.descriptor.map {
            calibration.referenceOrigin(detectorQX: $0.qx, detectorQY: $0.qy).point
        }
        DisclosureGroup("Set by Hand") {
            InspectorRow("Origin x") {
                OptionalNumericField(title: "Origin x", value: manual.map { Double($0.x) },
                                     format: .number.precision(.fractionLength(0...2)), unit: "px") { x in
                    appState.setManualOrigin(x: Float(x), y: manual?.y ?? current?.y ?? Float(x))
                }
                .labelsHidden()
                .accessibilityIdentifier("calibration.manualOrigin.x")
            }
            .help("The beam centre's column on the detector, in pixels.")
            InspectorRow("Origin y") {
                OptionalNumericField(title: "Origin y", value: manual.map { Double($0.y) },
                                     format: .number.precision(.fractionLength(0...2)), unit: "px") { y in
                    appState.setManualOrigin(x: manual?.x ?? current?.x ?? Float(y), y: Float(y))
                }
                .labelsHidden()
                .accessibilityIdentifier("calibration.manualOrigin.y")
            }
            .help("The beam centre's row on the detector, in pixels.")
        }
        .disabled(appState.isBusy || !appState.hasDataset)
        .accessibilityIdentifier("calibration.manualOrigin")
    }

    /// The manual scale as two rows — the value, then its unit per pixel —
    /// because value, unit menu and suffix together do not fit the column's
    /// minimum width.
    @ViewBuilder
    static func manualScale(
        name: String,
        value: Double?, units: String, unitOptions: [String], identifier: String,
        help: String,
        status: CalibrationReadinessStatus,
        onChange: @escaping (Double) -> Void,
        onUnitChange: @escaping (String) -> Void
    ) -> some View {
        // A scale that is already in force (the file's, a restored session's) shows its value in the row above; the
        // editor sits behind "Override" so the one visible source is the one in use, and typing there is a knowing
        // act (design review 2026-10-21: "From file" beside an always-editable Manual field). A missing or manual
        // value shows the editor open, as before.
        if needsOverrideDisclosure(status: status) {
            DisclosureGroup("Override") {
                manualScaleFields(name: name, value: value, units: units, unitOptions: unitOptions,
                                  identifier: identifier, help: help, onChange: onChange, onUnitChange: onUnitChange)
            }
            .accessibilityIdentifier(identifier + ".override")
        } else {
            manualScaleFields(name: name, value: value, units: units, unitOptions: unitOptions,
                              identifier: identifier, help: help, onChange: onChange, onUnitChange: onUnitChange)
        }
    }

    /// Whether the manual editor hides behind "Override": a ready value that is not the person's own.
    static func needsOverrideDisclosure(status: CalibrationReadinessStatus) -> Bool {
        guard case .ready(let provenance) = status else { return false }
        return provenance != .manual
    }

    @ViewBuilder
    private static func manualScaleFields(
        name: String,
        value: Double?, units: String, unitOptions: [String], identifier: String,
        help: String,
        onChange: @escaping (Double) -> Void,
        onUnitChange: @escaping (String) -> Void
    ) -> some View {
        // `InspectorRow`s, so both labels sit in the kit's label column like
        // every other row in the card, not flush left as they did before.
        InspectorRow("Manual") {
            OptionalNumericField(
                title: name,   // Q or R: the visible row title ("Manual") does not say which
                value: value,
                format: .number.precision(.fractionLength(0...6)),
                onCommit: onChange
            )
            .labelsHidden()
            .accessibilityIdentifier(identifier)
        }
        .help(help)
        .accessibilityHint(help)
        InspectorRow("Unit per pixel") {
            Picker("\(name) unit per pixel", selection: Binding(get: { units }, set: { onUnitChange($0) })) {
                ForEach(unitOptions, id: \.self) { unit in
                    Text(unit).tag(unit)
                }
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier(identifier + ".units")
        }
    }
}

/// The one line that says a saved calibration was not carried into this view,
/// where the reader is (Prepare) rather than only at the foot of the Info tab.
/// The full reason stays in Info › "Not carried into this view".
enum CalibrationCarryNotes {
    /// The whole saved session calibration was refused for this view.
    static func sessionCalibrationRefused(_ invalidated: [CalibrationInvalidation]) -> Bool {
        invalidated.contains { $0.field == .sessionCalibration }
    }

    /// One line under the Calibration section's rows, or nil.
    static func sectionNote(invalidated: [CalibrationInvalidation]) -> String? {
        sessionCalibrationRefused(invalidated)
            ? "Saved calibration not applied to this view — see Info › Not carried into this view"
            : nil
    }

    /// One line under a row, or nil. Only the origin row has one; a refused
    /// session calibration is said once for the section, not per row.
    static func rowNote(kind: CalibrationReadinessKind, invalidated: [CalibrationInvalidation]) -> String? {
        guard kind == .originProbe, !sessionCalibrationRefused(invalidated),
              invalidated.contains(where: { $0.field == .origin }) else { return nil }
        return "Saved origin not applied in full here — see Info › Not carried into this view"
    }
}
