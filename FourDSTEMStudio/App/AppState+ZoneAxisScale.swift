//
//  AppState+ZoneAxisScale.swift
//  Role: the Q pixel size from the spots of one crystal on a zone axis the user states (#517). "Calibrate from Selected Material"
//        reads ring radii alone, and on one [001] crystal {200} and {220} are the same rings at another scale; the net of spots
//        with its zone axis tells them apart or says that it can't. The estimator is DiffractoKit's
//        `LinearScale.estimateOnZoneAxis`; the crystal is the one Fit Distortion from Spots uses.
//

import Foundation
import DiffractoCore
import DiffractoGeometry
#if canImport(DSTEMCore)
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    /// Why the scale can't be measured from a zone axis now, or nil. The button's help, the action's refusal and the agent door
    /// say this one sentence.
    var zoneAxisScaleBlocker: String? {
        guard let descriptor, resultPresentation.braggVectors != nil else { return "Needs Detect All Disks first." }
        if diskDetectionSettingsAreStale { return "Detection settings changed: run Detect All Disks again first." }
        if let refusal = gates.reciprocalMetrologyRefusal(for: calibrationSession.calibration, descriptor: descriptor) { return refusal }
        if spotDistortionModel == nil {
            return acomSession.modelSelectionIssue
                ?? "Needs the crystal: add it in Phase mapping as the matrix, or choose it in Crystal Maps › Orientation."
        }
        let input = qCalibration.zoneAxisInput
        guard let axis = PhaseMappingSlot.parseZoneAxis(input.zoneAxis), axis != .zero else {
            return "State the zone axis, for example 0 0 1."
        }
        // The kit has no default for it, on purpose: a hidden inner ring changes the answer by √2 for a cubic [001] pattern.
        if input.hiddenRadiusPixels == nil {
            return "State the radius the beam stop, a mask or the central disk hides, in pixels; 0 when nothing is hidden."
        }
        return nil
    }

    /// Calibrate from Zone Axis: the scale is written with what decided it, or nothing is and the reason is said.
    func calibrateQFromZoneAxis() async {
        if let blocker = zoneAxisScaleBlocker {
            presentComputeFailure(SimpleError(blocker))
            return
        }
        let input = qCalibration.zoneAxisInput
        guard let descriptor, let raw = resultPresentation.braggVectors, let model = spotDistortionModel,
              let axis = PhaseMappingSlot.parseZoneAxis(input.zoneAxis), let hidden = input.hiddenRadiusPixels else { return }
        let calibrated = calibratedBraggVectors(raw, descriptor: descriptor)
        let point = calibrated.origin.point
        let origin = SIMD2<Double>(Double(point.x), Double(point.y))
        var peaks = calibrated.vectors.phaseScan
        let selected = selectedScan   // the selection can move while the fit runs
        if input.selectedPositionOnly {
            let position = selected.y * calibrated.vectors.scanWidth + selected.x
            guard peaks.indices.contains(position) else {
                presentComputeFailure(SimpleError("The selected scan position has no detected disks."))
                return
            }
            peaks = [peaks[position]]
        }
        // As in `calibrateQFromCrystal`: a scale this app measured is not an independent prior.
        let prior = calibrationSession.provenance.qScale == .measuredInApp ? nil : calibrationSession.calibration.qPixelSize.flatMap {
            CalibrationUnitConversion.reciprocalInvAngstromPerPixel(value: $0, units: calibrationSession.calibration.qPixelUnits)
        }
        let scan = Self.withoutDirectBeam(peaks, origin: origin,
                                          radius: max(1, Double(calibrationSession.calibration.probeRadius ?? 0) / 2))
        let structure = model.structure
        let zoneAxis = ZoneAxis(axis.x, axis.y, axis.z)
        let epoch = datasetSession.epoch
        let outcome = await Task.detached(priority: .userInitiated) { () -> Result<LatticeScaleEstimate, LatticeScaleError> in
            do throws(LatticeScaleError) {
                return .success(try LinearScale.estimateOnZoneAxis(
                    peaksPerPosition: scan, origin: origin, crystal: structure, zoneAxis: zoneAxis,
                    unobservedRadiusPixels: hidden, priorScale: prior))
            } catch {
                return .failure(error)
            }
        }.value
        guard epoch == datasetSession.epoch else { return }
        switch outcome {
        case .failure(let refusal):
            qCalibration.record(refusal: refusal.localizedDescription)
            presentComputeFailure(refusal)
        case .success(let estimate):
            qCalibration.record(onZoneAxis: estimate)
            // Said in the Q row whenever something else than the measured spots decided.
            acceptMeasuredQ(estimate.invAngstromPerPixel, caveat: estimate.decidedBy == LatticeScaleEvidence.measuredSpots ? nil : estimate.explanation)
            statusText = "Q calibration ✓  \(Num.fixed(estimate.invAngstromPerPixel, 6)) Å⁻¹/px from \(model.displayName) on \(zoneAxis)"
                + " · \(QCalibrationRun.zoneAxisText(estimate))"
            recordQCalibrationRun(details: [
                "method": "zone_axis",
                "crystal": model.displayName,
                "zone_axis": "\(zoneAxis)",
                "hidden_radius_px": String(hidden),
                "positions": input.selectedPositionOnly ? "x \(selected.x), y \(selected.y)" : "all",
                "decided_by": String(describing: estimate.decidedBy),
            ])
            rederiveDisplayedDPCForScaleChange()
        }
    }

    /// Each position's peaks without its direct beam: the peak nearest the origin, when it lies within `radius` (half the
    /// probe's, at least 1 px: two disks closer than that are not told apart). The estimator needs the crystal's spots alone; a beam peak a fraction of a pixel off the origin would count as
    /// the innermost of them (#568, DiffractoKit#294). A pattern without a beam peak there stays whole.
    nonisolated static func withoutDirectBeam(_ peaks: [[SIMD2<Double>]], origin: SIMD2<Double>, radius: Double) -> [[SIMD2<Double>]] {
        func distance(_ p: SIMD2<Double>) -> Double { hypot(p.x - origin.x, p.y - origin.y) }
        return peaks.map { pattern in
            guard let nearest = pattern.indices.min(by: { distance(pattern[$0]) < distance(pattern[$1]) }),
                  distance(pattern[nearest]) <= radius else { return pattern }
            var rest = pattern
            rest.remove(at: nearest)
            return rest
        }
    }

    /// The zone-axis fit while the scale in force is the one it measured, else nil (Prepare's row).
    var zoneAxisEstimateInForce: LatticeScaleEstimate? {
        guard let estimate = qCalibration.zoneAxisEstimate, calibrationSession.provenance.qScale == .measuredInApp,
              calibrationSession.calibration.qPixelSize == estimate.invAngstromPerPixel else { return nil }
        return estimate
    }

    /// The one place a scale measured in the app is written. `caveat`: what the Q row says beside it, or nil. An orientation map
    /// stays and reads stale, as after a typed Q (`setManualQPixelSize`).
    func acceptMeasuredQ(_ invAngstromPerPixel: Double, caveat: String?) {
        calibrationSession.calibration.qPixelSize = invAngstromPerPixel
        calibrationSession.calibration.qPixelUnits = "Å⁻¹"
        calibrationSession.provenance.qScale = .measuredInApp
        calibrationSession.provenance.qShellCaveat = caveat.map {
            CalibrationProvenance.QShellCaveat(pixelSize: invAngstromPerPixel, text: $0)
        }
        phaseContrast.parallaxPreprocess = nil
        phaseContrast.parallaxAlignment = nil
    }
}
