//
//  AppState+Lineage.swift
//  Role: The run sites' one door into the lineage (ADR 047, L1) for the kinds
//        that are NOT recipe steps — calibration, diffraction groups, phase
//        mapping, precipitate objects, export. The five replayable kinds
//        already reach `SessionReplay.record` through `recordReplayStep`.
//        Also: which run a product names (`lineage_step`, R2), the staleness
//        verdict that follows from it (R4(3)), and rewind (L4).
//
//  The live lineage is owned by `SessionReplay` (`replay.lineage`); nothing is
//  stored on `AppState`. Each helper here only turns a finished run's numbers
//  into the flat string-to-string snapshot a node holds, and states its
//  suppression rule once: while a dataset load is in flight the automatic
//  re-establishing pass runs with defaults, and recording it would overwrite an
//  adopted colleague's node with them (`recordReplayStep`'s F1 rule, v2 S5).
//

import Foundation
import ShellLayout
#if canImport(DSTEMCore)
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    /// Record one completed run of a lineage-only kind. Nil when suppressed.
    @discardableResult
    func recordLineageRun(kind: String, parameters: [String: String],
                          external: [SessionLineage.External] = [], frame: SessionLineage.Frame? = nil) -> String? {
        guard !datasetSession.isLoading else {
            // As `recordReplayStep`: a product must not be credited to a node
            // whose settings it did not use.
            replay.forgetProducedStep(kind: kind)
            return nil
        }
        return replay.record(kind: kind, parameters: parameters, external: external,
                             under: frame.map { ReplayParameterFrame.of($0) } ?? ReplayParameterFrame.of(loadedView.specification))
    }

    /// The origin fit just landed in `calibrationSession`.
    func recordOriginCalibrationRun(fitFunction: OriginFitFunction, fitRegion: String? = nil, method: OriginMethod,
                                    probeSource: OriginCalibration.ProbeRadiusSource = .maxPattern,
                                    probeRadius: Float, meanProbeRadius: Float? = nil, rmsResidual: Float?) {
        var parameters = [
            "fit_function": fitFunction.rawValue,
            "method": method.rawValue,
            "probe_radius_px": String(probeRadius),
            OriginCalibration.ProbeRadiusSource.lineageKey: probeSource.lineageValue,
        ]
        if let origin = calibrationSession.calibration.meanOrigin {
            parameters["origin_x_px"] = String(origin.x)
            parameters["origin_y_px"] = String(origin.y)
        }
        // `probe_radius_px` is the origin window's radius (source above); the calibration's own radius is the mean pattern's.
        parameters["origin_window_radius_px"] = String(probeRadius)
        if let meanProbeRadius { parameters["probe_radius_mean_px"] = String(meanProbeRadius) }
        if let rmsResidual { parameters["fit_rms_px"] = String(rmsResidual) }
        if let fitRegion { parameters["fit_region"] = fitRegion }
        recordLineageRun(kind: "calibration_origin", parameters: parameters)
    }

    /// A centre by hand just took the origin's place (`setManualOrigin`): the origin in force is now the user's, not the
    /// fit's, so a strain, ACOM, phase map or DPC that stood on the fit reads
    /// stale (D068). A node of the kind the fit recorded, `method` "manual", with the centre.
    func recordOriginSetAsideRun() {
        var parameters = ["method": "manual", OriginCalibration.ProbeRadiusSource.lineageKey: "unknown"]
        if let centre = calibrationSession.calibration.recordedMeanOrigin {
            parameters["origin_x_px"] = String(centre.x)
            parameters["origin_y_px"] = String(centre.y)
        }
        recordLineageRun(kind: "calibration_origin", parameters: parameters)
    }

    /// Whether an origin run's recorded centre is this one, in the detector pixels of `frame`. A run keeps its centre in the frame it
    /// was measured in, which is another one after the scan was reopened binned or cropped (#577). A run without a centre
    /// describes none.
    static func originRun(_ run: SessionLineage.Node, isAtX x: Double, y: Double, in frame: SessionLineage.Frame) -> Bool {
        guard let recordedX = run.parameters["origin_x_px"].flatMap(Float.init),
              let recordedY = run.parameters["origin_y_px"].flatMap(Float.init) else { return false }
        let recorded = run.frame ?? frame
        let here = CalibrationReReference.point(.init(x: recordedX, y: recordedY),
                                                from: (recorded.bin, recorded.crop), to: (frame.bin, frame.crop))
        return abs(Double(here.x) - x) <= 1e-3 && abs(Double(here.y) - y) <= 1e-3
    }

    /// `restoreFittedOrigin` put the fitted maps back. The lineage's active origin
    /// must stop saying "manual", and rewind cannot do it (it refuses to restore
    /// an origin — only its mean is recorded), so the fit is recorded again: the
    /// parameters of the last non-manual origin run, when the session made one
    /// (a fit loaded from a sidecar's maps has none: "restored"), with the mean
    /// now in force. A product that stood on the FIRST fit node still reads stale
    /// — the numbers are the same, the node is a new one — which errs toward
    /// "recompute" rather than a false "current".
    /// `fit` is the fit's node, captured at the set-aside: with no
    /// product between fit and drag the manual record overwrites that node in
    /// place, and a search of the lineage would find only "manual".
    func recordOriginRestoredRun(fit: SessionLineage.Node? = nil) {
        func isFit(_ node: SessionLineage.Node) -> Bool {
            node.kind == "calibration_origin" && node.parameters["method"] != "manual"
                && node.parameters["method"] != Self.clearedCalibrationValue
        }
        recordOriginRun(fit.flatMap { isFit($0) ? $0 : nil } ?? replay.lineage.nodes.last(where: isFit))
    }

    /// Writes the run that measured the origin now back in force into the record again, or "restored" when no such run is known.
    /// A run made in another detector frame (the scan was reopened binned or cropped) goes back as it stands, in its own frame:
    /// its scatter and radii are pixels of that frame (#577).
    func recordOriginRun(_ run: SessionLineage.Node?) {
        if let run, let frame = run.frame, frame != SessionLineage.Frame(loadedView.specification) {
            recordLineageRun(kind: "calibration_origin", parameters: run.parameters, frame: frame)
            return
        }
        var parameters = run?.parameters ?? ["method": "restored", OriginCalibration.ProbeRadiusSource.lineageKey: "unknown"]
        if let origin = calibrationSession.calibration.meanOrigin {
            parameters["origin_x_px"] = String(origin.x)
            parameters["origin_y_px"] = String(origin.y)
        }
        recordLineageRun(kind: "calibration_origin", parameters: parameters)
    }

    /// The calibration kinds Clear Calibration takes away, in dependency order.
    static let clearedCalibrationKinds = ["calibration_origin", "calibration_ellipse", "calibration_q"]

    /// The `source` (ellipse, Q) or `method` (origin) of a node Clear Calibration recorded.
    static let clearedCalibrationValue = SessionLineage.clearedCalibrationValue

    /// Prepare's Clear Calibration just took the calibration away. Each kind the
    /// lineage held a node of gets a "cleared" node, so a product that stood on
    /// the old calibration reads stale ("Computed with different … calibration")
    /// instead of current against a calibration that is gone. A rewind onto a
    /// cleared ellipse or Q node clears the value again (`preparedRestore`).
    func recordCalibrationClearedRuns(kinds: [String]) {
        for kind in kinds {
            let parameters = kind == "calibration_origin"
                ? ["method": Self.clearedCalibrationValue, OriginCalibration.ProbeRadiusSource.lineageKey: "unknown"]
                : ["source": Self.clearedCalibrationValue]
            recordLineageRun(kind: kind, parameters: parameters)
        }
    }

    /// The ellipse in `calibrationSession` was just fitted or typed.
    func recordEllipseCalibrationRun() {
        let calibration = calibrationSession.calibration
        guard let a = calibration.ellipseA, let b = calibration.ellipseB,
              let theta = calibration.ellipseTheta else { return }
        var parameters = [
            "a_px": String(a), "b_px": String(b),
            "theta_deg": String(theta * 180 / .pi),
        ]
        if let source = calibrationSession.provenance.ellipse {
            parameters["source"] = String(describing: source)
        }
        recordLineageRun(kind: "calibration_ellipse", parameters: parameters)
    }

    /// The reciprocal-pixel size in `calibrationSession` was just measured or typed.
    /// `details`: what the measurement was told and what decided it, for a method that has them (Calibrate from Zone Axis).
    func recordQCalibrationRun(details: [String: String] = [:]) {
        let calibration = calibrationSession.calibration
        guard let size = calibration.qPixelSize, size.isFinite, size > 0 else { return }
        var parameters = ["q_pixel_size": String(size)]
        if let units = calibration.qPixelUnits { parameters["q_units"] = units }
        if let source = calibrationSession.provenance.qScale {
            parameters["source"] = String(describing: source)
        }
        parameters.merge(details) { own, _ in own }
        recordLineageRun(kind: "calibration_q", parameters: parameters)
    }

    /// The run whose product is about to be saved is no longer collapsible (R3).
    /// Marks the ACTIVE node of the product kind's run with the result node
    /// name the writer will give it, BEFORE the save captures the lineage — so
    /// the file that carries the map also says which run made it. Returns what
    /// to hand `undoLineageProductMark` if the save fails; nil when no
    /// recorded run stands behind this product kind.
    func markLineageProductSaved(productKind: String) -> (step: String, previous: String?)? {
        guard let kind = SessionLineage.lineageKind(forProductKind: productKind) else { return nil }
        // A map of part of the scan has no run in the record (#568): the active run made another map.
        if kind == "phase_mapping", resultPresentation.product?.provenance["scan_region"] != nil { return nil }
        // The displayed product names its own run (`lineage_step`, R2) — after a
        // rewind that is not necessarily the active run of its kind.
        let named = lineageNode(named: resultPresentation.product?.provenance["lineage_step"], kind: kind)
        guard let node = named ?? activeRunBehindProduct(ofKind: kind) else { return nil }
        replay.markProduct(step: node.id, as: BraggVectorEMDWriter.resultNodeName(forKind: productKind))
        return (node.id, node.product)
    }

    /// The active run of a kind, for a product that names none. Objects counted from another phase map than that run's, or with other
    /// settings, are not its product: a rewind makes such a run the active one (#625).
    private func activeRunBehindProduct(ofKind kind: String) -> SessionLineage.Node? {
        guard let node = replay.lineage.activeNodes().first(where: { $0.kind == kind }) else { return nil }
        guard kind == "precipitate_objects", precipitateClassification.result != nil else { return node }
        if let map = lineageProducer(ofKind: "phase_mapping"), node.inputs?.contains(where: { $0.step == map.id }) != true { return nil }
        return node.parameters == objectsRunParameters ? node : nil
    }

    func undoLineageProductMark(_ mark: (step: String, previous: String?)?) {
        guard let mark else { return }
        replay.restoreProduct(step: mark.step, to: mark.previous)
    }

    /// A save just finished: if the writer left the lineage out (it will not
    /// write one it could not read back, or one that disagrees with the recipe
    /// beside it), say so in the session log.
    func reportLineageOmission(_ note: String?) {
        if let note { activityLog.record(note) }
    }

    /// A sink: something left the session (a file in a format). Not
    /// rewindable and never collapsed into (R1, R3) — the file name is the
    /// only identity it has, so each export is a node. `productKind`, when the
    /// export wrote a product, links the sink to the run that made it (edge
    /// role `product`); an export of the source data consumes no recorded run.
    /// That run is the one the product names (`productStep`, its own
    /// `lineage_step`), else the run that made the kind's in-memory product
    /// (the scientific bundle writes those maps), else — nothing recorded
    /// either — the active run of the kind. After a rewind the active run is
    /// not the one that made what was written.
    @discardableResult
    func recordExportRun(format: String, fileName: String, productKind: String? = nil,
                         productStep: String? = nil, productIsPartOfScan: Bool? = nil) -> String? {
        guard !datasetSession.isLoading else { return nil }
        var sources: [SessionLineage.Input] = []
        // As in `markLineageProductSaved`: a map of part of the scan has no run to name (#568). `productIsPartOfScan` is the
        // exported product's own word; without one the export wrote the map in memory.
        let isPartOfScan = productKind.flatMap(SessionLineage.lineageKind(forProductKind:)) == "phase_mapping"
            && (productIsPartOfScan ?? (phaseMapping.lastRun?.region != nil))
        if !isPartOfScan, let productKind, let kind = SessionLineage.lineageKind(forProductKind: productKind),
           let node = lineageNode(named: productStep, kind: kind)
               ?? lineageNode(named: replay.producedStep[kind], kind: kind)
               ?? activeRunBehindProduct(ofKind: kind) {
            sources.append(SessionLineage.Input(step: node.id, role: "product"))
        }
        let id = replay.record(
            kind: "export",
            parameters: ["format": format, "file_name": fileName],
            extraInputs: sources,
            under: ReplayParameterFrame.of(loadedView.specification))
        // Marked as a product so the collapse rule (R3) can never fold two
        // exports into one node.
        replay.markProduct(step: id, as: fileName)
        return id
    }

    // MARK: - lineage_step (R2)

    /// Give the product on screen the run that made it. Only for a computed
    /// product of the run's own kind — never a restored one (its own file
    /// named its run) and never one of another task.
    func stampDisplayedProduct(lineageKind kind: String, step: String) {
        guard !step.isEmpty, let product = resultPresentation.product, product.origin == .computed,
              SessionLineage.lineageKind(forProductKind: product.kind) == kind,
              product.provenance["lineage_step"] != step else { return }
        resultPresentation.replaceProduct(product.addingProvenance(["lineage_step": step]))
    }

    /// The inverse, for a run that recorded no node (replay, rewind, the opening pass).
    func unstampDisplayedProduct(lineageKind kind: String) {
        guard let product = resultPresentation.product, product.origin == .computed,
              SessionLineage.lineageKind(forProductKind: product.kind) == kind,
              product.provenance["lineage_step"] != nil else { return }
        resultPresentation.replaceProduct(product.removingProvenance(["lineage_step"]))
    }

    /// The node a product's `lineage_step` names, when it is a node of `kind`
    /// recorded with lineage. A name that is not a node of this kind (a stale
    /// id from another file) is ignored, and so is a node synthesized from a v1
    /// record: its id was assigned on open (R7), so no product was ever stamped
    /// with it — a match would be a coincidence of numbering (a file an older
    /// build re-saved keeps its products' names but loses the lineage, R6).
    func lineageNode(named step: String?, kind: String) -> SessionLineage.Node? {
        guard let step, let node = replay.lineage.node(id: step),
              node.kind == kind, node.source != "v1" else { return nil }
        return node
    }

    /// The run that made the product a task holds in memory: this session's
    /// run of the kind (`replay.producedStep`). A product restored from the
    /// sidecar is NOT a task's product (every verdict surface asks about the
    /// in-memory map), so its own `lineage_step` is never used here: judging
    /// the in-memory map by the run of a saved map on display read a map the
    /// active path produces as stale (Fable supervisor, 2026-09-29).
    func lineageProducer(ofKind kind: String) -> SessionLineage.Node? {
        replay.producedStep[kind].flatMap { lineageNode(named: $0, kind: kind) }
    }

    /// C4(b), with the lineage (ADR 047 R4(3)): the recorded step a task's
    /// product is judged by. `ProductWorkflow` compares it with what the
    /// controls would record now; nil reads "no longer part of the recipe".
    ///
    /// The active step of the kind, unless the lineage knows the run that made
    /// the product and it is not that one — after a rewind. Then the product is judged by ITS run's
    /// settings against the restored controls, so it reads "Computed with
    /// different …" instead of current. Peaks are judged by their own
    /// parameters alone; a product derived from them (strain, orientations, …)
    /// whose own keys happen to agree is still not current — its run is off the
    /// path — so it reads as "no longer part of the recipe" (nil). A kind with
    /// no settings signature (phase mapping, groups; `lineagePathOnlySignature`)
    /// is judged by the path alone: its run, when active; nil otherwise.
    ///
    /// The step also carries the calibration nodes the run consumed
    /// (`lineageCalibrationSignatures`), so a re-fit, a typed value or a new
    /// calibration after the run reads "Computed with different … calibration".
    ///
    /// DPC's point is the one of the field in memory, not the record's: a promoted recipe has it in the rehearsal's pixels, and a
    /// reopened session holds no field and does not put the detector back, so there the point is not compared.
    func recordedReplayStep(for mode: AnalysisMode) -> SessionReplayRecord.Step? {
        guard mode == .dpc, let step = recordedStep(for: mode) else { return recordedStep(for: mode) }
        return SessionReplayRecord.Step(kind: step.kind, parameters: withPointOfHeldField(step.parameters), recorded: step.recorded)
    }

    /// A DPC run's parameters with the point of the field in memory in place of the recorded one.
    func withPointOfHeldField(_ parameters: [String: String]) -> [String: String] {
        let measured = comField == nil ? [:] : dpc.reference?.replayParameters ?? [:]
        return parameters.filter { !DPCReference.pointKeys.contains($0.key) }
            .merging(measured.filter { DPCReference.pointKeys.contains($0.key) }) { _, point in point }
    }

    private func recordedStep(for mode: AnalysisMode) -> SessionReplayRecord.Step? {
        let active = ProductWorkflow.recordedReplayStep(for: mode, in: replay.record.steps)
        guard let kind = mode.replayKind, let producer = lineageProducer(ofKind: kind) else { return active }
        let calibration = lineageCalibrationSignatures(ofKind: kind)?.recorded ?? [:]
        func withCalibration(_ s: SessionReplayRecord.Step) -> SessionReplayRecord.Step {
            SessionReplayRecord.Step(kind: s.kind, parameters: s.parameters.merging(calibration) { _, new in new },
                                     recorded: s.recorded)
        }
        let step = withCalibration(SessionReplayRecord.Step(kind: producer.kind, parameters: producer.parameters,
                                                            recorded: producer.recorded))
        guard let activeNode = replay.lineage.activeNodes().first(where: { $0.kind == kind }) else {
            return active   // the kind left the path (nil)
        }
        if activeNode.id == producer.id { return active.map(withCalibration) ?? step }
        if mode == .disks { return step }
        return ProductWorkflow.stalenessVerdict(
            recordedStep: step, currentSignature: currentReplaySignature(for: mode),
            hasProduct: true) == .current ? nil : step
    }

    /// `ProductWorkflow.pathOnlySignature` for a task whose kind lives only in
    /// the lineage and has no settings signature, when the lineage knows the
    /// run that made its product; nil otherwise (no comparison possible —
    /// current, as before the lineage).
    func lineagePathOnlySignature(for mode: AnalysisMode) -> [String: String]? {
        guard let kind = mode.replayKind, SessionReplay.lineageOnlyProductKinds.contains(kind),
              lineageProducer(ofKind: kind) != nil else { return nil }
        return ProductWorkflow.pathOnlySignature
    }

    /// What current settings would record for a task (`settingsReplaySignature`),
    /// plus — when the lineage knows the run that made its product — the
    /// calibration node of each kind that run consumed, as it stands now.
    /// A nil settings signature (ACOM before a model resolves) still carries the
    /// calibration: a changed calibration is a fact whatever the settings.
    func currentReplaySignature(for mode: AnalysisMode) -> [String: String]? {
        let settings = settingsReplaySignature(for: mode)
        guard let kind = mode.replayKind,
              let calibration = lineageCalibrationSignatures(ofKind: kind)?.current else { return settings }
        return (settings ?? [:]).merging(calibration) { _, new in new }
    }

    /// The calibration a task's product stood on (`recorded`) and the one in
    /// force now (`current`), one key per calibration kind its run lists
    /// (`SessionLineage.calibrationUses`), valued by node id or "none". Nil when
    /// no run of this session is known to have made the product. The keys read
    /// in the stale sentence ("Computed with different origin calibration").
    /// Rotation has no node and needs none: strain presents in the scan frame
    /// from the current rotation at every display, and ACOM, phase mapping do
    /// not read it.
    func lineageCalibrationSignatures(ofKind kind: String)
        -> (recorded: [String: String], current: [String: String])? {
        guard let producer = lineageProducer(ofKind: kind) else { return nil }
        let uses = replay.lineage.calibrationUses(of: producer)
        guard !uses.isEmpty else { return nil }
        var recorded: [String: String] = [:], current: [String: String] = [:]
        for use in uses {
            let key = Self.calibrationKey(forKind: use.kind)
            recorded[key] = use.used ?? "none"
            current[key] = use.active ?? "none"
        }
        return (recorded, current)
    }

    // MARK: - The task row's verdict

    /// Whether this task holds its product in memory — only for the tasks with
    /// an unambiguous retained product. Virtual imaging and DPC share the single
    /// scalar result slot, so "has produced" is read from the recipe record — it
    /// survives the slot being replaced and resets with the dataset.
    func taskHasProduct(_ mode: AnalysisMode) -> Bool {
        switch mode {
        case .disks: resultPresentation.braggVectors != nil
        case .strain: strain.map != nil
        case .acom: acomSession.hasOrientationMap
        case .virtualDetector: replay.record.steps.contains { $0.kind == "virtual_detector" }
        case .dpc: replay.record.steps.contains { $0.kind == "dpc" }
        case .diffractionGroups: diffractionGroups.result != nil
        case .phaseMapping: phaseMapping.map != nil
        // Parallax holds its run from the preprocess on (every later stage stands on it); single-slice ptychography holds
        // its reconstruction. Both record a step and carry a signature, so the row judges them like any other task.
        case .ptychography: phaseContrast.parallaxPreprocess != nil
        case .singleslicePtychography: phaseContrast.singleslicePtychography != nil
        }
    }

    /// The sidebar task row's verdict. The task's in-memory product is judged
    /// first (`recordedReplayStep`, `currentReplaySignature`). With none, a map
    /// of this task restored from the session file and on screen is judged by
    /// the run it names (`lineage_step`), on the path alone: current while that
    /// run is the active run of its kind and the calibration it consumed is
    /// still in force; "no longer part of the recipe" when the run left the
    /// path; "Computed with different … calibration" when a calibration it
    /// read was replaced. Its settings are not compared: a reopened session
    /// does not put the run's controls back, so a comparison would read every
    /// restored map stale. A restored map that names no run (an older file)
    /// has nothing to be judged by and reads current, as the lineage pane
    /// marks nothing stale for it. Virtual imaging and DPC keep the record
    /// rule (`taskHasProduct` reads the adopted recipe), as before.
    func taskProductState(for mode: AnalysisMode) -> TaskProductState {
        if taskHasProduct(mode) {
            return ProductWorkflow.productState(
                for: mode, hasProduct: true,
                recordedStep: recordedReplayStep(for: mode),
                currentSignature: currentReplaySignature(for: mode))
        }
        // Not disks: a restored Bragg map whose peaks this session refused
        // (`braggVectors` nil) must not read current. Precipitate objects are
        // judged by their own kind's run, under the phase-mapping row.
        guard mode != .disks,
              let product = resultPresentation.product, product.origin == .restoredFromSidecar,
              AnalysisMode.owning(productKind: product.kind) == mode,
              let kind = SessionLineage.lineageKind(forProductKind: product.kind) else { return .none }
        guard let node = lineageNode(named: product.provenance["lineage_step"], kind: kind) else {
            return .current
        }
        return outOfDateReason(of: node).map { .stale(reason: $0) } ?? .current
    }

    /// Why a recorded run no longer stands: it left the path, or a calibration it consumed was replaced. nil while it stands. Judged on
    /// the lineage alone, whatever its task's controls say now.
    private func outOfDateReason(of node: SessionLineage.Node) -> String? {
        guard replay.lineage.activeNodes().contains(where: { $0.id == node.id }) else { return ProductWorkflow.staleReason(changedKeys: []) }
        let changed = replay.lineage.calibrationUses(of: node).filter(\.changed).map { Self.calibrationKey(forKind: $0.kind) }.sorted()
        return changed.isEmpty ? nil : ProductWorkflow.staleReason(changedKeys: changed)
    }

    /// Why the map on screen no longer stands on what is in force: the origin, the ellipse or the Q scale its run read was replaced, or
    /// the run left the recipe (disks found again, a rewind). nil while it does, when no recorded run stands behind it, and when only a
    /// control of its task moved since: its numbers still hold, and the task's row says what changed. The title line, the inspector and
    /// the agent door say this one sentence, so a map measured about another centre does not stand there as quantitative (#576).
    var displayedResultOutOfDate: String? {
        displayedProduct.flatMap(run(behind:)).flatMap(outOfDateReason(of:))
    }

    /// The recorded run a displayed map stands on, of the kinds whose numbers move with the calibration. Every live picture of the phase room is
    /// judged by the phase map it is drawn from, the one the window holds: the objects' own run can name another map, and after
    /// a changed setting on a map that has left the recipe they name no run at all (#625).
    private func run(behind product: DisplayedProduct) -> SessionLineage.Node? {
        if product.origin == .computed, PhaseResultPicture(productKind: product.kind) != nil { return lineageProducer(ofKind: "phase_mapping") }
        guard let kind = SessionLineage.lineageKind(forProductKind: product.kind),
              let run = lineageNode(named: product.provenance["lineage_step"], kind: kind) else { return nil }
        if SessionLineage.calibrationJudgedKinds.contains(kind) { return run }
        guard kind == "precipitate_objects" else { return nil }
        let map = run.inputs?.first { $0.role == "phases" }.flatMap { lineageNode(named: $0.step, kind: "phase_mapping") }
        return map ?? run
    }

    /// The word a calibration kind reads as in the stale sentence.
    static func calibrationKey(forKind kind: String) -> String {
        switch kind {
        case "calibration_origin": "origin calibration"
        case "calibration_ellipse": "ellipse calibration"
        case "calibration_q": "Q calibration"
        default: kind
        }
    }

    // MARK: - Rewind (R4, phase L4)

    /// What the probe kernel must be for a restored detection.
    private enum KernelRestore {
        /// The live kernel is the recorded one (or none exists yet and the run will build it).
        case keep
        /// The recorded run used the synthetic kernel and a measured one is loaded.
        case rebuildSynthetic
    }

    /// One control write a rewind will make, parsed and checked BEFORE any write.
    private enum RewindRestore {
        case virtualDetector(shape: VirtualShapeMode, aperture: Aperture)
        /// The point a DPC run was measured about without an origin.
        case detectorCentre(DPCReference.Point)
        case diskDetection(DiskDetectionParams, detector: ReplayStepPlan.DiskDetectorReplay, kernel: KernelRestore)
        case strain(ReplayStepPlan.StrainReplayPlan)
        case acom(ReplayStepPlan.ACOMReplayPlan)
        case ptychography(ReplayStepPlan.PtychographyReplayPlan)
        case ellipse(a: Double, b: Double, thetaDegrees: Double, provenance: CalibrationValueProvenance?)
        case qScale(size: Double, units: String?, provenance: CalibrationValueProvenance?)
        /// A Clear Calibration node: no ellipse / no Q scale.
        case clearEllipse
        case clearQScale
    }

    /// Rewind to run `step` (ADR 047 R4 and its L4 amendment): put the settings
    /// of every run the rewind puts on (or brings back onto) the path into the
    /// live controls, make the active path its ancestry plus the descendants
    /// wholly on it plus the nodes other kinds hold now, and stop. Products that
    /// are now off the path read stale (`recordedReplayStep`); NOTHING is
    /// deleted and NOTHING recomputes — Run does that, and rewinding back is
    /// always possible. Returns nil when it rewound, otherwise the refusal
    /// sentence; every refusal is decided before the first control changes.
    ///
    /// Restored with the detection parameters: the probe kernel (a synthetic one
    /// is rebuilt; a measured one cannot be, and refuses). Not restored, and
    /// said so in the pane: origin calibration (only its mean is recorded, not
    /// the per-position fit), and the settings of phase mapping, objects and
    /// diffraction groups (their panels own them). A calibration whose live
    /// value already equals the recorded one is left untouched — the recorded
    /// text is a rounding of the value, and writing it back would change the
    /// last bits of an unchanged calibration.
    ///
    /// Re-running stale steps is deliberately not offered: `ReplayPlanner` /
    /// `executeReplay` is the promote path — it suppresses recording (the run
    /// would leave a product with no node), reopens at full extent and holds the
    /// Mac awake. Stale steps are re-run from their own tasks.
    @discardableResult
    func rewindLineage(to step: String) async -> String? {
        func refuse(_ reason: String) -> String {
            statusText = "Rewind refused — \(reason)"
            return reason
        }
        guard hasDataset, !datasetSession.isLoading, !isBusy, !replayRun.isRunning else {
            return refuse("wait for the running operation to finish, then rewind.")
        }
        let plan: SessionLineage.Rewind
        switch replay.lineage.rewindPlan(to: step) {
        case .failure(let refusal): return refuse(refusal.description)
        case .success(let value): plan = value
        }

        // 1. Every check, no write.
        var restores: [RewindRestore] = []
        for id in plan.restore {
            guard let node = replay.lineage.node(id: id) else { continue }
            switch preparedRestore(of: node) {
            case .failure(let failure): return refuse(failure.reason)
            case .success(let restore): if let restore { restores.append(restore) }
            }
        }
        // The ACOM scale guard, as replay applies it: matching at another scale
        // gets every orientation wrong with nothing to catch it. A Q scale this
        // same rewind restores counts as the scale that will be in force.
        var expectedScale = acomScaleSemantics.invAngstromPerPixel
        for restore in restores {
            switch restore {
            case .qScale(let size, let units, _):
                let wavelength = calibrationSession.acceleratingVoltage.flatMap {
                    DPC.electronWavelengthAngstrom(voltageKV: $0)
                }
                if let physical = CalibrationUnitConversion.reciprocalInvAngstromPerPixel(
                    value: size, units: units, wavelengthAngstrom: wavelength) {
                    expectedScale = physical
                }
            case .clearQScale:
                // No Q: ACOM matches on the exploratory scale (`acomScaleSemantics`).
                expectedScale = acomSession.exploratoryScale
            default:
                break
            }
        }
        for case .acom(let acomPlan) in restores {
            let recorded = acomPlan.scaleInvAngstromPerPixel
            guard acomPlan.agrees(withScaleInForce: expectedScale) else {
                return refuse(String(
                    format: "the recorded ACOM run matched at %.6g Å⁻¹/px but the scale in force would be %.6g Å⁻¹/px — matching at another scale gets orientations wrong with nothing to catch it, so recalibrate Q to the recorded value, then rewind.",
                    recorded, expectedScale))
            }
        }

        // 2. The refusals only applying can know, and the kernel.
        let epoch = datasetSession.epoch
        for case .diskDetection(_, let detector, _) in restores {
            if let reason = await learnedDetection.replayRefusal(for: detector) {
                return refuse("the recorded disk detection cannot be restored — \(reason)")
            }
        }
        guard datasetSession.epoch == epoch else { return refuse("the dataset changed.") }
        for case .diskDetection(_, _, .rebuildSynthetic) in restores {
            await generateProbeKernel()
            guard datasetSession.epoch == epoch else { return refuse("the dataset changed.") }
        }

        // 3. Write, farthest ancestor first, the target, then what came back.
        for restore in restores {
            switch restore {
            case .virtualDetector(let shape, let recorded):
                resultPresentation.virtualShape = shape
                aperture = recorded
            case .detectorCentre(let point):
                aperture.centerX = point.x
                aperture.centerY = point.y
            case .diskDetection(let params, _, _):
                diskDetection.diskParams = params
            case .strain(let strainPlan):
                applyStrainControls(strainPlan)
            case .acom(let acomPlan):
                _ = selectReplayMaterial(acomPlan)   // checked resolvable above
                acomSession.scope = acomPlan.scope
                acomSession.quality = acomPlan.quality
            case .ptychography(let ptychographyPlan):
                // The task's controls and the probe radius, as the replay puts them back (`executeReplay`). The calibration it ran with is not a control and stays as it is now.
                ptychography.apply(ptychographyPlan.settings)
                restorePtychographyProbeRadius(ptychographyPlan.probeRadiusPixels)
            case .ellipse(let a, let b, let thetaDegrees, let provenance):
                calibrationSession.calibration.ellipseA = a
                calibrationSession.calibration.ellipseB = b
                calibrationSession.calibration.ellipseTheta = thetaDegrees * .pi / 180
                // The value keeps the provenance the recorded run gave it. No
                // "restored by a rewind" label exists, and adding a case to the
                // provenance enum would reach every switch over it for a wording
                // question; an unknown recorded source leaves the current label.
                if let provenance { calibrationSession.provenance.ellipse = provenance }
                calibrationSession.lastEllipseFit = nil
                calibrationSession.ellipseFitAnywayOffer = nil
                if navigation.analysisMode == .disks, let vectors = resultPresentation.braggVectors,
                   let descriptor {
                    showBraggMap(vectors, descriptor: descriptor)
                }
            case .qScale(let size, let units, let provenance):
                calibrationSession.calibration.qPixelSize = size
                calibrationSession.calibration.qPixelUnits = units
                if let provenance { calibrationSession.provenance.qScale = provenance }
                phaseContrast.parallaxPreprocess = nil
                phaseContrast.parallaxAlignment = nil
                rederiveDisplayedDPCForScaleChange()
            case .clearEllipse:
                calibrationSession.calibration.ellipseA = nil
                calibrationSession.calibration.ellipseB = nil
                calibrationSession.calibration.ellipseTheta = nil
                calibrationSession.provenance.ellipse = nil
                calibrationSession.lastEllipseFit = nil
                calibrationSession.ellipseFitAnywayOffer = nil
                // As restoring an ellipse does: the Bragg map on screen is drawn with the ellipse, so it is drawn again without it.
                if navigation.analysisMode == .disks, let vectors = resultPresentation.braggVectors,
                   let descriptor {
                    showBraggMap(vectors, descriptor: descriptor)
                }
            case .clearQScale:
                calibrationSession.calibration.qPixelSize = nil
                calibrationSession.calibration.qPixelUnits = nil
                calibrationSession.provenance.qScale = nil
                phaseContrast.parallaxPreprocess = nil
                phaseContrast.parallaxAlignment = nil
                rederiveDisplayedDPCForScaleChange()
            }
        }
        replay.apply(plan)
        var status = "Rewound to \(step) — \(plan.leaving.count) run\(plan.leaving.count == 1 ? "" : "s") left the active path; nothing was deleted or recomputed"
        if plan.restore.contains(where: { replay.lineage.node(id: $0)?.kind == "calibration_origin" }) {
            status += "; origin calibration kept as it is now"
        }
        statusText = status
        return nil
    }

    private var currentLineageFrame: SessionLineage.Frame? {
        switch ReplayParameterFrame.of(loadedView.specification) {
        case .detectorIdentity: SessionLineage.Frame()
        case .detectorReduced(let bin, let crop): SessionLineage.Frame(bin: bin, crop: crop)
        case .mixed, .unknown: nil
        }
    }

    /// Provenance of a value a node recorded (`String(describing: source)` of the
    /// case), or nil for anything else.
    private func recordedProvenance(_ name: String?) -> CalibrationValueProvenance? {
        switch name {
        case "importedFile": .importedFile
        case "sessionSidecar": .sessionSidecar
        case "measuredInApp": .measuredInApp
        case "manual": .manual
        case "mixed": .mixed
        case "fitAnyway": .fitAnyway
        default: nil
        }
    }

    /// The probe kernel a restored detection needs, judged against the one
    /// loaded. The kernel is a detection parameter (`kernel_source`,
    /// `kernel_mode`, `kernel_probe_path` are in the recorded step and in the
    /// staleness signature). A synthetic one can be rebuilt from the calibrated
    /// probe radius; a file's own probe is reproducible only if it is loaded; a
    /// kernel measured from a vacuum ROI or a separate scan is not stored anywhere.
    private func kernelRestore(for p: [String: String]) -> Result<KernelRestore, RewindFailure> {
        let source = p["kernel_source"], mode = p["kernel_mode"], path = p["kernel_probe_path"] ?? ""
        func matches(_ live: ProbeKernel) -> Bool {
            live.source.provenanceID == source && (mode == nil || live.mode.provenanceID == mode)
                && (live.probePath ?? "") == path
        }
        func refused(_ reason: String) -> Result<KernelRestore, RewindFailure> {
            .failure(RewindFailure(reason: reason))
        }
        switch source {
        case "synthetic":
            guard let live = probeKernel else { return .success(.keep) }   // the run builds it
            if matches(live) { return .success(.keep) }
            guard let radius = calibrationSession.calibration.probeRadius, let d = descriptor else {
                return refused("the recorded disk detection used the synthetic probe kernel, but a measured kernel is loaded and the probe radius needed to rebuild the synthetic one is not known — calibrate the origin first.")
            }
            guard let rebuilt = ProbeKernel.synthetic(radius: radius, qy: d.qy, qx: d.qx),
                  mode == nil || rebuilt.mode.provenanceID == mode else {
                return refused("the recorded disk detection used the synthetic probe kernel, which cannot be rebuilt here in the recorded mode.")
            }
            return .success(.rebuildSynthetic)
        case "measured_file_probe":
            if let live = probeKernel, matches(live) { return .success(.keep) }
            return refused("the recorded disk detection used the probe image stored in the file (\(path)), and that kernel is not the one loaded — choose Use File's Probe under Disk detection, then rewind.")
        case "measured_roi", "measured_vacuum_scan":
            let what = source == "measured_roi" ? "a vacuum region of the scan" : "a separate vacuum scan"
            return refused("the recorded disk detection used a probe kernel measured from \(what). That kernel is not stored, so a rewind cannot put it back, and detecting again with another kernel would not reproduce the run.")
        default:
            return .success(.keep)   // an unknown or missing source: `ReplayPlanner.parse` names it
        }
    }

    /// The write a node's settings call for (nil: nothing to write — the kind has
    /// no restorable control, or the live value already is the recorded one), or
    /// why it cannot be made.
    private func preparedRestore(of node: SessionLineage.Node) -> Result<RewindRestore?, RewindFailure> {
        let name = "\(node.id) (\(node.kind))"
        func failure(_ reason: String) -> Result<RewindRestore?, RewindFailure> {
            .failure(RewindFailure(reason: "\(name) cannot be restored — \(reason)"))
        }
        func frameMatches() -> Bool { node.frame != nil && node.frame == currentLineageFrame }
        let frameReason = "it was recorded on a different detector frame than this session is on, so its pixel-valued settings would mean something else."
        var parameters = node.parameters
        var kernel = KernelRestore.keep
        if node.kind == "disk_detection" {
            switch kernelRestore(for: parameters) {
            case .failure(let failure): return .failure(RewindFailure(reason: "\(name) cannot be restored — \(failure.reason)"))
            case .success(let decided): kernel = decided
            }
            // The kernel is decided above, in a rewind's words; `parse`'s own
            // refusal of a measured kernel is replay's ("on the promoted view").
            if parameters["kernel_source"] != nil { parameters["kernel_source"] = "synthetic" }
        }
        let step = SessionReplayRecord.Step(kind: node.kind, parameters: parameters, recorded: node.recorded)
        let p = node.parameters
        switch node.kind {
        case "virtual_detector", "disk_detection", "strain", "acom", "ptychography":
            let plan: ReplayStepPlan
            switch ReplayPlanner.parse(step) {
            case .failure(let refusal): return failure(refusal.reason)
            case .success(let parsed): plan = parsed
            }
            if plan.usesDetectorFrameParameters, !frameMatches() { return failure(frameReason) }
            switch plan {
            case .virtualDetector(let shape, let recorded):
                return .success(.virtualDetector(shape: shape, aperture: recorded))
            case .diskDetection(let params, let detector):
                return .success(.diskDetection(params, detector: detector, kernel: kernel))
            case .strain(var strainPlan):
                // A manual run recorded the basis it indexed with; the resolved
                // lattice in the step is what it found. Run again from the first.
                if strainPlan.manualBasis != nil,
                   let g1x = p["input_g1_x"].flatMap(Float.init), let g1y = p["input_g1_y"].flatMap(Float.init),
                   let g2x = p["input_g2_x"].flatMap(Float.init), let g2y = p["input_g2_y"].flatMap(Float.init),
                   [g1x, g1y, g2x, g2y].allSatisfy(\.isFinite) {
                    strainPlan.manualBasis = .init(g1x: g1x, g1y: g1y, g2x: g2x, g2y: g2y)
                }
                return .success(.strain(strainPlan))
            case .acom(let acomPlan):
                if let reason = replayMaterialRefusal(acomPlan) { return failure(reason) }
                return .success(.acom(acomPlan))
            case .ptychography(let ptychographyPlan):
                return .success(.ptychography(ptychographyPlan))
            case .dpc, .parallax:
                return .success(nil)
            }
        case "calibration_ellipse" where p["source"] == Self.clearedCalibrationValue:
            return .success(calibrationSession.calibration.ellipseA == nil ? nil : .clearEllipse)
        case "calibration_q" where p["source"] == Self.clearedCalibrationValue:
            return .success(calibrationSession.calibration.qPixelSize == nil ? nil : .clearQScale)
        case "calibration_ellipse":
            guard let a = p["a_px"].flatMap(Double.init), let b = p["b_px"].flatMap(Double.init),
                  let theta = p["theta_deg"].flatMap(Double.init),
                  a.isFinite, b.isFinite, theta.isFinite, a > 0, b > 0, a >= b else {
                return failure("its recorded ellipse is not a valid ellipse.")
            }
            let live = calibrationSession.calibration
            if let la = live.ellipseA, let lb = live.ellipseB, let lt = live.ellipseTheta,
               String(la) == p["a_px"], String(lb) == p["b_px"], String(lt * 180 / .pi) == p["theta_deg"] {
                return .success(nil)   // already this ellipse
            }
            if !frameMatches() { return failure(frameReason) }
            return .success(.ellipse(a: a, b: b, thetaDegrees: theta, provenance: recordedProvenance(p["source"])))
        case "calibration_q":
            guard let size = p["q_pixel_size"].flatMap(Double.init), size.isFinite, size > 0 else {
                return failure("its recorded reciprocal-pixel size is not a valid size.")
            }
            let live = calibrationSession.calibration
            if let liveSize = live.qPixelSize, String(liveSize) == p["q_pixel_size"],
               live.qPixelUnits == p["q_units"] {
                return .success(nil)   // already this scale
            }
            if !frameMatches() { return failure(frameReason) }
            return .success(.qScale(size: size, units: p["q_units"], provenance: recordedProvenance(p["source"])))
        case "dpc":
            // A run of 5.6.0 or older names no point, and one on another detector view names it in other pixels: nothing to put back.
            guard dpcPointIsTheDetectorsCentre, frameMatches(), case .success(.dpc(let reference)) = ReplayPlanner.parse(step),
                  let point = reference.point else { return .success(nil) }
            return .success(.detectorCentre(point))
        default:
            // Origin calibration (only its mean is recorded), phase mapping,
            // objects, diffraction groups, unknown kinds: no control to restore.
            return .success(nil)
        }
    }
}

private struct RewindFailure: Error {
    let reason: String
}
