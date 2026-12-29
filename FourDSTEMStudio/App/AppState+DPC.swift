//
//  AppState+DPC.swift
//  The DPC orchestration — the CoM-field run, the 180° rotation flip, and
//  the one display-derivation site every DPC mode publishes through.
//  `dpcDisplay` lives on `Session/DPCProduct.swift`, read here as
//  `dpc.dpcDisplay`; `dpcMilliradiansPerDetectorPixel` stays on AppState
//  (`AppState+DPCCalibration.swift`). `comField` is a plain `var` (not `private`) so
//  this extension can read/write it — an extension in a different file
//  cannot see a `private` stored property declared in AppState.swift.
//

import Foundation
import ShellMetal
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import CuboPhase
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    // MARK: - DPC

    /// Measure the CoM field (against calibrated origins) and cache it, then
    /// render the selected DPC view. The field is cached so switching between
    /// magnitude / angle / color-wheel / iDPC is instant (no GPU re-run).
    /// Returns the typed run verdict — see `runVirtualDetector`'s note.
    ///
    /// `about`: the point the shifts are measured from where no fitted origin is in force, in detector pixels of the loaded view.
    /// Nil is the one in force; a replay gives the recorded one.
    @discardableResult
    func runDPC(about recordedPoint: DPCReference.Point? = nil, replaying: Bool = false) async -> AnalysisRunOutcome {
        guard let descriptor else { return .failed("No dataset is loaded") }
        let cancellation = beginCancellableOperation(
            "DPC", status: "Computing DPC (center of mass)…",
            totalUnits: descriptor.rx * descriptor.ry
        )
        defer { finishCancellableOperation(cancellation) }

        do {
            let epoch = datasetSession.epoch
            // The origin this run subtracts, before anything can change it.
            let reference = recordedPoint.map(DPCReference.point) ?? dpcReferenceInForce(descriptor: descriptor)
            let originReasons = dpcOriginReasons(reference)
            let field = try await computeCoMField(about: reference.point, cancellation: cancellation)
            guard epoch == datasetSession.epoch else { return .failed("The dataset changed during the run") }
            if cancellation.isCancelled {
                statusText = "DPC cancelled"
                return .cancelled
            }
            // A nil field here is not a publish: `computeCoMField` bails to
            // nil when the cube is gone. The first version ran the success
            // block anyway — "DPC ✓" over nothing, and a phantom recipe step
            // (Gate A finding A6).
            guard let field else {
                statusText = "DPC could not run — no data is loaded"
                return .failed("DPC could not run — no data is loaded")
            }
            comField = field
            dpc.originReasons = originReasons
            dpc.reference = reference
            replay.forgetProducedStep(kind: "dpc")   // the field of the run before is gone, whatever comes of the display below
            // A failed display derivation (an iDPC integration refusal) must
            // not be papered over with "DPC ✓", must not become a recipe
            // step, and must not report `.published` over a blank pane —
            // Gate B refuted the first version on all three.
            // `presentComputeFailure` inside the derivation already put the
            // reason in the durable log; withholding the ✓ line keeps it on
            // the status bar too.
            if let displayFailure = applyDPCDisplay() {
                return .failed(displayFailure)
            }
            statusText = "DPC ✓  (\(dpc.dpcDisplay.rawValue), \(reference.phrase))"
            // Recipe step: which origin the field was measured about and, without fitted ones, the point. Not the aperture: its
            // radii take no part (recording values the computation never used is false precision, Gate B-lite F2).
            recordReplayStep(kind: "dpc", parameters: reference.replayParameters, replaying: replaying, stampsDisplayedProduct: true)
            return .published
        } catch {
            if cancellation.isCancelled {
                statusText = "DPC cancelled"
                return .cancelled
            }
            presentComputeFailure(error)
            return .failed(error.localizedDescription)
        }
    }

    /// An R–Q rotation and transpose typed in Prepare or through the door's set_calibration (#275), in py4DSTEM's convention
    /// (`QR_rotation` degrees, `QR_flip`). The decision is `CalibrationSession.applyManualRotation`; this re-derives what the
    /// rotation feeds, as Flip 180° does, and reports either way.
    func applyManualRotation(py4DSTEMDegrees: Double, transpose: Bool) {
        if let refusal = calibrationSession.applyManualRotation(py4DSTEMDegrees: py4DSTEMDegrees, transpose: transpose) {
            presentComputeFailure(SimpleError(refusal))
            return
        }
        guard let rotation = calibrationSession.calibration.rotationRad else { return }
        rotationChangedByHand(status: "Rotation set by hand · θ = " + RQRotationConvention.displayText(fromApp: rotation)
            + (transpose ? ", detector transposed" : ""))
    }

    /// Flip the calibrated R–Q rotation by 180° — the curl/divergence solver
    /// is blind to this (flipping both CoM components leaves both invariant),
    /// so inverted iDPC contrast is fixed here, by hand.
    func flipRotation180() {
        guard var rotation = calibrationSession.calibration.rotationRad else { return }
        rotation += .pi
        if rotation > .pi { rotation -= 2 * .pi }
        calibrationSession.calibration.rotationRad = rotation
        calibrationSession.provenance.rotation = .manual
        // The strain tensor is mathematically invariant under a 180° flip
        // (ε' = (−I)·ε·(−I)ᵀ = ε), but the displayed frame label shows the
        // angle, so the display re-derives on the same one rule.
        rotationChangedByHand(status: "Rotation flipped → θ = " + RQRotationConvention.displayText(fromApp: rotation))
    }

    /// After a rotation set by hand (Flip 180°, a typed angle): parallax built in the old frame is dropped, and strain and DPC
    /// re-derive. Same rule as `calibrateRotation`: the rotation stands either way, but a refused re-derivation keeps its own
    /// message on the status bar.
    private func rotationChangedByHand(status: String) {
        phaseContrast.parallaxPreprocess = nil
        phaseContrast.parallaxAlignment = nil
        applyStrainDisplay()
        if applyDPCDisplay() == nil {
            statusText = status
        }
    }

    /// Derive the displayed image from the cached CoM field per `dpcDisplay`.
    /// The calibrated R–Q rotation/transpose is applied first so the field is
    /// in the scan frame. Cheap enough (scan-sized) to run on the main actor.
    /// Returns the failure reason when the derivation could not produce an
    /// image (today: an iDPC integration refusal), nil on success — so a
    /// caller that writes its own "✓" status line can withhold it. Reporting
    /// this failure only through `presentComputeFailure` let `runDPC`
    /// overwrite it with "DPC ✓", record a recipe step, and return
    /// `.published` over a blank pane — both found by Gate B.
    /// A scale the displayed DPC product derives from at display time (Q and
    /// voltage for mrad, Q for physical iDPC) changed: re-derive it, as a
    /// rotation change does, so the old scale never stays on screen under a
    /// current badge. Only while a DPC product computed here is the one shown
    /// (a saved map from the sidecar is its file's record, never overwritten).
    func rederiveDisplayedDPCForScaleChange() {
        guard let product = resultPresentation.product, product.origin == .computed,
              product.kind.hasPrefix("dpc_") || product.kind.hasPrefix("idpc_") else { return }
        _ = applyDPCDisplay()
    }

    @discardableResult
    /// The one publish site for every DPC display mode: pixels and label
    /// chosen together.
    func applyDPCDisplay() -> String? {
        guard var com = comField, let d = descriptor, navigation.analysisMode == .dpc else { return nil }
        if let rotation = calibrationSession.calibration.rotationRad {
            com = DPC.applyRotation(com: com, width: d.rx, height: d.ry, rotationRad: rotation,
                                    transpose: calibrationSession.calibration.transposeQR ?? false)
        }
        let payload: ProductPayload
        let kind: String, name: String, units: String
        switch dpc.dpcDisplay {
        case .magnitude:
            resultPresentation.resultColormap = .viridis
            payload = .scalar(DPC.magnitudeImage(com: com, width: d.rx, height: d.ry))
            (kind, name, units) = ("dpc_magnitude", "DPC magnitude", "detector_px")
        case .magnitudeMrad:
            resultPresentation.resultColormap = .viridis
            if let scale = dpcMilliradiansPerDetectorPixel {
                payload = .scalar(DPC.physicalMagnitudeImage(
                    com: com, width: d.rx, height: d.ry, milliradiansPerPixel: scale))
                (kind, name, units) = ("dpc_magnitude_mrad", "DPC magnitude (mrad)", "mrad")
            } else {
                payload = .scalar(DPC.magnitudeImage(com: com, width: d.rx, height: d.ry))
                (kind, name, units) = ("dpc_magnitude", "DPC magnitude", "detector_px")
            }
        case .angle:
            resultPresentation.resultColormap = .viridis
            payload = .scalar(DPC.angleImage(com: com, width: d.rx, height: d.ry))
            (kind, name, units) = ("dpc_angle", "DPC angle", "rad")
        case .colorWheel:
            resultPresentation.resultColormap = .viridis
            payload = .rgba(DPC.colorWheelRGBA(com: com, width: d.rx, height: d.ry))
            (kind, name, units) = ("dpc_color", "DPC color wheel", "rgba")
        case .idpc:
            resultPresentation.resultColormap = .rdbu
            // `integrateIDPC` throws instead of returning a zero image: a
            // failed integration must leave NO image on screen — neither a
            // fabricated flat map nor the previous display's pixels under an
            // iDPC label — and must say why.
            do {
                if let physical = idpcPhysicalCalibration {
                    payload = .scalar(try DPC.integratePhysicalIDPC(
                        com: com, width: d.rx, height: d.ry,
                        calibration: physical, boundary: .zeroPadded(factor: 2)))
                    (kind, name, units) = ("idpc_phase", "iDPC projected phase", "rad")
                } else {
                    payload = .scalar(try DPC.integrateIDPC(
                        com: com, width: d.rx, height: d.ry,
                        boundary: .zeroPadded(factor: 2)))
                    (kind, name, units) = ("idpc_qualitative", "iDPC (qualitative)", "detector_px_scan_px")
                }
            } catch {
                resultPresentation.replaceProduct(nil)
                resultPresentation.bumpResultVersion()
                presentComputeFailure(error)
                return error.localizedDescription
            }
        }
        // Review b3: the vector-derived products name their frame on every
        // carrier, as strain does (`strainFrameProvenance`). iDPC is not
        // listed in the finding and keeps its own provenance.
        let frameKeys = kind == "idpc_phase" || kind == "idpc_qualitative" ? [:] : dpcFrameProvenance
        // The point too, on iDPC as well: a field about another point integrates to another slope (#626).
        let pointKeys = dpc.reference?.productProvenance ?? [:]
        let own = scalarPersistenceMetadata(for: .dpc)   // its own keys, whatever the current mode
        publishProduct(kind: kind, displayName: name, valueUnits: units, payload: payload,
                       sampling: ProductSampling(row: own.row, column: own.column, units: own.units),
                       extraProvenance: own.provenance.merging(frameKeys) { _, frame in frame }.merging(pointKeys) { _, point in point },
                       ownProvenanceOnly: true)
        return nil
    }

    /// What keeps DPC measured against the origin in force from being quantitative (#414). It needs the per-position fit, as
    /// physical iDPC does: a single centre leaves the descan in the values.
    private func dpcOriginReasons(_ reference: DPCReference) -> [String] {
        let calibration = calibrationSession.calibration
        guard reference == .fittedOrigins else {
            return ["No fitted origin was subtracted, so descan is still in the values, \(reference.phrase). "
                + "Run Calibrate Origin in Prepare, then run DPC again."]
        }
        return gates.originReasons(kind: .fittedMaps, calibration: calibration, provenance: calibrationSession.provenance)
    }

    /// Without a measured, recorded or typed centre DPC is measured about the virtual detector's, a control that a replay and a
    /// rewind put back.
    var dpcPointIsTheDetectorsCentre: Bool {
        let calibration = calibrationSession.calibration
        return !calibration.hasFittedOrigin && calibration.meanOrigin == nil && calibration.recordedMeanOrigin == nil
    }

    /// What DPC would be measured about now: the fitted origins, or one point for every position (`beamPositionGuess`: the centre
    /// that was measured, recorded or typed, else the virtual detector's).
    func dpcReferenceInForce(descriptor: DatasetDescriptor) -> DPCReference {
        guard !calibrationSession.calibration.hasFittedOrigin else { return .fittedOrigins }
        let centre = beamPositionGuess(descriptor: descriptor)
        return .point(.init(x: centre.x, y: centre.y))
    }

    /// The frame a DPC magnitude / angle / colour wheel is measured in:
    /// `scan` when the R–Q rotation was applied to the CoM (`applyDPCDisplay`),
    /// else `detector` — the same condition as the rotation itself.
    /// `qr_rotation_deg` is py4DSTEM's sign (ADR 040), as in strain.
    var dpcFrameProvenance: [String: String] {
        guard let rotation = calibrationSession.calibration.rotationRad else {
            return ["dpc_frame": "detector", "dpc_frame_reason": "qr_rotation_not_calibrated"]
        }
        var keys: [String: String] = ["dpc_frame": "scan"]
        let py4DSTEMRad = Float(RQRotationConvention.py4DSTEM(fromApp: Double(rotation)))
        keys["qr_rotation_deg"] = String(format: "%.1f", py4DSTEMRad * 180 / .pi)
        keys["qr_rotation_convention"] = RQRotationConvention.marker
        keys["qr_transposed"] = (calibrationSession.calibration.transposeQR ?? false) ? "true" : "false"
        return keys
    }
}
