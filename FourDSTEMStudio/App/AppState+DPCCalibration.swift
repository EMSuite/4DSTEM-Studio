//
//  AppState+DPCCalibration.swift
//  What DPC and iDPC need from the calibration: mrad per detector pixel, the physical phase scale, and why it is refused. They read
//  `calibrationSession` and `gates`, not `dpc`; the DPC run and its display are in `AppState+DPC.swift`.
//

import DiffractoOrientation
import Foundation
import ShellLayout
import ShellMetal
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import CuboPhase
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    var dpcMilliradiansPerDetectorPixel: Float? {
        guard let qSize = calibrationSession.calibration.qPixelSize,
              qSize.isFinite, qSize > 0 else { return nil }
        if CalibrationUnitConversion.normalized(calibrationSession.calibration.qPixelUnits) == "mrad" {
            return Float(qSize)
        }
        guard let invAngstrom =
                CalibrationUnitConversion.reciprocalInvAngstromPerPixel(
                    value: qSize, units: calibrationSession.calibration.qPixelUnits
                ) else { return nil }
        guard let voltageKV = calibrationSession.acceleratingVoltage else { return nil }
        return DPC.milliradiansPerDetectorPixel(
            voltageKV: voltageKV, invAngstromPerPixel: invAngstrom
        )
    }

    /// Why physical iDPC specifically REFUSES the fitted origin, or nil.
    /// Distinct from "not yet calibrated" (missing origin, rotation or pixel
    /// sizes — the generic requirements note in the DPC controls): this is
    /// non-nil only when an origin fit EXISTS and the gate judges it
    /// non-quantitative, so the controls can say the true reason instead of
    /// listing requirements that are all met. // v2 S7
    /// Same JUDGEMENT as the gate (non-nil exactly when
    /// `gates.originQuantitativeRefusal` is), but with iDPC's own remedy:
    /// the Q-surface's "or enter the scale manually" cannot move this
    /// residual and so cannot bring physical iDPC back — a remedy that does
    /// nothing where it is printed (Gate B, 2026-08-25).
    var idpcOriginFitRefusal: String? {
        let calibration = calibrationSession.calibration
        return calibration.originFitJudgement.map {
            // Under a beam stop the remedy is the Friedel method or a manual origin, never a re-fit.
            if !calibration.originBeamStopIsAcceptable { return $0 + " " + calibration.beamStopRemedy(manualQ: false) }
            if calibration.originResidualIsAcceptable, !calibration.originFriedelResidualIsAcceptable {
                return $0 + " " + DSTEMCore.Calibration.friedelRunRemedy(manualQ: false)
            }
            if calibration.originResidualIsAcceptable, calibration.originWindowPullIsAcceptable, !calibration.originRegionReachIsAcceptable {
                return $0 + " Make the ROI larger and re-run Calibrate Origin."
            }
            // The window pull is a biased measurement, the same for every fit function and every re-run (2026-10-31).
            return calibration.originWindowPullIsAcceptable
                ? $0 + " Try another Origin fit (Constant / Plane / Parabola) and re-run Calibrate Origin."
                : $0 + " Changing the Origin fit function or re-running Calibrate Origin gives the same origins."
        }
    }

    var idpcPhysicalCalibration: IDPCPhysicalCalibration? {
        // A scale alone is insufficient: quantitative integration also needs
        // per-position descan correction and a detector field rotated into the
        // scan frame.
        guard calibrationSession.calibration.hasFittedOrigin, calibrationSession.calibration.hasRotation else { return nil }
        // The SAME gate Q calibration takes, asked through the same owner
        // (`SessionGates`, S7's seam). This call site used to derive the
        // policy from `hasFittedOrigin` alone, so an origin fit whose RMS
        // residual exceeded the probe radius — refused for a Q measurement —
        // was still admitted into "iDPC projected phase (rad)". A fit the
        // gate refuses renders qualitative iDPC instead, with the refusal
        // shown by the DPC controls (`idpcOriginFitRefusal`). // v2 S7
        guard gates.originQuantitativeRefusal(for: calibrationSession.calibration) == nil else {
            return nil
        }
        return DPC.physicalIDPCCalibration(
            realPixelSize: calibrationSession.calibration.rPixelSize,
            realPixelUnits: calibrationSession.calibration.rPixelUnits,
            reciprocalPixelSize: calibrationSession.calibration.qPixelSize,
            reciprocalPixelUnits: calibrationSession.calibration.qPixelUnits,
            voltageKV: calibrationSession.acceleratingVoltage
        )
    }
}
