//
//  AppState+OpenSession.swift
//  The session file of a dataset at open: which view it recorded, and putting back its peaks, calibration and displayed result.
//  The open itself is in `AppState+Open.swift`.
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

    /// The load specification a previous session recorded for this file, if any.
    /// Read BEFORE the load, because it decides what gets read. Reopening a
    /// session reopens the **source** file and re-applies the specification to
    /// it — it never re-derives from reduced data, which is the property that
    /// makes a crop a view rather than a new dataset.
    /// A specification that no longer fits the file — the dataset was replaced,
    /// or a sidecar was copied next to a different cube — is dropped rather than
    /// clamped, with the reason said out loud. Loading a *different* region than
    /// the session recorded, silently, is the failure this guards.
    /// Internal rather than private so `SessionSidecarLocatorTests` can drive the
    /// WIRING, not just the pure decision. Gate D showed that reverting this
    /// function's URL derivation to the pre-S1 form — the literal defect S1
    /// exists to fix — left the whole suite green, because every test addressed
    /// the locator and none addressed the call site. // v2 S1
    func recordedLoadSpecification(
        forSourcePath path: String, source: DatasetDescriptor
    ) async -> LoadSpecification? {
        // THROUGH THE SEAM, not around it. This call site used to derive the
        // sidecar path itself and never consult the security-scoped bookmark, so
        // a companion the app *had* been granted access to was readable for
        // results and calibration and unreadable for the crop that produced
        // them. // v2 S1
        // Existence is checked AT the url we are about to read, not by a second
        // independent derivation. Gate D's mutation of this line was invisible
        // while the guard re-derived the path on its own: the call site could
        // read one file and test another. // v2 S1
        // NOT `try?`. A refused read and "this session recorded no crop" are
        // different facts, and collapsing them is what made this defect quiet:
        // the sidecar says the session was a cropped view, the read is refused,
        // nil comes back, and the dataset opens at FULL EXTENT without a word.
        // Right numbers, wrong extent. Measured cause is EPERM from the sandbox
        // (docs/open-items.md, 2026-08-19), which no amount of retrying fixes —
        // so it is said out loud instead. // v2 S1
        guard let session = await readSession(forSourcePath: path) else { return nil }
        let url = session.url
        let read = session.read.map(\.loadSpecification)

        let specification: LoadSpecification
        switch SessionSidecarLocator.recordedOutcome(
            from: read, sidecar: url.lastPathComponent
        ) {
        case .noneRecorded:
            return nil
        case .unreadable(let message):
            // The LOCATOR, not `statusText`. Gate D measured that `statusText`
            // set here is overwritten three lines later by `activate`'s
            // `beginDatasetLoadingStage`, and again by the preview and whole-cube
            // passes — so the first version of this reported the refusal into a
            // channel the user could never read it from. // v2 S1
            sessionSidecar.noteUnreadable(message)
            // Loading proceeds at full extent, so from here on a sidecar
            // rewrite would erase the crop this session never restored and
            // relabel its results — refused until the dataset is reopened
            // with the recorded view restored (S5 finding F9). // v2 S7
            gates.noteSidecarRestoreFailed(.unreadable, message: message)
            statusText = message
            return nil
        case .recorded(let recorded):
            specification = recorded
        }
        guard (try? LoadView(source: source, specification: specification)) != nil else {
            let message = "The saved session describes a region this file does not have; loading it whole."
            // The gate, not only `statusText` — the sibling branch above
            // learned in S1 that `statusText` set here is overwritten before
            // anyone can read it, and this branch had kept exactly that
            // defect. The inspector renders the gate's failure. // v2 S7
            gates.noteSidecarRestoreFailed(.doesNotFit, message: message)
            statusText = message
            return nil
        }
        return specification
    }

    /// Reads the session of the source at `path` from where the locator says it is; nil when no file is there. A
    /// sidecar stamped for another source (`scan.h5`'s `scan.mac4dstem.h5`, with `scan.dm4` being opened) is left
    /// alone: this source's session moves to its own name (`SessionSidecarLocator.keepApart`), the log says so, and
    /// that file is read instead when it exists. Both open-path reads go through here, so they agree on the file.
    func readSession(forSourcePath path: String) async -> (url: URL, read: Result<SessionSidecarSnapshot, Error>)? {
        var url = sessionSidecar.location(forSourcePath: path)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        var read = await Self.loadSession(from: url, forSourcePath: path)
        if case .failure(let error) = read,
           case BraggVectorEMDWriter.WriterError.belongsToAnotherSource(let sentence) = error,
           sessionSidecar.keepApart(forSourcePath: path, from: url) {
            url = sessionSidecar.location(forSourcePath: path)
            activityLog.record("\(sentence) This dataset's session is kept in \(url.lastPathComponent).")
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            read = await Self.loadSession(from: url, forSourcePath: path)
        }
        return (url, read)
    }

    private nonisolated static func loadSession(
        from url: URL, forSourcePath path: String
    ) async -> Result<SessionSidecarSnapshot, Error> {
        await Task.detached(priority: .utility) { () -> Result<SessionSidecarSnapshot, Error> in
            do { return .success(try BraggVectorEMDWriter.loadSession(from: url, forSourcePath: path)) }
            catch { return .failure(error) }
        }.value
    }

    /// Adopt the peaks a session sidecar stores, when every check passes
    /// (`SessionPeakRestore`); otherwise leave `braggVectors` nil and return
    /// the reason. Returns the status sentence either way, nil when the
    /// sidecar simply holds no peaks. Restores the PRODUCT only: no replay
    /// step is recorded (the sidecar's own record was adopted above and is
    /// what vouched for the peaks) and the learned-detector record is not
    /// touched (`learnedDetection.record` is for a completed run). The read
    /// is off the main actor and epoch-guarded like the calibration restore.
    /// A schema-5 sidecar has no record: its disks are adopted on the shape
    /// checks alone, at whole file only, and the controls are left alone.
    func restoreSessionPeaks(
        from snapshot: SessionSidecarSnapshot?, for descriptor: DatasetDescriptor
    ) async -> String? {
        guard let snapshot, snapshot.inventory.hasBraggVectors,
              resultPresentation.braggVectors == nil else { return nil }
        if let reason = SessionPeakRestore.refusalBeforeReading(
            viewRecord: snapshot.viewRecord,
            loadedSpecification: loadedView.specification,
            replay: snapshot.replayRecord,
            schema: snapshot.schema,
            disksWithoutRecipe: snapshot.disksWithoutRecipe
        ) { return reason }
        // Nil only for disks with no recipe behind them (a sidecar that
        // predates the replay record, or one marked so by a later save): the
        // refusal above returns for every other sidecar without a disk step.
        // The marker wins over a step in the record beside it.
        let step = snapshot.disksWithoutRecipe ? nil : SessionPeakRestore.diskStep(in: snapshot.replayRecord)
        let url = sessionSidecar.location(for: descriptor)
        let epoch = datasetSession.epoch
        let grid: BraggVectorEMDWriter.StoredPeakGrid?
        do {
            grid = try await Task.detached(priority: .utility) {
                try BraggVectorEMDWriter.loadPeakGrid(from: url)
            }.value
        } catch {
            guard epoch == datasetSession.epoch else { return nil }
            return "Stored disks not used — \(Self.errorDetail(error))"
        }
        guard epoch == datasetSession.epoch else { return nil }
        guard let grid else {
            return "Stored disks not used — the session's peak grid could not be read"
        }
        if let reason = SessionPeakRestore.refusal(
            for: grid, loadedSpecification: loadedView.specification, scanWidth: descriptor.rx, scanHeight: descriptor.ry,
            detectorWidth: descriptor.qx, detectorHeight: descriptor.qy, step: step
        ) { return reason }
        // Without a recipe the disks are flagged, so they never read current
        // and the next save marks them the same way (mac4DSTEM#61).
        resultPresentation.setBraggVectors(grid.vectors, withoutRecipe: step == nil)
        resultPresentation.setBraggPeakCount(grid.vectors.totalPeakCount)
        guard let step else {
            // No recipe: the controls stay at the detector defaults, and the
            // disks read as not produced by the current settings until a new
            // detection runs.
            return "Disks restored from an older session without a recipe — "
                + "\(CalibrationUnitConversion.displayCount(grid.vectors.totalPeakCount)) peaks; "
                + "their detection settings were not recorded, so run disk detection again to use them for strain or orientation"
        }
        // Only on adoption: the controls show what these disks were detected
        // with, so a kernel built later with the same class judges them
        // `.current` until the user changes a control. A refusal returned
        // above and left the controls at the detector defaults.
        if let controls = DiskDetectionRecordMatch.controls(fromStepParameters: step.parameters) {
            diskDetection.diskParams = controls.params
            learnedDetection.detectorClass = controls.detectorClass
            if let threshold = controls.learnedThreshold { learnedDetection.threshold = threshold }
            // The warnings the counts and settings give stand with the disks (#568), and so does how many positions failed (#569).
            // `completedDiskSummary` stays "computed this session".
            restoredDiskSummary = DiskDetectionScanSummary(
                vectors: grid.vectors, maximumPeaks: controls.params.maxNumPeaks, parameters: controls.params)
        }
        let detected = step.recorded.formatted(date: .abbreviated, time: .omitted)
        return "Disks restored from the session — \(CalibrationUnitConversion.displayCount(grid.vectors.totalPeakCount)) peaks (detected \(detected))"
    }

    func loadSessionSnapshot(
        for descriptor: DatasetDescriptor
    ) async -> SessionSidecarSnapshot? {
        // D4: a one-shot, identity-stamped skip. Consumed unconditionally so
        // it cannot linger past this open; honored only when it names the
        // dataset actually being opened.
        let ignored = ignoreSessionForDatasetID == URL(fileURLWithPath: descriptor.filePath).standardizedFileURL.path
        ignoreSessionForDatasetID = nil
        let location = sessionSidecar.location(for: descriptor)
        // Reopen at Full Extent comes here again without a new open (`release()`): a session left aside stays aside.
        if ignored || sessionSidecar.isSetAside(location) {
            sessionSidecar.leaveAside(location)
            if sessionSidecar.setAside != nil {
                // A file that could not be read, or whose view does not fit, refuses saves for the sake of what it holds; this window's go
                // elsewhere. Nor are its labels this window's.
                gates.clearSidecarRestoreFailure()
                diskCentreLabels.reset(filePath: descriptor.filePath, datasetPath: descriptor.datasetPath)
            }
            statusText = "Opened without the saved session, whose file is untouched"
            return nil
        }
        let epoch = datasetSession.epoch
        // A sidecar another source wrote (`scan.h5`'s, opened beside `scan.dm4`) is left alone and this dataset's own
        // is read instead (`readSession`); one nothing can place (unstamped, two candidates) is refused like an
        // unreadable one.
        guard let session = await readSession(forSourcePath: descriptor.filePath) else { return nil }
        let url = session.url
        do {
            let snapshot = try session.read.get()
            guard epoch == datasetSession.epoch else { return nil }
            sessionInventory = snapshot.inventory
            // What the sidecar SAYS, not what its absence could be read as:
            // an unrecorded view is not claimed to be the whole file (S18).
            switch snapshot.viewRecord {
            case .recorded(let specification):
                sessionLoadSpecification = specification
            case .unrecorded:
                sessionLoadSpecification = nil
                activityLog.record("This session was saved before sessions recorded their view, so which part of the file it describes is not recorded. Its calibration is used only on a whole-file load; stored disks are not used.")
            }
            // A colleague's recipe becomes this session's starting point
            // (v2 S5), so a later save round-trips it instead of replacing
            // it. Nil (no recorded recipe) leaves the live record alone.
            // The recipe's parameters are expressed in the frame of the
            // sidecar's OWN recorded specification (v2 S6) — not the view
            // being opened, which can legitimately differ after a
            // reconfigure.
            replay.adopt(snapshot.replayRecord, lineage: snapshot.lineage,
                         recordedOn: ReplayParameterFrame.of(snapshot.loadSpecification))
            // A lineage that disagreed with its record was read as v1 (ADR 047
            // R7): say so where the session log is read, not only in the file.
            if let note = snapshot.lineageNote { activityLog.record(note) }
            restorePrecipitateThicknessFromLineage()
            restorePrecipitateVariantsFromLineage()
            restorePhaseSetupFromLineage()
            if let sessionCalibration = snapshot.calibration {
                applySessionCalibration(
                    sessionCalibration,
                    recordedOn: snapshot.viewRecord,
                    for: descriptor
                )
            }
            return snapshot
        } catch {
            guard epoch == datasetSession.epoch else { return nil }
            // The DURABLE channel, not only `statusText` — measured
            // `statusText` set here being overwritten within the same
            // `activate` call (three times, S1). The minimum-reader refusal
            // in particular exists to be READ: without this, a too-new
            // sidecar opens as a dataset with no results and no reason
            // (Gate B-lite F7, v2 S5).
            // The sentence is the one `recordedOutcome` wrote a moment ago (P5c); the raw error is the
            // diagnostic, so it goes to the log and not over the warning.
            let reason = SessionSidecarReadFailure.reason(sidecar: url.lastPathComponent, error: error)
            sessionSidecar.noteUnreadable(reason)
            activityLog.record("\(url.lastPathComponent) could not be read: \(Self.errorDetail(error))")
            statusText = reason
            return nil
        }
    }

    /// Owner decision 2 (2026-09-30 night): the "Fit anyway" caveat survives a
    /// reopen through the lineage the sidecar already carries. The ACTIVE
    /// `calibration_ellipse` node must say `source` "fitAnyway" AND describe the
    /// ellipse this sidecar saved (a, b, theta within a relative 1e-6 of the
    /// SAVED values, before any frame translation) — a node for another ellipse
    /// is not this one's record. The node's axes are pixels of the frame it was
    /// fitted in, the saved ones of the view the session was saved on (`frame`, #577).
    /// Absent lineage (schema 6, a recipe-only save)
    /// reads nothing, and the ellipse stays "From session".
    private func savedEllipseIsFitAnyway(_ saved: PixelCalibration, in frame: SessionLineage.Frame) -> Bool {
        guard let node = replay.lineage.activeNodes().first(where: { $0.kind == "calibration_ellipse" }),
              node.parameters["source"] == "fitAnyway",
              let a = node.parameters["a_px"].flatMap(Double.init), let savedA = saved.ellipseA,
              let b = node.parameters["b_px"].flatMap(Double.init), let savedB = saved.ellipseB,
              let thetaDegrees = node.parameters["theta_deg"].flatMap(Double.init),
              let savedTheta = saved.ellipseTheta else { return false }
        func same(_ x: Double, _ y: Double) -> Bool {
            x.isFinite && y.isFinite && abs(x - y) <= 1e-6 * max(abs(x), abs(y))
        }
        let scale = Double((node.frame ?? frame).bin) / Double(frame.bin)
        return same(a * scale, savedA) && same(b * scale, savedB) && same(thetaDegrees * .pi / 180, savedTheta)
    }

    /// What the session's record says against the origin this sidecar saved (#568): set by hand, or a centre of mass that scattered
    /// over the limit the row flags. The node must describe THE saved origin, as in `savedEllipseIsFitAnyway`: a rewind keeps the
    /// origin in force while it moves the active node, so the newest node with the saved centre speaks, active or not. A manual
    /// node older than 5.6.0 states no centre and speaks while it is the active one. `view`: the view the session was saved on.
    private func savedOriginConcern(_ saved: PixelCalibration, on view: SessionViewRecord) -> CalibrationProvenance.RestoredOriginConcern? {
        let frame = Self.frame(of: view)
        // py4DSTEM's qx0 is the app's y.
        guard let savedX = saved.qy0Mean, let savedY = saved.qx0Mean else { return nil }
        let origins = replay.lineage.nodes.filter { $0.kind == "calibration_origin" }
        // A "restored" node only says that an earlier origin is back in force; the node that made that origin knows more.
        let described = origins.last { node in
            node.parameters["method"] != "restored" && Self.originRun(node, isAtX: savedX, y: savedY, in: frame)
        }
        let active = replay.lineage.activeNodes().last { $0.kind == "calibration_origin" }
        let olderManual = active.flatMap { $0.parameters["method"] == "manual" && $0.parameters["origin_x_px"] == nil ? $0 : nil }
        guard let parameters = (olderManual ?? described)?.parameters else {
            // A session saved on a part of the scan holds the centre of that part, which no run states: its maps say themselves how
            // far they scatter, and the newest fit in the record says by which method (#617). On the whole scan a centre no run
            // states is another origin, the file's for one, and stays unjudged.
            guard case .recorded(let specification) = view, specification.scanCrop != nil,
                  let fit = origins.last(where: { $0.parameters["method"] != "restored" && $0.parameters["method"] != "manual" }),
                  fit.parameters["method"] == OriginMethod.centreOfMass.rawValue, let maps = saved.originMaps, maps.shape.count == 2,
                  let rms = maps.appOriginMaps(width: maps.shape[1], height: maps.shape[0])?.rmsResidual else { return nil }
            // In pixels of the run, as `fit_rms_px` is: the saved maps are in the view's, which can be binned.
            let runPixels = rms * Float(frame.bin) / Float((fit.frame ?? frame).bin)
            return runPixels > DSTEMCore.Calibration.centreOfMassScatterHintPixels ? .scattered : nil
        }
        if parameters["method"] == "manual" { return .setByHand }
        guard parameters["method"] == OriginMethod.centreOfMass.rawValue,
              let rms = parameters["fit_rms_px"].flatMap(Float.init),
              rms > DSTEMCore.Calibration.centreOfMassScatterHintPixels else { return nil }
        return .scattered
    }

    /// The frame a session's saved numbers are in: the whole detector for a sidecar that recorded no view, as the frame policy reads it.
    private static func frame(of view: SessionViewRecord) -> SessionLineage.Frame {
        if case .recorded(let specification) = view { SessionLineage.Frame(specification) } else { SessionLineage.Frame() }
    }

    private func applySessionCalibration(
        _ saved: PixelCalibration, recordedOn sessionView: SessionViewRecord,
        for descriptor: DatasetDescriptor
    ) {
        // P2 (Gate D): the sidecar's values are in ITS view's frame, not
        // necessarily the one now loaded — adopting them raw let a
        // full-extent session restore onto a 2× binned open put the aperture
        // centre a whole frame off (the corner BF) and feed strain a
        // doubled-frame Q scale. Policy first; geometry, when owed, through
        // the same engine the file path uses (below).
        let framePolicy = SessionCalibrationFramePolicy.decide(
            record: sessionView, loaded: loadedView.specification
        )
        if case .refuse(let reason) = framePolicy {
            loadedView.appendInvalidated([
                CalibrationInvalidation(field: .sessionCalibration, reason: reason)
            ])
            // Name what happened: an older sidecar did not record its view at all (drive, 2026-09-30 night).
            statusText = sessionView == .unrecorded
                ? "Session calibration not adopted — the session did not record which view it was measured on"
                : "Session calibration not adopted — it was recorded on a different view"
            return
        }
        // PHASES 1–2 (P2): pure translation — the sidecar's values into
        // their own frame, then through the engine when the policy says so.
        // Extracted to `SessionCalibrationTranslation` because the unit gate
        // stayed green across a known-flawed intermediate of this very code:
        // the wiring needs its own pins. Running the engine over the MERGED
        // live state instead would re-reference file-carried fields a second
        // time — the double-application caught in this fix's own review.
        guard let translated = SessionCalibrationTranslation.translate(
            saved: saved, policy: framePolicy, view: datasetSession.loadView, descriptor: descriptor
        ) else {
            // Unreachable by construction: a non-identity policy implies a
            // reduced loaded view, which only exists with a live LoadView.
            assertionFailure("reReference policy with no active LoadView")
            return
        }
        let mapped = translated.calibration
        let mappedCenter = translated.center
        let restoredMaps = translated.restoredMaps
        let sessionInvalidated = translated.invalidated
        if !sessionInvalidated.isEmpty {
            loadedView.appendInvalidated(sessionInvalidated)
        }
        // Saved fitted-origin maps that do not fit this frame's scan are named,
        // never applied and never dropped in silence; the mean stands in (S18).
        if let refusal = translated.mapsRefusal {
            loadedView.appendInvalidated([
                CalibrationInvalidation(field: .origin, reason: refusal)
            ])
        }

        // PHASE 3: merge — only the fields the sidecar actually carried, from
        // the mapped snapshot. Validity checks stay on the SAVED values
        // (finiteness and sign are frame-invariant under crop and bin).
        if let value = saved.rSize {
            calibrationSession.calibration.rPixelSize = mapped.rPixelSize
            calibrationSession.provenance.rScale = value.isFinite && value > 0 ? .sessionSidecar : nil
        }
        if saved.rUnits != nil { calibrationSession.calibration.rPixelUnits = mapped.rPixelUnits }
        if let value = saved.qSize {
            calibrationSession.calibration.qPixelSize = mapped.qPixelSize
            calibrationSession.provenance.qScale = value.isFinite && value > 0 ? .sessionSidecar : nil
        }
        if saved.qUnits != nil { calibrationSession.calibration.qPixelUnits = mapped.qPixelUnits }
        if saved.qrFlip != nil { calibrationSession.calibration.transposeQR = mapped.transposeQR }
        if let value = saved.qrRotationRad {
            calibrationSession.calibration.rotationRad = mapped.rotationRad
            calibrationSession.provenance.rotation = value.isFinite ? .sessionSidecar : nil
        }
        if let value = saved.probeSemiangle,
           !sessionInvalidated.contains(where: { $0.field == .probeRadius }) {
            calibrationSession.calibration.probeRadius = mapped.probeRadius
            calibrationSession.provenance.probe = value.isFinite && value > 0 ? .sessionSidecar : nil
            refreshDiskDefaultsForMeasuredProbe()
        }
        let savedEllipseCount = [saved.ellipseA, saved.ellipseB, saved.ellipseTheta]
            .compactMap { $0 }.count
        if savedEllipseCount > 0,
           !sessionInvalidated.contains(where: { $0.field == .ellipse }) {
            if saved.ellipseA != nil { calibrationSession.calibration.ellipseA = mapped.ellipseA }
            if saved.ellipseB != nil { calibrationSession.calibration.ellipseB = mapped.ellipseB }
            if saved.ellipseTheta != nil { calibrationSession.calibration.ellipseTheta = mapped.ellipseTheta }
            calibrationSession.provenance.ellipse = calibrationSession.calibration.hasEllipse
                ? (savedEllipseCount == 3
                    ? (savedEllipseIsFitAnyway(saved, in: Self.frame(of: sessionView)) ? .fitAnyway : .sessionSidecar)
                    : .mixed)
                : nil
        }
        // Row 29: a saved ellipse the reader refused is said by name.
        if let note = saved.ellipseRefusalNote {
            activityLog.record(note)
            statusText = note
        }
        if restoredMaps, mapped.origin != nil {
            calibrationSession.calibration.origin = mapped.origin
            calibrationSession.calibration.originProvenance = .sessionMaps
            calibrationSession.provenance.recordedOriginConcern = savedOriginConcern(saved, on: sessionView)
            if let center = mappedCenter {
                aperture.centerX = center.x
                aperture.centerY = center.y
            }
        }
        // Engine-invalidated maps are already surfaced through
        // `appendInvalidated` above; the live origin is left untouched then.
        if !restoredMaps, saved.qx0Mean != nil, saved.qy0Mean != nil,
           !sessionInvalidated.contains(where: { $0.field == .origin }) {
            calibrationSession.calibration.origin = nil
            calibrationSession.calibration.recordedOriginX = mapped.recordedOriginX
            calibrationSession.calibration.recordedOriginY = mapped.recordedOriginY
            calibrationSession.calibration.originProvenance = .sessionMean
            calibrationSession.provenance.recordedOriginConcern = savedOriginConcern(saved, on: sessionView)
            if let center = mappedCenter {
                aperture.centerX = center.x
                aperture.centerY = center.y
            }
        }
        // No strain-display refresh here, deliberately (Gate B finding 4):
        // this function's only caller chain is `loadSessionSnapshot` ←
        // `activate`, which always runs after `strain.clear()` — a refresh
        // would be an unconditionally guarded no-op. The S4 Change… path
        // never adopts a calibration in-session (it retargets the file and
        // asks for a reopen). If an in-session "adopt calibration" path is
        // ever added, it must refresh the strain display itself — the live
        // sites are `calibrateRotation` and `flipRotation180` (v2 S8).
    }

    func restoreSessionResult(
        from snapshot: SessionSidecarSnapshot, for descriptor: DatasetDescriptor
    ) {
        let url = sessionSidecar.location(for: descriptor)
        if let map = snapshot.currentResult {
            // A scan-domain map is drawn over THIS scan, so a sidecar saved on a crop of the
            // file must not reopen onto the full view (review H1) — the RGBA branch's rule.
            // Only scan-domain: a detector product (the Bragg vector map, qx × qy) or a
            // reconstruction has its own grid. The domain is resolved exactly as
            // `publishRestoredProduct` will label it.
            let domain = map.provenance["display_domain"].flatMap(ProductDomain.init)
                ?? activeResultDomain
            guard domain != .scan || (map.width == descriptor.rx && map.height == descriptor.ry) else {
                statusText = "Ignored \(url.lastPathComponent): saved scalar map is \(map.width) × \(map.height), expected \(descriptor.rx) × \(descriptor.ry)"
                return
            }
            publishRestoredProduct(   // v2.5 step 3b-6
                kind: map.kind, displayName: map.displayName, valueUnits: map.valueUnits,
                payload: .scalar(FloatImage(width: map.width, height: map.height, pixels: map.pixels)),
                pixelSizeRow: map.pixelSizeRow, pixelSizeColumn: map.pixelSizeColumn,
                pixelUnits: map.pixelUnits, provenance: map.provenance)
        } else if let map = snapshot.currentRGBAResult {
            guard map.width == descriptor.rx, map.height == descriptor.ry else {
                statusText = "Ignored \(url.lastPathComponent): saved RGBA map is \(map.width) × \(map.height), expected \(descriptor.rx) × \(descriptor.ry)"
                return
            }
            publishRestoredProduct(   // v2.5 step 3b-6
                kind: map.kind, displayName: map.displayName, valueUnits: map.valueUnits,
                payload: .rgba(RGBAImage(width: map.width, height: map.height, rgba: map.rgba)),
                pixelSizeRow: map.pixelSizeRow, pixelSizeColumn: map.pixelSizeColumn,
                pixelUnits: map.pixelUnits, provenance: map.provenance)
        } else {
            return
        }
        resultPresentation.bumpResultVersion()
        statusText = "Restored \(resultPresentation.product?.displayName ?? "result") ← \(url.lastPathComponent)"
    }
}
