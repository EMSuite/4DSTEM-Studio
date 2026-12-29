//
//  AppState+Calibration.swift
//  Role: the Prepare calibrations — DP statistics, origin, ellipse,
//        R–Q rotation — and the centre-of-mass field they and DPC share.
//        A placement seam out of `AppState.swift`: no logic touched, only
//        `private` → internal on the members another file still reaches.
//

import Foundation
import DiffractoGeometry   // EllipseCalibration: the ellipse fit is DiffractoKit's (2026-10-15)
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
// swiftlint:disable duplicate_imports
// swiftformat:disable:next duplicateImports
import struct DSTEMCore.DiffractionPattern   // the app's display type, over DiffractoGeometry's of the same name
// swiftlint:enable duplicate_imports
#endif

extension AppState {
    /// Compute just the mean/max diffraction patterns (py4DSTEM get_dp_mean /
    /// get_dp_max) so the Mean/Max display modes work without running the
    /// full origin calibration.
    func computeDPStatistics() async {
        guard let fourD = datasetSession.fourD, let descriptor else { return }
        let cancellation = beginCancellableOperation(
            "DP statistics", status: "Computing DP mean/max…",
            totalUnits: descriptor.rx * descriptor.ry
        )
        defer { finishCancellableOperation(cancellation) }

        let d = descriptor
        do {
            let epoch = datasetSession.epoch
            let statistics = try await VirtualDetector.tiledDPStatistics(
                data: fourD, descriptor: d, cancellation: cancellation
            ) { [weak self] fraction in
                Task { @MainActor [weak self] in
                    guard let self, self.isCurrentOperation(cancellation) else { return }
                    self.progress = fraction
                    self.statusText = "Computing DP mean/max…"
                }
            }
            let (maxDP, meanDP) = statistics
            guard epoch == datasetSession.epoch else { return }
            if cancellation.isCancelled {
                statusText = Self.statisticsCancelledStatus
                return
            }
            meanPattern = DiffractionPattern(qy: d.qy, qx: d.qx, pixels: meanDP)
            maxPattern = DiffractionPattern(qy: d.qy, qx: d.qx, pixels: maxDP)
            patternVersion &+= 1
            measureProbeHalfMaximum()
            statusText = "DP statistics ✓  (mean + max over \(d.rx) × \(d.ry) positions)"
        } catch {
            if cancellation.isCancelled { statusText = Self.statisticsCancelledStatus }
            else { presentComputeFailure(error) }
        }
    }

    /// The region the origin is fitted over, as a scan mask and as the words the run records; nil for the whole scan. Refuses a point:
    /// one position fixes no surface, and it is what the scan shows before a region is chosen.
    func originFitRegion(_ d: DatasetDescriptor) throws -> (mask: [Bool], text: String)? {
        guard calibrationSession.originFitScope == .selectedRegion else { return nil }
        guard realSpaceShape != .point else {
            throw OriginFitRefusal("The origin is set to be fitted over the real-space ROI, but the scan shows a single point. "
                + "Choose a rectangle or a circle, or fit over the whole scan.")
        }
        return (realSpaceRegionMask(d), "\(realSpaceShape.rawValue.lowercased()) x \(selectedScan.x) y \(selectedScan.y) r \(Int(realSpaceRadius.rounded()))")
    }

    /// Origin calibration (py4DSTEM get_origin + fit_origin): max pattern →
    /// probe size → per-pattern beam position → smooth fit. Also fills the
    /// mean/max pattern display modes as a side effect.
    func calibrateOrigin() async {
        guard let fourD = datasetSession.fourD, let descriptor else { return }
        let region: (mask: [Bool], text: String)?
        do { region = try originFitRegion(descriptor) } catch { presentComputeFailure(error); return }
        let signpost = Signposts.begin("prepare.origin"); defer { Signposts.end(signpost) }
        let cancellation = beginCancellableOperation(
            "Origin calibration", status: "Calibrating origin…",
            totalUnits: descriptor.rx * descriptor.ry
        )
        defer { finishCancellableOperation(cancellation) }

        let fitFn = calibrationSession.originFitFunction
        let method = calibrationSession.originMethod
        let probeSource = calibrationSession.probeRadiusSource
        let d = descriptor
        do {
            let epoch = datasetSession.epoch
            // The Friedel path runs CPU FFTs via `DispatchQueue.concurrentPerform`.
            // A direct await from this MainActor-owned state can enlist the main
            // thread as a dispatch-apply worker, starving the run loop and Cancel.
            // Keep the publication contract on MainActor but run the whole tiled
            // operation on its own executor, as full-scan disk detection does.
            let data = fourD
            let progress: @Sendable (Double) -> Void = { [weak self] fraction in
                Task { @MainActor [weak self] in
                    guard let self,
                          self.isCurrentOperation(cancellation),
                          !cancellation.isCancelled else { return }
                    // Friedel rows finish concurrently, so their MainActor
                    // publication tasks can arrive out of order. Progress is
                    // an observed lower bound, never a backwards step.
                    self.progress = max(self.progress ?? 0, fraction)
                    self.statusText = "Calibrating origin…"
                }
            }
            // `tiledRun` is `@concurrent`: it runs off the main actor by its own declaration.
            let result = try await OriginCalibration.tiledRun(
                data: data, descriptor: d, fitFunction: fitFn, fitRegion: region?.mask, originMethod: method,
                probeSource: probeSource,
                cancellation: cancellation, progress: progress
            )
            guard epoch == datasetSession.epoch else { return }
            if cancellation.isCancelled {
                statusText = Self.originCancelledStatus
                return
            }
            guard let result else { return }

            // The stored probe radius is py4DSTEM's `get_probe_size` (mean pattern), never the origin window's max-pattern radius, and it
            // never replaces a file's, a session's or a typed value, nor the radius a vacuum-probe kernel supplies.
            let provenance = calibrationSession.provenance.probe
            let standing = provenance == .importedFile || provenance == .sessionSidecar || provenance == .manual || probeKernel != nil
            if !standing, let measured = result.meanProbeRadius {
                calibrationSession.calibration.probeRadius = measured
                calibrationSession.provenance.probe = .measuredInApp
                refreshDiskDefaultsForMeasuredProbe()
            }
            calibrationSession.calibration.origin = result.origin
            clearSupersededFittedOrigin()
            phaseContrast.parallaxPreprocess = nil
            phaseContrast.parallaxAlignment = nil
            meanPattern = DiffractionPattern(qy: d.qy, qx: d.qx, pixels: result.meanDP)
            maxPattern = DiffractionPattern(qy: d.qy, qx: d.qx, pixels: result.maxDP)
            patternVersion &+= 1

            // Recenter the aperture on the measured beam.
            if let origin = calibrationSession.calibration.meanOrigin {
                aperture.centerX = origin.x
                aperture.centerY = origin.y
                clearManualCentre()
                calibrationSession.calibration.originProvenance = .fitted
            }
            measureProbeHalfMaximum()
            let rms = result.origin.rmsResidual ?? 0
            let fit = "fit RMS \(Num.fixed(Double(rms), 3)) px" + (region == nil ? "" : " over the ROI")
            let radius = Double(calibrationSession.calibration.probeRadius ?? result.probeRadius)
            // mac4DSTEM#203: with several disks as bright as the beam no probe radius was measured; say so and say what to do,
            // in the status line, which the log keeps (the origin itself was fitted).
            let brightDisks = OriginCalibration.comparableBrightDiskCount(dp: result.meanDP, qy: d.qy, qx: d.qx)
            // A spot pattern: the centre of mass follows the spots' intensities, not the beam (2 px across a public SPED scan,
            // where the origin from the Bragg peaks is flat to 0.05 px). The row points to that option until it has run.
            // #324: a centre of mass scattered over 1 px (low counts, a walking beam, a shadow it averages in) points there too.
            // Not under a beam stop: the Bragg-peak origin needs the direct beam, and the stop has its own remedy (#454).
            let scattered = method == .centreOfMass && rms.isFinite && rms > Calibration.centreOfMassScatterHintPixels
                && calibrationSession.calibration.originBeamStopIsAcceptable
            calibrationSession.provenance.suggestsOriginFromBraggPeaks = (brightDisks > 1 || scattered)
                && calibrationSession.calibration.originBeamStopIsAcceptable
            if !standing, result.meanProbeRadius == nil, brightDisks > 1 {
                let note = OriginCalibration.severalBrightDisksNote(count: brightDisks)
                calibrationSession.provenance.probeNotMeasuredNote = "several disks are as bright as the beam; type it in Bragg Disks"
                statusText = "Origin ✓  \(fit). \(note)"
            } else if scattered {
                statusText = "Origin ✓  \(fit), scattered: on a spot pattern try Origin from Bragg Peaks (Prepare)"
            } else {
                statusText = "Origin ✓  r ≈ \(Num.fixed(radius, 1)) px, \(fit) (\(fitFn.rawValue))"
            }
            statusText += Self.regionErrorWords(result.origin.regionFit)
            // The lineage node (ADR 047): what the next disk detection, DPC and
            // strain run will name as their calibration input.
            recordOriginCalibrationRun(fitFunction: fitFn, fitRegion: region?.text, method: method, probeSource: probeSource,
                                       probeRadius: result.probeRadius,
                                       meanProbeRadius: result.meanProbeRadius,
                                       rmsResidual: result.origin.rmsResidual)

            // Not in DPC: that would recompute the whole cube, unasked; the map
            // reads stale instead (D068). Other modes only re-show or re-derive.
            // The room's own analysis runs again on the new origin and writes its own line ("Virtual detector ✓"); the user
            // pressed Calibrate Origin, so the line that stays is the origin's, unless that rerun failed or was cancelled.
            let originLine = statusText
            if navigation.analysisMode != .dpc { await runCurrentAnalysis() }
            // Not asked of `cancellation`: the rerun begins an operation of its own, which retires the origin's token.
            if epoch == datasetSession.epoch, !statusText.hasPrefix("Error"), !statusText.contains("cancelled") {
                statusText = originLine
            }
        } catch {
            if cancellation.isCancelled { statusText = Self.originCancelledStatus }
            else { presentComputeFailure(error) }
        }
    }

    /// What a status line adds after a fit over the ROI: its RMS is small inside it, the origin can still be uncertain far from it (#452).
    static func regionErrorWords(_ fit: OriginRegionFit?) -> String {
        fit.map { ", standard error up to \(Num.fixed(Double($0.largestError), 2)) px" } ?? ""
    }

    /// The spot pattern's origin in one step (#511): Detect All Disks when no current detection exists, then the origin from
    /// those peaks. The route py4DSTEM takes on a spot pattern (`find_Bragg_disks`, then `measure_origin` and `fit_origin` on the
    /// Bragg vectors), where its centre-of-mass `get_origin` follows the brightest disk. A detection that fails or is cancelled
    /// stops here with its own status line and is the outcome (#573): an agent's job must not go on with the origin before it.
    @discardableResult
    func originFromBraggPeaksInOneStep() async -> AnalysisRunOutcome? {
        // A region that cannot be fitted is said before the detection, which can take minutes, not after it (#452).
        if let descriptor {
            do { _ = try originFitRegion(descriptor) } catch {
                presentComputeFailure(error)
                return .failed(error.localizedDescription)
            }
        }
        if !hasCurrentBraggVectors {
            let detection = await runDiskDetection()
            guard detection == .published, resultPresentation.braggVectors != nil else { return detection }
        }
        await calibrateOriginFromBraggPeaks()   // presents its own refusal, which a door run reads
        return statusText == Self.originCancelledStatus ? .cancelled : nil
    }

    /// The beam's radius at half maximum on the mean pattern, around the origin in force (`ProbeHalfMaximum`, #611): called wherever a
    /// mean pattern or an origin lands, for the Origin & probe row. It reads a quarter of the detector, on the main actor.
    func measureProbeHalfMaximum() {
        guard let mean = meanPattern else { return }
        let centre = calibrationSession.calibration.referenceOrigin(detectorQX: mean.qx, detectorQY: mean.qy)
        calibrationSession.provenance.probeHalfMaximum = centre.kind == .geometricMiddle ? nil : ProbeHalfMaximum.radius(
            meanDP: mean.pixels, qy: mean.qy, qx: mean.qx, centreX: centre.x, centreY: centre.y)
    }

    /// The origin from the detected Bragg peaks (mac4DSTEM#138; `OriginCalibration.fromBraggPeaks`), opt-in: for a crystal
    /// whose strong reflections pull the centre of mass off the direct beam. Needs a full-scan disk detection; replaces the
    /// fitted origin maps and recentres the aperture, as Calibrate Origin does, and leaves the probe radius alone.
    func calibrateOriginFromBraggPeaks() async {
        guard let d = descriptor else { return }
        guard let vectors = resultPresentation.braggVectors else {
            presentComputeFailure(BraggPeakOriginError.noPeaks)
            return
        }
        let fitFn = calibrationSession.originFitFunction
        let region: (mask: [Bool], text: String)?
        do { region = try originFitRegion(d) } catch { presentComputeFailure(error); return }
        let mask = region?.mask
        let cancellation = beginCancellableOperation("Origin from Bragg peaks", status: "Finding the direct beam in the detected disks…")
        defer { finishCancellableOperation(cancellation) }
        let epoch = datasetSession.epoch
        let maps: OriginMaps
        do {
            // Off the main thread: it reads every detected peak of the scan (#575).
            maps = try await Task.detached(priority: .userInitiated) {
                try OriginCalibration.fromBraggPeaks(vectors, qy: d.qy, qx: d.qx, fitFunction: fitFn, region: mask)
            }.value
        } catch {
            guard epoch == datasetSession.epoch else { return }
            if cancellation.isCancelled { statusText = Self.originCancelledStatus } else { presentComputeFailure(error) }
            return
        }
        guard epoch == datasetSession.epoch else { return }
        guard !cancellation.isCancelled else {
            statusText = Self.originCancelledStatus
            return
        }
        guard maps.width == d.rx, maps.height == d.ry else {
            presentComputeFailure(SimpleError("The detected disks belong to another scan size. Run Detect All Disks again."))
            return
        }
        calibrationSession.provenance.suggestsOriginFromBraggPeaks = false
        calibrationSession.calibration.origin = maps
        clearSupersededFittedOrigin()
        phaseContrast.parallaxPreprocess = nil
        phaseContrast.parallaxAlignment = nil
        if let origin = calibrationSession.calibration.meanOrigin {
            aperture.centerX = origin.x
            aperture.centerY = origin.y
            clearManualCentre()
            calibrationSession.calibration.originProvenance = .fitted
        }
        measureProbeHalfMaximum()
        let rms = maps.rmsResidual ?? 0
        statusText = "Origin from Bragg peaks ✓  fit RMS \(Num.fixed(Double(rms), 3)) px (\(fitFn.rawValue)\(region == nil ? "" : " over the ROI"))"
            + Self.regionErrorWords(maps.regionFit)
        var parameters = ["fit_function": fitFn.rawValue, "method": "bragg_peaks",
                          OriginCalibration.ProbeRadiusSource.lineageKey: "unknown"]
        if let origin = calibrationSession.calibration.meanOrigin {
            parameters["origin_x_px"] = String(origin.x)
            parameters["origin_y_px"] = String(origin.y)
        }
        if let r = maps.rmsResidual { parameters["fit_rms_px"] = String(r) }
        if let region { parameters["fit_region"] = region.text }
        recordLineageRun(kind: "calibration_origin", parameters: parameters)
        if navigation.analysisMode == .disks { showBraggMap(vectors, descriptor: d) }
    }

    /// Fit py4DSTEM-native `(a,b,theta)` from the detector-shaped Bragg map
    /// when one is visible, otherwise from the scan-mean diffraction pattern.
    /// The fitter owns the qx=row/qy=column convention; this method performs
    /// the single app x/y swap at its boundary.
    func calibrateEllipse(acceptSparseCoverage: Bool = false) async {
        guard let descriptor else { return }
        let detectorPattern: DiffractionPattern
        let sourceName: String
        if navigation.analysisMode == .disks, let vectors = resultPresentation.braggVectors {
            // The displayed Bragg map is log-scaled for display and already
            // carries any active ellipse correction. The intensity-weighted
            // fit needs the measured evidence instead: raw peak intensities,
            // collapsed onto the mean origin, with no ellipse applied —
            // fitting an already-corrected map would converge toward no
            // distortion and overwrite a valid calibration.
            var uncorrected = calibrationSession.calibration
            uncorrected.ellipseA = nil
            uncorrected.ellipseB = nil
            uncorrected.ellipseTheta = nil
            let origin = calibrationSession.calibration.meanOrigin
                ?? (x: Float(descriptor.qx) / 2, y: Float(descriptor.qy) / 2)
            let bvm = vectors.calibrated(
                with: uncorrected, referenceOrigin: origin
            ).map(qy: descriptor.qy, qx: descriptor.qx)
            detectorPattern = DiffractionPattern(
                qy: descriptor.qy, qx: descriptor.qx, pixels: bvm.pixels
            )
            sourceName = "Bragg-vector map"
        } else {
            if meanPattern == nil { await computeDPStatistics() }
            guard let meanPattern else {
                presentComputeFailure(SimpleError("Compute a mean diffraction pattern before fitting ellipse distortion."))
                return
            }
            detectorPattern = meanPattern
            sourceName = "mean diffraction pattern"
        }
        guard calibrationSession.ellipseFitInnerRadius >= 0,
              calibrationSession.ellipseFitOuterRadius > calibrationSession.ellipseFitInnerRadius else {
            presentComputeFailure(SimpleError("Ellipse fit outer radius must be larger than its inner radius."))
            return
        }

        let centerQX = Double(aperture.centerY)
        let centerQY = Double(aperture.centerX)
        let inner = calibrationSession.ellipseFitInnerRadius
        let outer = calibrationSession.ellipseFitOuterRadius
        let epoch = datasetSession.epoch
        let cancellation = beginCancellableOperation(
            "Ellipse calibration", status: "Fitting detector ellipse…", totalUnits: 1
        )
        defer { finishCancellableOperation(cancellation) }
        do {
            let fit = try await Task.detached(priority: .userInitiated) {
                try EllipseCalibration.fitBestAvailable(
                    // The kit's three-field pattern: width = the column count (qx), height = the rows (qy).
                    pattern: .init(width: detectorPattern.qx, height: detectorPattern.qy, pixels: detectorPattern.pixels),
                    centerQX: centerQX, centerQY: centerQY,
                    innerRadius: inner, outerRadius: outer, acceptSparseCoverage: acceptSparseCoverage
                )
            }.value
            guard epoch == datasetSession.epoch, !cancellation.isCancelled else {
                statusText = "Ellipse calibration cancelled"
                return
            }
            calibrationSession.applyEllipseFit(fit)
            progress = 1

            // A displayed Bragg map can be reprojected immediately because
            // raw peak storage remains unchanged. Strain/ACOM are deliberately
            // not recomputed; they read stale (D068) until the user reruns them.
            if navigation.analysisMode == .disks, let vectors = resultPresentation.braggVectors {
                showBraggMap(vectors, descriptor: descriptor)
            }
            let shape = CalibrationUnitConversion.ellipseSummary(
                a: fit.a, b: fit.b, thetaDegrees: fit.theta * 180 / .pi)
            statusText = fit.sparseCoverage
                ? "Ellipse fitted anyway on \(fit.occupiedAngularBins)/36 sectors · \(shape) · "
                    + "residual \(Num.fixed(Double(fit.normalizedResidual), 3)) (\(sourceName)) — marked Fit anyway"
                : "Ellipse ✓  \(fit.model.rawValue) · \(shape) · residual \(Num.fixed(Double(fit.normalizedResidual), 3)) (\(sourceName))"
            recordEllipseCalibrationRun()   // lineage node (ADR 047)
        } catch {
            if cancellation.isCancelled { statusText = "Ellipse calibration cancelled" }
            else {
                calibrationSession.refuseEllipseFit(error)
                presentComputeFailure(Self.ellipseRefusal(error))
            }
        }
    }

    /// An ellipse typed in Prepare. The decision lives in
    /// `CalibrationSession.applyManualEllipse`; this does what a fit does
    /// after it lands — reproject a displayed Bragg map, leave strain and
    /// ACOM to be rerun (they read stale) — and reports either way.
    func applyManualEllipse(a: Double, b: Double, thetaDegrees: Double) {
        if let refusal = calibrationSession.applyManualEllipse(a: a, b: b, thetaDegrees: thetaDegrees) {
            presentComputeFailure(SimpleError(refusal))
            return
        }
        if navigation.analysisMode == .disks, let vectors = resultPresentation.braggVectors,
           let descriptor {
            showBraggMap(vectors, descriptor: descriptor)
        }
        statusText = "Ellipse set by hand · "
            + CalibrationUnitConversion.ellipseSummary(a: a, b: b, thetaDegrees: thetaDegrees)
        recordEllipseCalibrationRun()   // lineage node (ADR 047)
    }

    /// R–Q rotation calibration: find the rotation (and detector transpose)
    /// that makes the CoM field curl-free. Runs origin calibration first when
    /// there is no origin — the solver wants the descan-corrected field.
    /// A centre without a map, set by hand (#584, as #364) or from the file or a
    /// session (#610), stays: the field is measured about it
    /// and the descan goes with a plane fitted to the field, as in py4DSTEM's
    /// phase methods; the origin itself is not touched.
    func calibrateRotation(maximizeDivergence: Bool = false) async {
        guard let descriptor else { return }

        if !calibrationSession.calibration.hasOrigin {
            await calibrateOrigin()
            guard calibrationSession.calibration.hasFittedOrigin else { return }
        }

        let cancellation = beginCancellableOperation(
            "R–Q rotation", status: "Calibrating R–Q rotation…",
            totalUnits: descriptor.rx * descriptor.ry
        )
        defer { finishCancellableOperation(cancellation) }

        let d = descriptor
        do {
            let epoch = datasetSession.epoch
            guard let com = try await computeCoMField(
                lessFittedPlane: !calibrationSession.calibration.hasFittedOrigin, cancellation: cancellation) else {
                if cancellation.isCancelled { statusText = "R–Q rotation cancelled" }
                return
            }
            let result = await Task.detached(priority: .userInitiated) {
                RotationCalibration.solve(com: com, width: d.rx, height: d.ry,
                                          maximizeDivergence: maximizeDivergence,
                                          cancellation: cancellation)
            }.value
            guard epoch == datasetSession.epoch else { return }
            if cancellation.isCancelled {
                statusText = "R–Q rotation cancelled"
                return
            }
            guard let result else {
                presentComputeFailure(SimpleError("Scan is too small for rotation calibration (need at least 3 × 3 positions)."))
                return
            }
            if calibrationSession.applyRotation(result) != nil {   // the full refusal is in Rotation diagnostics
                lastRotationResult = result; presentComputeFailure(SimpleError("R–Q rotation not updated: the field does not beat its own null. The reason is under Rotation diagnostics in the inspector.")); return
            }
            phaseContrast.parallaxPreprocess = nil
            phaseContrast.parallaxAlignment = nil
            lastRotationResult = result
            // A cached CoM field must not show a stale rotation, and if the
            // re-derivation itself refuses (iDPC), its message must not be
            // overwritten by the ✓ line (Gate B). The rotation calibrated
            // either way; only the status line changes. A displayed strain
            // map derives from the same rotation and re-derives under the
            // same rule.
            applyStrainDisplay()
            if applyDPCDisplay() == nil {
                statusText = String(format: "Rotation ✓  θ = %@%@",
                                    RQRotationConvention.displayText(fromApp: result.rotationRad),
                                    result.transpose ? ", detector transposed" : "")
            }
        } catch {
            if cancellation.isCancelled { statusText = "R–Q rotation cancelled" }
            else { presentComputeFailure(error) }
        }
    }

    /// Measure the CoM shift field on the GPU, against calibrated origins when
    /// available. Shared by rotation calibration and (later) DPC.
    /// `lessFittedPlane`: see `VirtualDetector.tiledCenterOfMass`; the rotation's alone, so DPC keeps the centre it was given.
    /// `about`: the point to measure from in place of the one in force, where no fitted origins are.
    func computeCoMField(
        about point: DPCReference.Point? = nil,
        lessFittedPlane: Bool = false,
        cancellation: AnalysisCancellationToken? = nil
    ) async throws -> [Float]? {
        guard cancellation?.isCancelled != true else { return nil }
        guard let fourD = datasetSession.fourD, let descriptor else { return nil }
        let origins = calibrationSession.calibration.origin?.interleavedFitted
        let center = point.map { (x: $0.x, y: $0.y) } ?? beamPositionGuess(descriptor: descriptor)
        let d = descriptor
        let result = try await VirtualDetector.tiledCenterOfMass(
            data: fourD, descriptor: d, center: center, origins: origins, lessFittedPlane: lessFittedPlane,
            cancellation: cancellation
        ) { [weak self] fraction in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let cancellation, !self.isCurrentOperation(cancellation) { return }
                self.progress = fraction
            }
        }
        return cancellation?.isCancelled == true ? nil : result
    }
}

extension AppState {
    /// S5 item 3 (owner card, 2026-10-02): typing the R pixel size must reach the image already on screen.
    /// A scan product stores its sampling as a snapshot taken when it was computed, so a scale bar, PNG export or
    /// Save to Results made after the edit kept the old size ("20 px"). The product is replaced, pixels untouched
    /// (no version bump), only when it TOOK R: computed in this session, scan domain, and its sampling equals the
    /// R calibration as it was before the edit. Diffraction products (domain `.detector`, Q), reconstruction products
    /// (parallax, ptychography: domain `.reconstruction`, Å object sampling) and products restored from a sidecar
    /// never match, so they keep their own sampling.
    func resampleDisplayedProductForRChange(oldSize: Double?, oldUnits: String?) {
        guard let product = resultPresentation.product, product.origin == .computed,
              product.domain == .scan,
              product.sampling.row == oldSize, product.sampling.column == oldSize,
              product.sampling.units == oldUnits else { return }
        let calibration = calibrationSession.calibration
        let sampling = ProductSampling(row: calibration.rPixelSize, column: calibration.rPixelSize,
                                       units: calibration.rPixelUnits)
        guard sampling != product.sampling else { return }
        resultPresentation.replaceProduct(DisplayedProduct(
            origin: product.origin, kind: product.kind, displayName: product.displayName,
            payload: product.payload, domain: product.domain, validityMask: product.validityMask,
            qualityFields: product.qualityFields, sampling: sampling, valueUnits: product.valueUnits,
            quantitativeStatus: product.quantitativeStatus, provenance: product.provenance,
            overlays: product.overlays))
    }
}
