//
//  AppState+ManualCalibration.swift
//  Calibration values a person sets by hand (origin, Q and R scale, convergence angle, voltage), Clear Calibration, and Restore
//  Fitted Origin. Measured calibration is in `AppState+Calibration.swift`.
//

import Foundation
import ShellLayout
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    func clearSupersededFittedOrigin() {
        supersededFittedOrigin = nil
        calibrationSession.parkedRecordedOrigin = nil
        canRestoreFittedOrigin = false
    }

    /// The provenance of the origin a centre drag set aside — the fitted maps', else the
    /// file's recorded centre's — for the origin row's sentence.
    var setAsideOriginProvenance: OriginProvenance? {
        supersededFittedOrigin?.provenance ?? calibrationSession.parkedRecordedOrigin?.provenance
    }

    /// The ONE path that resets the calibration — activation, a cancelled load,
    /// Prepare's Clear Calibration; a reset spelled out elsewhere is the mistake
    /// this prevents (v2 S13). NOT `datasetSession.epoch` (the cube is unchanged) and not
    /// the strain/phase maps, which are left to rerun — but it DOES discard the
    /// orientation map, parallax and the ptychography reconstruction (whose Å
    /// sampling came from this calibration), and the confirmation dialog says so.
    func clearCalibration() {
        calibrationSession.clear()
        qCalibration.clear()
        spotDistortion.clear()
        clearSupersededFittedOrigin()
        phaseContrast.parallaxPreprocess = nil; phaseContrast.parallaxAlignment = nil
        phaseContrast.singleslicePtychography = nil
        // What is shown goes too: a computed parallax or ptychography image
        // keeps the Å sampling of the calibration being cleared (a saved one
        // shown from the sidecar is its file's record, and stays).
        if let shown = resultPresentation.product, shown.origin == .computed,
           shown.kind.hasPrefix("parallax_") || shown.kind.hasPrefix("ptychography_") {
            resultPresentation.replaceProduct(nil)
            resultPresentation.bumpResultVersion()
        }
        rederiveDisplayedDPCForScaleChange()   // its Q, R and rotation just went
        acomSession.invalidateResult()
    }

    /// Prepare's Clear Calibration: the reset, and a lineage node for each
    /// calibration kind the session had a node or a value of
    /// (`recordCalibrationClearedRuns`) — a value from the file or a sidecar has
    /// no node, and a product that used it must still read stale.
    /// Activation and a cancelled load call `clearCalibration()` alone: a new
    /// dataset's reset is not a change to this session's calibration.
    func clearCalibrationAndRecord() {
        let active = Set(replay.lineage.activeNodes().map(\.kind))
        let calibration = calibrationSession.calibration
        let present: Set<String> = [
            calibration.origin != nil || calibration.meanOrigin != nil ? "calibration_origin" : nil,
            calibration.ellipseA != nil ? "calibration_ellipse" : nil,
            calibration.qPixelSize != nil ? "calibration_q" : nil,
        ].reduce(into: []) { if let kind = $1 { $0.insert(kind) } }
        let held = Self.clearedCalibrationKinds.filter { active.contains($0) || present.contains($0) }
        clearCalibration()
        // The strain map stays, along the detector's axes again: its rotation just went, as for DPC (`clearCalibration`).
        if let shown = resultPresentation.product, shown.origin == .computed, shown.kind.hasPrefix("strain_") { applyStrainDisplay() }
        recordCalibrationClearedRuns(kinds: held)
    }

    /// Undo a manual center: reinstate the fitted maps it set aside (with their original
    /// provenance) and the file's recorded centre it parked, and recenter the aperture on
    /// them. Either may be absent — a file with only a recorded mean has no maps.
    func restoreFittedOrigin() {
        let superseded = supersededFittedOrigin
        let parked = calibrationSession.parkedRecordedOrigin
        guard superseded != nil || parked != nil else { return }
        clearSupersededFittedOrigin()
        // The manual centre (#348) lives in the recorded slot: it leaves with the undo, and a parked recorded centre takes its place.
        if calibrationSession.calibration.originProvenance == .manual {
            calibrationSession.calibration.recordedOriginX = nil
            calibrationSession.calibration.recordedOriginY = nil
        }
        if let superseded {
            calibrationSession.calibration.origin = superseded.maps
            calibrationSession.calibration.originProvenance = superseded.provenance
        }
        if let parked {
            calibrationSession.calibration.recordedOriginX = parked.x
            calibrationSession.calibration.recordedOriginY = parked.y
            if superseded == nil { calibrationSession.calibration.originProvenance = parked.provenance }
        }
        if let mean = calibrationSession.calibration.meanOrigin {
            aperture.centerX = mean.x
            aperture.centerY = mean.y
        } else if let parked {
            aperture.centerX = parked.x
            aperture.centerY = parked.y
        }
        measureProbeHalfMaximum()
        phaseContrast.parallaxPreprocess = nil
        phaseContrast.parallaxAlignment = nil
        let restored = superseded?.provenance ?? parked?.provenance
        statusText = "Fitted origin restored — \(restored?.displayName ?? "origin")"
        // The active origin node says "manual" (`recordOriginSetAsideRun`): it must stop, for a parked recorded centre too. That
        // one gets the run back that measured it, with what the app held against it; without such a run no fit is named.
        let concern = calibrationSession.provenance.restoredOriginConcern(for: calibrationSession.calibration)
        if superseded == nil, concern == .setByHand {
            recordOriginSetAsideRun()   // the parked centre came from a session where it was set by hand: the record keeps saying so
        } else {
            if superseded != nil { recordOriginRestoredRun(fit: superseded?.run) } else { recordOriginRun(parked?.run) }
        }
        scheduleLiveVirtualDetector()
    }

    /// A fit replaces a centre by hand: it leaves the recorded slot it lived in, so a later crop that drops the maps cannot bring it
    /// back as a recorded (measured) centre (#348 review).
    func clearManualCentre() {
        guard calibrationSession.calibration.originProvenance == .manual else { return }
        calibrationSession.calibration.recordedOriginX = nil
        calibrationSession.calibration.recordedOriginY = nil
    }

    /// Where to cut a window around the direct beam (the centre-of-mass field, the probe kernels): the reference origin, or, when
    /// nothing is measured, recorded or set by hand, the virtual detector, which a person puts on the beam. A window, not the
    /// calibration: the origin itself never follows the detector (#348).
    func beamPositionGuess(descriptor: DatasetDescriptor) -> (x: Float, y: Float) {
        let reference = calibrationSession.calibration.referenceOrigin(detectorQX: descriptor.qx, detectorQY: descriptor.qy)
        return reference.kind == .geometricMiddle ? (aperture.centerX, aperture.centerY) : reference.point
    }

    /// Prepare's "Use Detector Centre as Origin" (#348): the virtual detector's centre, where a person puts it on the direct beam.
    func useDetectorCentreAsOrigin() {
        setManualOrigin(x: aperture.centerX, y: aperture.centerY)
    }

    /// A beam centre set by hand (Prepare: the detector centre, or typed x and y in detector pixels). The fitted per-position maps
    /// and the file's recorded centre are set aside, not destroyed: Restore Fitted Origin returns them. The centre is kept in the
    /// recorded slot with provenance `.manual` (`Calibration.referenceOrigin` reads it as `.manualCentre`, which quantitative steps
    /// refuse as a measurement).
    func setManualOrigin(x: Float, y: Float) {
        guard x.isFinite, y.isFinite else { return }
        let calibration = calibrationSession.calibration
        if calibration.originProvenance == .manual, calibration.recordedMeanOrigin.map({ $0.x == x && $0.y == y }) == true { return }
        // A manual center supersedes fitted per-position maps. Retaining
        // those maps inside `calibration` would make export silently
        // ignore the manual value — so they move to the recoverable
        // superseded slot instead of being destroyed.
        if let displaced = calibration.origin {
            let fit = replay.lineage.activeNodes().first { $0.kind == "calibration_origin" }
            supersededFittedOrigin = (displaced, calibration.originProvenance, fit)
            canRestoreFittedOrigin = true
            statusText = "Manual origin — fitted origin set aside (Restore Fitted Origin in Calibration undoes this)"
        }
        calibrationSession.calibration.origin = nil
        // The file's (or session's) recorded centre is PARKED, not destroyed (owner, ADR 050 card A1): Restore returns it. A
        // previous manual centre is simply replaced.
        if calibration.originProvenance != .manual,
           let x0 = calibration.recordedOriginX, let y0 = calibration.recordedOriginY {
            let run = replay.lineage.activeNodes().last { $0.kind == "calibration_origin" }
            let loaded = SessionLineage.Frame(loadedView.specification)
            calibrationSession.parkedRecordedOrigin = .init(
                x: x0, y: y0, provenance: calibration.originProvenance,
                run: run.flatMap {
                    $0.parameters["method"] != "manual" && Self.originRun($0, isAtX: Double(x0), y: Double(y0), in: loaded) ? $0 : nil
                })
            canRestoreFittedOrigin = true
            if supersededFittedOrigin == nil {
                statusText = "Manual origin — the file's recorded center set aside (Restore Fitted Origin in Calibration undoes this)"
            }
        }
        calibrationSession.calibration.recordedOriginX = x
        calibrationSession.calibration.recordedOriginY = y
        calibrationSession.calibration.originProvenance = .manual
        measureProbeHalfMaximum()
        // With or without a fit to displace (#568): the session's record is what tells a reopen that this centre is no measurement.
        recordOriginSetAsideRun()
        phaseContrast.parallaxPreprocess = nil
        phaseContrast.parallaxAlignment = nil
        if !canRestoreFittedOrigin { statusText = String(format: "Manual origin set at x %.2f, y %.2f px", x, y) }
    }

    var manualQPixelUnits: String {
        CalibrationUnitConversion.canonicalEditableReciprocalUnit(
            calibrationSession.calibration.qPixelUnits
        ) ?? "nm⁻¹"
    }

    /// Do not place an imported `1 pixels/px` placeholder beside the manual
    /// physical-unit picker. Until the user supplies a physical unit/value,
    /// the action field is intentionally empty (it shows "Not set").
    var manualQPixelSize: Double? {
        guard CalibrationUnitConversion.canonicalEditableReciprocalUnit(
            calibrationSession.calibration.qPixelUnits
        ) != nil else { return nil }
        return calibrationSession.calibration.qPixelSize
    }

    var manualRPixelUnits: String {
        CalibrationUnitConversion.canonicalEditableRealUnit(
            calibrationSession.calibration.rPixelUnits
        ) ?? "nm"
    }

    var manualRPixelSize: Double? {
        guard CalibrationUnitConversion.canonicalEditableRealUnit(
            calibrationSession.calibration.rPixelUnits
        ) != nil else { return nil }
        return calibrationSession.calibration.rPixelSize
    }

    /// Only the manual Q/R fields call this (`CalibrationReadinessRow`), through
    /// `NumberEntryField`, whose `resolve` never commits the text a field shows
    /// for the value in effect — so a Return or blur on an untouched "0,1904"
    /// (restored from the session) does not arrive here, and no unchanged-value
    /// guard is needed (P1, 2026-10-04: it replaced a 5e-7 tolerance here).
    ///
    /// The orientation map stays, as the strain and phase maps do (D068): it
    /// reads stale. Its run consumed the Q node (`calibration_q`) and its
    /// signature carries the matching scale, so a typed or cleared Q changes
    /// one or both, and the export writes the scale the map was matched at
    /// (`lastRunSemantics`), not the one in force.
    func setManualQPixelSize(_ value: Double) {
        phaseContrast.parallaxPreprocess = nil
        phaseContrast.parallaxAlignment = nil
        if value.isFinite && value > 0 {
            calibrationSession.calibration.qPixelSize = value
            // A manual number is entered beside a physical-unit picker. If the
            // file only supplied `pixels`, replace that index placeholder with
            // the picker's visible default instead of retaining pixels/px.
            calibrationSession.calibration.qPixelUnits = manualQPixelUnits
            calibrationSession.provenance.qScale = .manual
            recordQCalibrationRun()   // lineage node (ADR 047)
        } else {
            calibrationSession.calibration.qPixelSize = nil
            calibrationSession.provenance.qScale = nil
        }
        rederiveDisplayedDPCForScaleChange()
    }

    func setManualQPixelUnits(_ units: String) {
        guard let canonical =
                CalibrationUnitConversion.canonicalEditableReciprocalUnit(units)
        else { return }
        // Same unit, however the file spelled it ("A^-1" from py4DSTEM files is Å⁻¹): CR1 item 3, CR2 item A.
        if CalibrationUnitConversion.canonicalEditableReciprocalUnit(calibrationSession.calibration.qPixelUnits) == canonical { return }
        phaseContrast.parallaxPreprocess = nil
        phaseContrast.parallaxAlignment = nil
        calibrationSession.calibration.qPixelUnits = canonical
        if calibrationSession.calibration.qPixelSize.map({ $0.isFinite && $0 > 0 }) == true {
            calibrationSession.provenance.qScale = .manual
            // A unit change is a scale change (nm⁻¹ → Å⁻¹ is 10× the Q every
            // phase-map tolerance reads); the lineage judges staleness by the
            // active `calibration_q` node, so it gets one here as the size
            // setter gives it (review 2026-09-30 row 2).
            recordQCalibrationRun()   // lineage node (ADR 047)
        }
        // The orientation map stays and reads stale (`setManualQPixelSize`).
        rederiveDisplayedDPCForScaleChange()
    }

    func setManualRPixelSize(_ value: Double) {
        let before = calibrationSession.calibration
        defer { resampleDisplayedProductForRChange(oldSize: before.rPixelSize, oldUnits: before.rPixelUnits) }
        phaseContrast.parallaxPreprocess = nil
        phaseContrast.parallaxAlignment = nil
        if value.isFinite && value > 0 {
            calibrationSession.calibration.rPixelSize = value
            calibrationSession.calibration.rPixelUnits = manualRPixelUnits
            calibrationSession.provenance.rScale = .manual
        } else {
            calibrationSession.calibration.rPixelSize = nil
            calibrationSession.provenance.rScale = nil
        }
        rederiveDisplayedDPCForScaleChange()   // physical iDPC integrates with R
    }

    func setManualRPixelUnits(_ units: String) {
        guard let canonical = CalibrationUnitConversion.canonicalEditableRealUnit(units)
        else { return }
        let before = calibrationSession.calibration
        defer { resampleDisplayedProductForRChange(oldSize: before.rPixelSize, oldUnits: before.rPixelUnits) }
        phaseContrast.parallaxPreprocess = nil
        phaseContrast.parallaxAlignment = nil
        calibrationSession.calibration.rPixelUnits = canonical
        if calibrationSession.calibration.rPixelSize.map({ $0.isFinite && $0 > 0 }) == true {
            calibrationSession.provenance.rScale = .manual
        }
        rederiveDisplayedDPCForScaleChange()
    }

    /// The convergence semi-angle typed in Prepare (#511), in mrad; a value that is not positive clears it. It feeds only the
    /// Origin & probe row's expected radius and the check of a typed radius, so nothing else is invalidated.
    func setConvergenceSemiAngle(_ value: Double) {
        calibrationSession.convergenceSemiAngleMrad = value.isFinite && value > 0 ? value : nil
    }

    func setManualAcceleratingVoltage(_ value: Double) {
        phaseContrast.parallaxPreprocess = nil
        phaseContrast.parallaxAlignment = nil
        let previous = calibrationSession.acceleratingVoltage
        calibrationSession.acceleratingVoltage = value.isFinite && value > 0 ? value : nil
        // The orientation plan is generated with this voltage's wavelength
        // (`generateOrientationPlan`: Ewald curvature of every template), so a
        // different voltage needs a new plan, not just a new match — and that
        // covers the mrad-scale case too (review 2026-09-30 row 5). A
        // same-value commit keeps both, as the Q/R fields do.
        if calibrationSession.acceleratingVoltage != previous {
            acomSession.invalidatePlan()
        }
        rederiveDisplayedDPCForScaleChange()
    }
}
