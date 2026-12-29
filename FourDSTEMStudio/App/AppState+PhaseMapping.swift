//
//  AppState+PhaseMapping.swift
//  Role: the only writer of `PhaseMappingProduct` — build the reference
//        library, run the matcher over the detected Bragg vectors, publish the
//        phase map and its distance companion.
//
//  Why this is a post-processing pass and not a pipeline: `BraggVectors` is
//  computed once per scan and already shared by strain and ACOM. Thronsen et
//  al. call accurate peak finding "perhaps most challenging" and "the most
//  computationally intensive step" of vector matching; here it is already paid
//  for, gated, and sub-pixel refined. That is the deviation worth making
//  (`docs/v3-phase-mapping-method-choice.md`).
//
//  Every product published here names its method and citation in its
//  provenance (`method`, `method_citation`) and carries an exploratory
//  quantitative status until step 3 of archived
//  `docs/v3-features.md#vector-matching` has run against Thronsen et al.'s
//  published ground truth.
//

import ShellLayout
import Foundation
#if canImport(DSTEMCore)
import DiffractoCore
import DSTEMCore
import DSTEMSession
#endif
import simd
import DiffractoOrientation

extension AppState {

    /// The phase list as Core's own definitions, or nil if the list is not
    /// runnable. Kept separate from `runPhaseMapping` so the settings panel can
    /// size the library without starting one.
    ///
    /// Two phases that share a name (the same structure from two CIF files, as
    /// β″ is added once per zone axis) are named by their zone axis too, so
    /// the legend, the objects and the table can tell them apart (found
    /// driving the demo cube, 2026-09-23).
    func phaseDefinitions() -> [PhaseDefinition]? {
        guard phaseMapping.runRefusal == nil else { return nil }
        return Self.phaseDefinitions(of: phaseMapping.phases)
    }

    /// The same for any phase list: a map restored from the session brings its own (#576).
    static func phaseDefinitions(of slots: [PhaseMappingSlot]) -> [PhaseDefinition] {
        let names = slots.map(\.model.displayName)
        let ids = slots.map(\.model.id)
        // A typed relationship stands for its variants in the matrix (#342): one pair as a paper writes it, the rest from the
        // matrix's symmetry about its zone axis.
        let matrixSlot = slots.first { $0.isMatrix }
        return slots.map { slot in
            let typed = slot.isMatrix ? [] : slot.orientationRelationships
            let relationships = matrixSlot.map {
                OrientationRelationshipVariants.expanded(typed, matrix: $0.model.structure, matrixZone: $0.zoneAxis)
            } ?? typed
            let shared = names.filter { $0 == slot.model.displayName }.count > 1
            let sharedID = ids.filter { $0 == slot.model.id }.count > 1
            return PhaseDefinition(
                id: sharedID ? "\(slot.model.id)@\(slot.u),\(slot.v),\(slot.w)" : slot.model.id,
                displayName: shared ? "\(slot.model.displayName) \(slot.zoneAxisText)" : slot.model.displayName,
                crystal: slot.model.structure,
                role: slot.isMatrix ? .matrix : .candidate,
                zoneAxes: [slot.zoneAxis],
                orientationRelationships: relationships,
                excitationSlabInvAngstrom: slot.excitationSlabInvAngstrom
            )
        }
    }

    /// The k range (Å⁻¹) the phase-mapping reference library and the matrix zone-axis sweep are built to: the distance
    /// from the reference origin the Bragg vectors are re-centred on to the nearest detector edge, at the matching Q
    /// scale, at most `setting` (Max |q|), and `setting` when the reach cannot be read (`OrientationPlan.kMax`).
    ///
    /// Why the detector decides it (measured 2026-10-31 on the public Al-Mg-Si demo, 0.762 Å⁻¹ to the edge, with the
    /// Al-Mg-Si preset): an entry keeps its `maximumVectorsPerEntry` (48) strongest reflections, and at Max |q| 1.6 Å⁻¹
    /// 14 of the end-on β″ [010] entry's 48 and 22 of the β″ [001] entry's 48 lie beyond the detector, in place of
    /// reflections it records. The known-variants rule scores every surviving vector by its nearest reference, so a
    /// recorded reflection the entry lacks scores as a miss: all 96 end-on β″ positions came back "not indexed", and 50
    /// matrix positions too; at the detector's reach all 96 are β″ [010] and those 50 matrix. Lifting the cap instead
    /// finds the 96 but labels the whole [111] grain β″ (2250 positions), so the cap stays. The matrix challenge
    /// builds from the same range (`library.settings`), so it too stops at the detector.
    ///
    /// Not covered: the reach is read from the one mean reference origin, without the ellipse correction; with a
    /// fitted origin map a position whose own origin drifts can record a little beyond the library on one side.
    func phaseLibraryKMax(setting: Double, origin: (x: Float, y: Float), descriptor: DatasetDescriptor) -> Double {
        OrientationPlan.kMax(originX: Double(origin.x), originY: Double(origin.y),
                             detectorColumns: descriptor.qx, detectorRows: descriptor.qy,
                             invAngstromPerPixel: acomScaleSemantics.invAngstromPerPixel, maximum: setting)
    }

    /// The matching settings with "Ignore peaks beyond" held to the reference library's reach (mac4DSTEM#221).
    ///
    /// The library is built to the nearest detector edge (`phaseLibraryKMax`), but a square detector records out to its
    /// corners, 1.4 times as far. A peak out there has no reference in any entry, so it can only count as unexplained: on a
    /// 66 px SPED scan (Zenodo 10.5281/zenodo.2652906) the Al 400 spots in the corners made every position "not indexed"
    /// (matrix 0 of 160,000; with the cut at the reach, matrix 153,164 and the β″ needles). 0 ("the detector's edge") and
    /// anything beyond the reach become the reach; a smaller setting stands. Thronsen et al. cut their peaks the same way
    /// (their step 3: 0.68 Å⁻¹ against a library to 0.70).
    nonisolated static func matchingWithinLibraryReach(_ settings: PhaseVectorSettings, libraryKMaxInvAngstrom reach: Double) -> PhaseVectorSettings {
        guard reach.isFinite, reach > 0 else { return settings }
        var out = settings
        if !(settings.maximumVectorInvAngstrom > 0) || settings.maximumVectorInvAngstrom > reach {
            out.maximumVectorInvAngstrom = reach
        }
        return out
    }

    /// Human-readable reason a `PhaseReferenceLibrary.Failure` happened.
    /// Every arm names a number or a phase, because "could not build the
    /// library" tells a user nothing they can act on.
    static func phaseLibraryFailureMessage(_ failure: PhaseReferenceLibrary.Failure) -> String {
        switch failure {
        case .unsupportedElements(let phase, let z):
            let symbols = z.map { Element.symbol(forAtomicNumber: $0) ?? "Z\($0)" }
            return "\(phase) contains \(symbols.joined(separator: ", ")), "
                + "for which this app has no electron scattering factors."
        case .structureRefused(let phase, let reason):
            return "\(phase) cannot be used: \(reason)"
        case .degenerateZoneAxis(let phase):
            return "\(phase)'s zone axis is [0 0 0], which names no direction."
        case .noVisibleReflections(let phase):
            return "\(phase) has no reflection above the visibility cut at any "
                + "sampled orientation. Raise Max |q| or lower the minimum intensity; the library also stops "
                + "at the detector's edge as seen from the origin, so check the origin and the Q scale."
        case .libraryTooLarge(let requested, let limit):
            return "That would build \(requested) reference orientations against a "
                + "limit of \(limit). Increase the in-plane step, or raise the limit."
        case .matrixPhaseNotUnique(let count):
            return count == 0 ? "Mark one phase as the matrix."
                              : "Exactly one phase can be the matrix; \(count) are marked."
        case .noCandidatePhases:
            return "Add a candidate phase to look for."
        }
    }

    /// Map every scan position to a phase, or to "not indexed".
    @discardableResult
    /// The status line of a finished phase map: every position of the scan is in one of its counts, so the line adds up
    /// (the positions without a detected disk were left out, and "151 + 2897 + 0" was 24 short of 3,072 on the demo).
    static func phaseMapStatusLine(_ map: PhaseMap, detail: PhaseMapPresentation.RunDetail? = nil,
                                   locale: Locale = .autoupdatingCurrent) -> String {
        let phases = map.phaseCounts.enumerated()
            .filter { $0.offset != map.matrixPhaseIndex && $0.element > 0 }
            .map { (name: map.phaseNames[$0.offset], count: $0.element) }
        return phaseMapStatusLine(phases: phases, matrix: map.count(of: .matrix), notIndexed: map.count(of: .notIndexed),
                                  noPeaks: PhaseMapPresentation.noPeaksCount(map, detail: detail), locale: locale)
    }

    nonisolated static func phaseMapStatusLine(phases: [(name: String, count: Int)], matrix: Int, notIndexed: Int, noPeaks: Int,
                                               locale: Locale = .autoupdatingCurrent) -> String {
        func n(_ value: Int) -> String { CalibrationUnitConversion.displayCount(value, locale: locale) }
        let found = phases.map { "\($0.name) \(n($0.count))" }.joined(separator: ", ")
        return "Phase map: \(found.isEmpty ? "no candidate phase found" : found), matrix \(n(matrix)), not indexed \(n(notIndexed))"
            + (noPeaks > 0 ? ", no peaks \(n(noPeaks))" : "")
    }

    /// `region` restricts a structures run to a rectangle of the scan (#332, the agent door's `map_phases_in_region`).
    func runPhaseMapping(region: PhaseMapRegion? = nil) async -> AnalysisRunOutcome {
        guard let descriptor else { return .failed("Open a dataset first.") }
        // First, as in strain and ACOM: peaks the current settings did not
        // produce must not be matched (mac4DSTEM#69). A caller that skips the
        // disabled button (replay, a test) reaches this.
        if diskDetectionSettingsAreStale {
            let reason = Self.phaseMappingStaleDisksRefusal
            statusText = reason
            return .failed(reason)
        }
        if let refusal = phaseMapping.runRefusal { return .failed(refusal) }
        guard let rawVectors = resultPresentation.braggVectors else {
            return .failed("Detect Bragg disks first — phase mapping matches the "
                           + "peaks disk detection finds, it does not find its own.")
        }
        // The same prerequisite `ProductWorkflow.prerequisiteItems` states,
        // enforced here too: a caller that skips the button (replay, a test)
        // must not get the silent all-"not indexed" map the owner got on an
        // uncalibrated cube (drive 2026-09-24).
        if let refusal = phaseMappingQScaleRefusal ?? phaseMappingOriginRefusal {
            statusText = refusal
            return .failed(refusal)
        }
        // Orientations found from the structures (mac4DSTEM#184): the same refusals above, another method below.
        if phaseMapping.orientationSource == .structures {
            return await runPhaseMappingFromStructures(region: region)
        }
        if region != nil { return .failed(Self.phaseMapRegionNeedsStructures) }
        // Grains and phases, no matrix (#252): the same refusals above, the best phase per position below.
        if phaseMapping.orientationSource == .grains {
            return await runPhaseMappingGrains()
        }
        guard let definitions = phaseDefinitions() else {
            return .failed(phaseMapping.runRefusal ?? "The phase list is not runnable.")
        }

        let referenceSettings = phaseMapping.reference
        let matchSettings = phaseMapping.matching
        let phaseSignature = phaseMapping.phaseSignature
        let setup = phaseMappingSetupRecord   // the list may be edited while the matcher runs

        let calibrated = calibratedBraggVectors(rawVectors, descriptor: descriptor)
        let origin = calibrated.origin.point
        // The library is built to the detector's reach, at most Max |q| (`phaseLibraryKMax`).
        var librarySettings = referenceSettings
        librarySettings.kMaxInvAngstrom = phaseLibraryKMax(setting: referenceSettings.kMaxInvAngstrom,
                                                           origin: origin, descriptor: descriptor)

        // Taken with the vectors above, before the awaits: a calibration
        // edited while the matcher runs must not be recorded as the run's.
        let calibrationStamp = PhaseMappingProduct.CalibrationStamp(
            calibration: calibrationSession.calibration, referenceOrigin: origin)
        let scale = acomScaleSemantics
        // Read on the main actor, before the detach below (AppState.swift's
        // disk-detection progress closure and learnedRef/learnedThreshold
        // extraction are the same pattern): ACOMScaleSemantics is
        // MainActor-isolated by the module's default isolation, so its
        // member access cannot cross into Task.detached — only the plain
        // Double can.
        let invAngstromPerPixel = scale.invAngstromPerPixel

        let cancellation = beginCancellableOperation(
            "Phase mapping", status: "Building the reference orientations…", totalUnits: calibrated.vectors.peaks.count)
        defer { finishCancellableOperation(cancellation) }
        let epoch = datasetSession.epoch

        // Off the main thread: every phase at every in-plane step is simulated here (#575).
        let builtSettings = librarySettings
        let library: PhaseReferenceLibrary
        do {
            library = try await Task.detached(priority: .userInitiated) {
                try PhaseReferenceLibrary.build(phases: definitions, settings: builtSettings, isCancelled: { cancellation.isCancelled })
            }.value
        } catch is CancellationError {
            return .cancelled
        } catch {
            guard epoch == datasetSession.epoch else {
                return .failed("The dataset changed while phase mapping was running.")
            }
            let reason = (error as? PhaseReferenceLibrary.Failure).map(Self.phaseLibraryFailureMessage) ?? Self.errorDetail(error)
            statusText = reason   // the status line says "Building…" by now, so the reason is not shown for us
            return .failed(reason)
        }
        guard epoch == datasetSession.epoch else {
            return .failed("The dataset changed while phase mapping was running.")
        }
        guard !cancellation.isCancelled else { return .cancelled }
        updateCancellableOperation(
            cancellation, progress: 0,
            status: "Matching \(calibrated.vectors.peaks.count) patterns against \(library.entries.count) reference orientations…")

        let progress: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { @MainActor [weak self] in
                guard let self, self.isCurrentOperation(cancellation) else { return }
                self.updateCancellableOperation(
                    cancellation, progress: fraction,
                    status: "Matching patterns…")
            }
        }

        // Detached for the same reason `runDiffractionGroups` is: the matcher
        // is `nonisolated` but not `async`, and calling it inline would run a
        // whole-scan nearest-neighbour search on the main actor.
        let scan = calibrated.vectors.phaseScan
        let scanWidth = calibrated.vectors.scanWidth, scanHeight = calibrated.vectors.scanHeight
        // The matcher's settings with the peaks cut at the library's reach (`matchingWithinLibraryReach`); the run record
        // keeps the user's own settings.
        let reachSettings = Self.matchingWithinLibraryReach(matchSettings, libraryKMaxInvAngstrom: librarySettings.kMaxInvAngstrom)
        let result = await Task.detached(priority: .userInitiated) {
            PhaseVectorMatcher.map(
                scan: scan, scanWidth: scanWidth, scanHeight: scanHeight,
                library: library, settings: reachSettings,
                originX: origin.x, originY: origin.y,
                invAngstromPerPixel: invAngstromPerPixel,
                progress: progress, isCancelled: { cancellation.isCancelled }
            )
        }.value

        guard epoch == datasetSession.epoch else {
            return .failed("The dataset changed while phase mapping was running.")
        }
        guard let map = result else { return .cancelled }

        let worstChance = library.candidateEntryIndices
            .map {
                library.entries[$0].chanceMatchFraction(
                    pairRadius: matchSettings.pairRadiusInvAngstrom,
                    accessibleRadius: librarySettings.kMaxInvAngstrom)
            }
            .max() ?? 0
        let matrixDegrees = map.matrixEntryIndex >= 0
            ? library.entries[map.matrixEntryIndex].inPlaneRotationRad * 180 / .pi : .nan

        phaseMapping.publish(map, ranWith: PhaseMappingProduct.RunRecord(
            phaseSignature: phaseSignature,
            reference: referenceSettings,
            matching: matchSettings,
            libraryEntryCount: library.entries.count,
            matrixEntryIndex: map.matrixEntryIndex,
            matrixInPlaneDegrees: matrixDegrees,
            worstChanceMatchPercent: 100 * worstChance,
            invAngstromPerPixel: scale.invAngstromPerPixel,
            qScaleIsPhysical: scale.provenance.isPhysical,
            peakCount: rawVectors.totalPeakCount,
            calibration: calibrationStamp,
            libraryKMaxInvAngstrom: librarySettings.kMaxInvAngstrom,
            // Each candidate with the slab its entries were built with (its own, else the library's), as a structures run
            // records them (#408): the run said nothing about the slab in typed-zones mode, which read as "ignored".
            excitationSlabs: definitions.filter { $0.role == .candidate }.map {
                "\($0.displayName): " + String(format: "%.3g", $0.excitationSlabInvAngstrom ?? referenceSettings.excitationSlabInvAngstrom)
            }
        ), library: library, setup: setup)
        unsavedWork.landed(.phase, disks: resultPresentation.braggVectorsRevision)

        // Recorded BEFORE the map is published, so the map names this run
        // (`lineage_step`, ADR 047 R2) — `publishProduct` reads it.
        recordPhaseMappingRun(map: map, run: phaseMapping.lastRun)
        publishPhaseMapProduct()
        await publishPrecipitateClassificationFromPhaseMap()
        statusText = Self.phaseMapStatusLine(map)
        return .published
    }

    /// The note for a reopened session whose phase-mapping run stands in the lineage while this window holds no map
    /// (`PhaseMappingProduct.savedRunNote`, #128), or nil: a map in hand, or no such run.
    var savedPhaseMappingRunNote: String? {
        guard phaseMapping.map == nil,
              let node = replay.lineage.activeNodes().last(where: { $0.kind == "phase_mapping" }) else { return nil }
        return PhaseMappingProduct.savedRunNote(parameters: node.parameters, hasPhases: !phaseMapping.phases.isEmpty)
    }

    /// The phase map itself: an RGBA image, categorical, with the legend and
    /// the numbers that produced it in provenance.
    func publishPhaseMapProduct() {
        guard let map = phaseMapping.map, let run = phaseMapping.lastRun else { return }
        let candidates = max(0, map.phaseNames.count - 1)
        // Its own room's sampling and keys whatever room is current at landing (review lane E, c1).
        let own = scanMapPersistenceMetadata(for: .phaseMapping)
        publishProduct(
            kind: "phase_map",
            displayName: PhaseMappingProduct.mapDisplayName(candidatePhases: candidates, partOfScan: run.region != nil),
            valueUnits: "phase",
            payload: .rgba(PhaseMapPresentation.image(map)),
            domain: .scan,
            sampling: ProductSampling(row: own.row, column: own.column, units: own.units),
            extraProvenance: own.provenance.merging(phaseProvenance(map: map, run: run).merging(
                ["quantitative_status": "categorical"], uniquingKeysWith: { a, _ in a })) { _, new in new },
            ownProvenanceOnly: true
        )
    }

    /// Precipitate objects from the map just published: candidate phases
    /// become `.precipitate` classes, the matrix phase `.matrix`, and every
    /// `notIndexed` / `noData` position a dedicated not-indexed label —
    /// `PhaseMapObjectsBridge`'s pure mapping, composed here with the
    /// session's own real-space pixel size (`calibrationSession`, the same
    /// calibration the scale bar draws from — `ScaleBar.footerSampling`,
    /// `AppState+ResultPresentation.swift`). Nil when the dataset carries no
    /// real-space calibration: density is then absent, never invented
    /// (`ObjectStatistics.arealDensity`'s own refusal rule).
    ///
    /// archived `docs/v3-features.md#precipitate-classification` §2 steps 5–6.
    /// `PrecipitateClassificationProduct` adds no method of its own beyond the
    /// phase map's.
    /// `records` is false for a map restored from the session: its objects are not a new run (#576).
    func publishPrecipitateClassificationFromPhaseMap(records: Bool = true) async {
        guard let map = phaseMapping.map else { return }
        // Objects cut by the region's edge and a density over part of the scan would read as the scan's own (#332).
        guard phaseMapping.lastRun?.region == nil else {
            precipitateClassification.clear()
            refreshPrecipitateJoins()
            return
        }
        let labeled = PhaseMapObjectsBridge.labeledMap(from: map)
        let calibration = calibrationSession.calibration
        let labels = labeled.labels, roles = labeled.roles
        let width = map.width, height = map.height
        let pixelSize = calibration.rPixelSize, pixelUnit = calibration.rPixelUnits
        // Off the main actor: an 8-connected flood fill per class over the
        // whole scan. A newer run or a dataset change while it computes wins
        // (`PrecipitateClassificationProduct.publish(_:ifCurrent:)`).
        let token = precipitateClassification.beginComputation()
        let outcome = await Task.detached(priority: .userInitiated) {
            Result { try PrecipitateSegmentation.classObjects(
                labels: labels, width: width, height: height, roles: roles,
                pixelSize: pixelSize, pixelUnit: pixelUnit) }
        }.value
        let objects: PrecipitateSegmentation.ClassMapObjects
        switch outcome {
        case .success(let value): objects = value
        case .failure(let refusal):
            // A refusal, said, instead of a trap (mac4DSTEM#300); the previous objects stay until a new map classifies.
            statusText = refusal.localizedDescription
            return
        }
        if precipitateClassification.publish(objects, ifCurrent: token) {
            refreshPrecipitateJoins()
            // Lineage node (ADR 047): consumes the phase map just recorded.
            if records { recordLineageRun(kind: "precipitate_objects", parameters: objectsRunParameters) }
        }
    }

    /// A refusal of the object report, said once: the report is read on every redraw, so the Output gets the sentence when it
    /// changes, after the redraw (an Output line written inside a view update would be a state change during it).
    private func sayPrecipitateReportRefusal(_ error: Error) {
        let sentence = error.localizedDescription
        guard sentence != lastPrecipitateReportRefusal else { return }
        lastPrecipitateReportRefusal = sentence
        Task { @MainActor [weak self] in self?.activityLog.record(sentence) }
    }

    /// What the objects run records: the connectivity and the reader's minimum size.
    var objectsRunParameters: [String: String] {
        var p = ["connectivity": "8", "minimum_object_area_px": String(precipitateClassification.minimumObjectAreaPx)]
        if let t = precipitateThickness, t.isUsable { p.merge(t.parameters) { $1 } }
        if let v = precipitateVariantSettings { p.merge(v.parameters) { $1 } }
        return p
    }

    /// Turns the variant run on (with its settings) or off (nil). The joins are recomputed; a standing objects run records the settings, so
    /// the sidecar carries them and replay recomputes. With no run yet they are held and recorded by the run that comes.
    func setPrecipitateVariantSettings(_ settings: VariantSettings?) {
        guard settings != precipitateVariantSettings else { return }
        assignPrecipitateVariantSettings(settings)
        refreshPrecipitateJoins()
        recordChangedObjectsRun()
    }

    /// After a sidecar's lineage is adopted: the standing objects node's variant settings are this window's.
    func restorePrecipitateVariantsFromLineage() {
        let node = replay.lineage.activeNodes().last(where: { $0.kind == "precipitate_objects" && $0.parameters["variant_or"] != nil })
        assignPrecipitateVariantSettings(node.flatMap { VariantSettings(parameters: $0.parameters) })
    }

    /// Types (or clears) the thickness behind the counts. A standing objects run records it, so the sidecar carries it and the
    /// objects CSV names it; with no run yet, or while the phase map is out of date (`recordChangedObjectsRun`), it is held and
    /// recorded by the run that comes.
    func setPrecipitateThickness(_ entry: ThicknessEntry?) {
        let usable = entry.flatMap { $0.isUsable ? $0 : nil }
        guard usable != precipitateThickness else { return }
        assignPrecipitateThickness(usable)
        recordChangedObjectsRun()
    }

    /// After a sidecar's lineage is adopted: the standing objects node's thickness is this window's thickness.
    func restorePrecipitateThicknessFromLineage() {
        let node = replay.lineage.activeNodes().last(where: { $0.kind == "precipitate_objects" && $0.parameters["thickness_nm"] != nil })
        assignPrecipitateThickness(node.flatMap { ThicknessEntry(parameters: $0.parameters) })
    }

    /// The minimum size is a parameter of the objects run (what is counted, and so
    /// what the picture dims). A picture drawn at a size the run did not record is a
    /// different run: record it before publishing, so the product names the run that
    /// drew it and an export of it edges to that run (S12; before, a redraw was
    /// published under the run of the old size). Nothing is recorded when the size
    /// is the one on record, or when no objects run stands behind the picture.
    private func recordObjectsRunIfMinimumSizeChanged() {
        guard let standing = standingObjectsRun,
              standing.parameters["minimum_object_area_px"] != objectsRunParameters["minimum_object_area_px"]
        else { return }   // (a thickness change records its own run: `setPrecipitateThickness`)
        recordChangedObjectsRun()
    }

    /// The run behind the objects this window holds.
    private var standingObjectsRun: SessionLineage.Node? {
        lineageProducer(ofKind: "precipitate_objects") ?? replay.lineage.activeNodes().first { $0.kind == "precipitate_objects" }
    }

    /// The standing objects with a changed setting are another run on the phase map they were counted from. With that map off the
    /// active path (disks detected again since, or a rewind) none is recorded, because it would name no map, or another one
    /// (#625); the objects then name no run, because none on record has their settings.
    private func recordChangedObjectsRun() {
        guard let standing = standingObjectsRun else { return }
        func map(of objects: SessionLineage.Node?) -> String? { objects?.inputs?.first { $0.role == "phases" }?.step }
        let map = map(of: lineageProducer(ofKind: "precipitate_objects")) ?? lineageProducer(ofKind: "phase_mapping")?.id ?? map(of: standing)
        guard map == nil || replay.lineage.activeNodes().contains(where: { $0.id == map }) else {
            replay.forgetProducedStep(kind: "precipitate_objects")
            return
        }
        recordLineageRun(kind: "precipitate_objects", parameters: objectsRunParameters)
    }

    /// The phase-mapping lineage node: the run's settings and phase list — the
    /// provenance both phase products carry, less the per-class counts, which
    /// are the result and not what produced it — and the CIFs the phases were
    /// imported from, by file name and content fingerprint.
    func recordPhaseMappingRun(map: PhaseMap, run: PhaseMappingProduct.RunRecord?) {
        guard let run else { return }
        var parameters = phaseProvenance(map: map, run: run)
            .filter { !$0.key.hasPrefix("count_") }
        // The setup itself, so a reopened session has its phases and settings back (#128).
        parameters[PhaseSetupRecord.lineageKey] = (phaseMapping.lastSetup ?? phaseMappingSetupRecord).jsonString
        let imported = phaseMapping.phases
            .filter { $0.model.source == .imported }
            .map { SessionLineage.External(name: $0.model.id,
                                           fingerprint: $0.model.contentFingerprint) }
        guard let id = recordLineageRun(kind: "phase_mapping", parameters: parameters, external: imported) else { return }
        // Only the newest run carries the CIF texts; an older run keeps its list and settings.
        replay.rewriteParameter(PhaseSetupRecord.lineageKey, onNodesOfKind: "phase_mapping", except: id) {
            PhaseSetupRecord.decoded(from: $0)?.withoutCIFTexts.jsonString
        }
    }

    /// After a sidecar's lineage is adopted: the standing phase-mapping run's phase list and settings are this
    /// window's (#128), with the imported structures rebuilt from the CIF texts the session file carries. Opening a
    /// dataset empties the phase list first (#294: every dataset is individual), so the guard below only keeps a list
    /// entered after the open; a setup that cannot be rebuilt whole is left out and the session log says why.
    func restorePhaseSetupFromLineage() {
        guard let json = replay.lineage.activeNodes().last(where: { $0.kind == "phase_mapping" })?
            .parameters[PhaseSetupRecord.lineageKey] else { return }
        guard let record = PhaseSetupRecord.decoded(from: json) else {
            activityLog.record(PhaseSetupRecord.Refusal.unknownSettings.description)
            return
        }
        guard phaseMapping.phases.isEmpty else {
            // The same list (the session reopened in its own window) needs no word.
            let held = PhaseSetupRecord(phases: phaseMapping.phases, reference: phaseMapping.reference,
                                        matching: phaseMapping.matching, cifSources: [:])
            if held.slots != record.withoutCIFTexts.slots {
                activityLog.record("The session's saved phase list is not applied: this window already has phases.")
            }
            return
        }
        // A phase from My Phases (#513) resolves from the library when the window does not hold it.
        switch record.restored(held: heldAndLibraryCrystalModels) {
        case .failure(let refusal):
            activityLog.record(refusal.description)
        case .success(let setup):
            applyPhaseSetup(setup, of: record)
            // The map itself follows when the session holds it (`restoreWorkingMaps`).
            activityLog.record("Phases restored from the session: "
                + SentenceList.and(setup.phases.map(\.model.displayName)) + "."
                + (sessionInventory.workingMaps.contains { $0.kind == .phase } ? "" : " Run Map Phases to work with the map."))
        }
    }

    /// The phase list and settings of a stored run into the room's controls, its imported structures into the window.
    func applyPhaseSetup(_ setup: PhaseSetupRecord.Restored, of record: PhaseSetupRecord) {
        for entry in setup.imported {
            holdCrystalModel(entry.model)
            acomSession.importedCIFSources[entry.model.id] = entry.cif
        }
        for model in setup.phases.map(\.model) { holdLibraryPhase(id: model.id) }
        phaseMapping.phases = setup.phases
        phaseMapping.reference = setup.reference
        phaseMapping.matching = setup.matching
        phaseMapping.orientationSource = record.restoredOrientationSource
        phaseMapping.fitsMatrixDistortion = record.fitsMatrixDistortion ?? false
    }

    /// The phase list and settings as they stand, with the text of the imported CIFs.
    var phaseMappingSetupRecord: PhaseSetupRecord {
        PhaseSetupRecord(phases: phaseMapping.phases, reference: phaseMapping.reference, matching: phaseMapping.matching,
                         cifSources: acomSession.importedCIFSources, orientationSource: phaseMapping.orientationSource,
                         fitsMatrixDistortion: phaseMapping.fitsMatrixDistortion)
    }

    /// The object table for what the reader has now: the retained objects,
    /// the CURRENT real-space calibration (so a density is never stale
    /// against a scale changed after the run) and the reader's minimum
    /// object size. Nil until a phase map has been classified.
    var precipitateObjectReport: PrecipitateObjectReport? {
        guard let objects = precipitateClassification.result, let map = phaseMapping.map,
              objects.width == map.width, objects.height == map.height else { return nil }
        let calibration = calibrationSession.calibration
        do {
            return try PrecipitateObjectReport.make(
                objects: objects, phaseNames: map.phaseNames, matrixPhaseIndex: map.matrixPhaseIndex,
                pixelSize: calibration.rPixelSize, pixelUnit: calibration.rPixelUnits,
                minimumAreaPx: precipitateClassification.minimumObjectAreaPx,
                provenance: precipitateReportProvenance(map: map),
                sourceID: precipitateClassification.sourceID,
                thicknessNm: precipitateThickness.flatMap { $0.isUsable ? $0.nanometres : nil },
                thicknessSigmaNm: precipitateThickness.flatMap { $0.isUsable ? $0.sigmaNanometres : nil },
                compositionJoin: precipitateJoins.composition, strainJoin: precipitateJoins.strain,
                variantJoin: precipitateJoins.variants, variantSettings: precipitateVariantSettings,
                endOnDirection: precipitateJoins.variantEndOnDirection, variantDirections: precipitateJoins.variantDirections,
                variantDefaultToleranceDegrees: precipitateJoins.variantDefaultToleranceDegrees,
                variantFamilyNames: precipitateJoins.variantFamilyNames, variantWarning: precipitateJoins.variantWarning)
        } catch {
            // Nil: the objects cannot be measured. Said once in the Output, in the classification's words (mac4DSTEM#300).
            sayPrecipitateReportRefusal(error)
            return nil
        }
    }

    /// The outline of the objects selected in the object table, for the scan
    /// pane to stroke. Empty unless the pane is showing the objects picture AND
    /// the selection came from THIS window's current classification run — a
    /// stale table, another dataset window or a re-run never highlights. An
    /// overlay only: nothing is published, so Save Result, the sidecar and
    /// comparisons never see it.
    func precipitateHighlightOutline(for selection: PrecipitateTableSelection)
        -> [PrecipitateHighlight.Edge] {
        guard displayedProduct?.kind == "precipitate_objects",
              let source = precipitateClassification.sourceID, selection.sourceID == source,
              !selection.objectIDs.isEmpty,
              let objects = precipitateClassification.result else { return [] }
        return PrecipitateHighlight.outline(objects: objects, ids: selection.objectIDs)
    }

    /// The CSV's comment header: what was measured, from what, and by which
    /// method. Ordered: the load-bearing keys first.
    private func precipitateReportProvenance(map: PhaseMap) -> [(String, String)] {
        var out: [(String, String)] = [("product", "precipitate objects from the phase map")]
        if let file = descriptor?.fileName { out.append(("source_file", file)) }
        out.append(("created", ISO8601DateFormatter().string(from: Date())))
        if let t = precipitateThickness, t.isUsable { out += t.provenancePairs }
        guard let run = phaseMapping.lastRun else { return out }
        let rest = phaseProvenance(map: map, run: run)
        for key in ["method", "method_citation", "phases", "matrix_phase"] {
            if let value = rest[key] { out.append((key, value)) }
        }
        let first: Set<String> = ["method", "method_citation", "phases", "matrix_phase"]
        for key in rest.keys.sorted() where !first.contains(key) {
            out.append((key, rest[key] ?? ""))
        }
        return out
    }

    /// The objects over the scan, coloured as the numbers count them:
    /// counted objects in their phase colour, objects on the scan edge or
    /// under the minimum size dimmed (`PrecipitateObjectReport.image`).
    /// Inherits the phase map's method and citation.
    func publishPrecipitateObjectsProduct() {
        guard let map = phaseMapping.map, let run = phaseMapping.lastRun,
              let objects = precipitateClassification.result,
              let report = precipitateObjectReport else { return }
        recordObjectsRunIfMinimumSizeChanged()
        let image = PrecipitateObjectReport.image(
            objects: objects, report: report, results: map.results,
            matrixPhaseIndex: map.matrixPhaseIndex)
        var extra = phaseProvenance(map: map, run: run)
        extra["quantitative_status"] = "categorical"
        extra["minimum_object_area_px"] = String(report.minimumAreaPx)
        extra["object_connectivity"] = "8"
        extra["objects_counted_rule"] = "scan-edge objects and objects under the minimum size are drawn dimmed and not counted"
        publishProduct(
            kind: "precipitate_objects",
            displayName: "Precipitate Objects",
            valueUnits: "phase",
            payload: .rgba(image),
            domain: .scan,
            extraProvenance: extra)
    }

    /// Rebuild the drawn objects after the reader changes the minimum size,
    /// but only when the objects are what the pane is showing.
    func refreshPrecipitateObjectsProductIfShown() {
        guard displayedProduct?.kind == "precipitate_objects" else { return }
        publishPrecipitateObjectsProduct()
    }

    /// Put one picture of the finished mapping in the result pane, from what
    /// the run already holds (nothing is recomputed). The way back from the
    /// objects picture and the match distance to the phase map.
    func showPhaseResult(_ picture: PhaseResultPicture) {
        switch picture {
        case .phaseMap: publishPhaseMapProduct()
        case .objects: publishPrecipitateObjectsProduct()
        case .distance: publishPhaseDistanceProduct()
        case .orientation: publishPhaseOrientationProduct()
        case .reliability: publishPhaseReliabilityProduct()
        }
    }

    /// Phase and orientation at every position of the run on screen (#293): from a run from the structures or a grains run
    /// (#252, at the current reliability threshold) whose phase list is still the run's; nil for a typed-zones run, a stale
    /// list, or none.
    var phaseOrientationField: PhaseOrientationField? {
        if let grains = phaseMapping.lastGrainsRun {
            guard phaseMapping.map != nil, !phaseMapping.isStale, phaseMapping.phases.count == grains.phaseNames.count else { return nil }
            return grains.orientationField(reliableAbove: phaseMapping.grainsReliableAbove)
        }
        guard let run = phaseMapping.lastStructureRun, let map = phaseMapping.map, !phaseMapping.isStale,
              phaseMapping.phases.count == map.phaseNames.count else { return nil }
        var next = 0
        let candidateIndex: [Int?] = phaseMapping.phases.map { slot in
            if slot.isMatrix { return nil }
            defer { next += 1 }
            return next
        }
        return PhaseOrientationField.make(structureRun: run, map: map, candidateIndex: candidateIndex)
    }

    /// The phase "Show Orientation" draws: the chosen one while it is in the map, else the first candidate, else the matrix.
    var resolvedOrientationPhase: Int? {
        guard let map = phaseMapping.map, !map.phaseNames.isEmpty else { return nil }
        if let chosen = phaseMapping.orientationPhase, map.phaseNames.indices.contains(chosen) { return chosen }
        return map.phaseNames.indices.first { $0 != map.matrixPhaseIndex } ?? map.matrixPhaseIndex
    }

    /// Why there is no orientation map for the run on screen, or nil when there is one.
    var phaseOrientationBlocker: String? {
        guard phaseMapping.map != nil, let run = phaseMapping.lastRun else { return "Map Phases first." }
        guard run.orientationSource != .typedZones else {
            return "Orientations per position come from a run with the orientations found from the structures."
        }
        return phaseOrientationField == nil ? "The phase list changed since the run: map the phases again." : nil
    }

    /// Choose the phase whose orientation map is drawn, and redraw it when it is on screen.
    func selectOrientationPhase(_ phase: Int) {
        phaseMapping.orientationPhase = phase
        if displayedProduct?.kind == PhaseResultPicture.orientation.productKind { publishPhaseOrientationProduct() }
    }

    /// The orientation map of one phase (IPF-Z: the beam direction in the crystal, the phase's own key), every other phase's
    /// positions grey and hatched. Categorical: the colours are directions, not quantities.
    func publishPhaseOrientationProduct() {
        guard let map = phaseMapping.map, let run = phaseMapping.lastRun, let field = phaseOrientationField,
              let phase = resolvedOrientationPhase, field.phaseNames.indices.contains(phase) else { return }
        let own = scanMapPersistenceMetadata(for: .phaseMapping)
        let symmetry = field.symmetries[phase]
        var extra = phaseProvenance(map: map, run: run)
        extra["quantitative_status"] = "categorical"
        extra["orientation_phase"] = field.phaseNames[phase]
        extra["orientation_symmetry"] = symmetry.laueClass.symbol
        extra["orientation_positions"] = String(field.count(of: phase))
        extra["ipf_direction"] = "beam (z)"
        publishProduct(
            kind: PhaseResultPicture.orientation.productKind,
            displayName: "Orientation of \(field.phaseNames[phase]) (IPF-Z)",
            valueUnits: "orientation",
            payload: .rgba(field.ipfZImage(phase: phase)),
            validityMask: field.validity(phase: phase),
            domain: .scan,
            sampling: ProductSampling(row: own.row, column: own.column, units: own.units),
            extraProvenance: own.provenance.merging(extra) { _, new in new },
            ownProvenanceOnly: true
        )
    }

    /// The distance companion: how far, in Å⁻¹, the winning phase's reference
    /// vectors sat from the measured peaks. The map says which phase; this
    /// says how well, and it is the one a reader can argue with.
    func publishPhaseDistanceProduct() {
        guard let map = phaseMapping.map, let run = phaseMapping.lastRun else { return }
        publishProduct(
            kind: "phase_match_distance",
            displayName: PhaseMappingProduct.distanceDisplayName,
            valueUnits: "inv_angstrom",
            payload: .scalar(PhaseMapPresentation.distanceImage(map)),
            validityMask: PhaseMapPresentation.distanceValidity(map),
            domain: .scan,
            extraProvenance: phaseProvenance(map: map, run: run).merging(
                ["quantitative_status": "relative"], uniquingKeysWith: { a, _ in a })
        )
    }

    /// Provenance both phase products share: the method and its citation first.
    func phaseProvenance(map: PhaseMap,
                                 run: PhaseMappingProduct.RunRecord) -> [String: String] {
        var out: [String: String] = [
            "method": "vector_matching",
            "method_citation": "Thronsen et al., Ultramicroscopy 255 (2024) 113861",
            "phases": map.phaseNames.joined(separator: "|"),
            "matrix_phase": map.phaseNames.indices.contains(map.matrixPhaseIndex)
                ? map.phaseNames[map.matrixPhaseIndex] : "?",
            "library_entries": String(run.libraryEntryCount),
            "in_plane_step_deg": String(format: "%.3g", run.reference.inPlaneStepDeg),
            // The range the library was built to (the detector's reach, at most Max |q|), and Max |q| itself.
            "k_max_inv_angstrom": String(format: "%.4g", run.libraryKMaxInvAngstrom),
            "k_max_setting_inv_angstrom": String(format: "%.4g", run.reference.kMaxInvAngstrom),
            "max_vectors_per_entry": String(run.reference.maximumVectorsPerEntry),
            "pair_radius_inv_angstrom": String(format: "%.4g", run.matching.pairRadiusInvAngstrom),
            "matrix_tolerance_inv_angstrom":
                String(format: "%.4g", run.matching.matrixToleranceInvAngstrom),
            "not_indexed_above_inv_angstrom":
                String(format: "%.4g", run.matching.notIndexedAboveInvAngstrom),
            // Named for its radius: this is computed at the library's full
            // reach, while the guard itself uses each position's own
            // outermost vectors, so the two are not the same number and
            // the key must not pretend they are (Gate B finding 5).
            "worst_chance_match_percent_at_k_max":
                String(format: "%.2f", run.worstChanceMatchPercent),
            "q_scale_inv_angstrom_per_pixel": String(format: "%.6g", run.invAngstromPerPixel),
            "q_scale_provenance": run.qScaleIsPhysical ? "physical" : "exploratory",
            "peaks_matched": String(run.peakCount),
        ]
        if let region = run.region { out["scan_region"] = region.text }
        if run.orientationSource == .structures {
            // No reference library and no typed zone: the keys that describe one are left out, the method is named.
            out["method"] = "vector_matching_orientations_from_structures"
            out["method_citation"] = "Thronsen et al., Ultramicroscopy 255 (2024) 113861 (vector matching); "
                + "Ophus et al., Microsc. Microanal. 28 (2022) 390 (template matching, for the proposals)"
            for key in ["library_entries", "in_plane_step_deg", "max_vectors_per_entry", "not_indexed_above_inv_angstrom",
                        "worst_chance_match_percent_at_k_max"] { out[key] = nil }
            out["residual_cutoff_inv_angstrom"] = String(format: "%.4g", run.matching.residualCutoffInvAngstrom)
            // Only when it was on, so an older run's record does not change.
            if run.fitsMatrixDistortion { out["matrix_distortion"] = run.matrixDistortion ?? "not fitted" }
            if !run.learnedRelationships.isEmpty {
                out["learned_relationships"] = run.learnedRelationships.joined(separator: " | ")
            }
            if !run.excitationSlabs.isEmpty {
                out["excitation_slab_inv_angstrom"] = run.excitationSlabs.joined(separator: " | ")
            }
        }
        if run.orientationSource == .grains {
            // No matrix and no vector matching: the best phase per position by template matching, ASTAR's reliability.
            out["method"] = "template_matching_best_phase"
            out["method_citation"] = "Rauch & Dupuy, Arch. Metall. Mater. 50 (2005) 87 (best phase, phase reliability); "
                + "Ophus et al., Microsc. Microanal. 28 (2022) 390 (template matching)"
            for key in ["library_entries", "in_plane_step_deg", "max_vectors_per_entry", "not_indexed_above_inv_angstrom",
                        "worst_chance_match_percent_at_k_max", "matrix_phase", "pair_radius_inv_angstrom",
                        "matrix_tolerance_inv_angstrom"] { out[key] = nil }
            out["direct_beam_radius_inv_angstrom"] = String(format: "%.4g", run.matching.directBeamRadiusInvAngstrom)
            out["reliable_above"] = String(format: "%.4g", phaseMapping.grainsReliableAbove)
            // The counts too, like every other source's (mac4DSTEM#480: a grains run wrote none, so the door read nil).
            out.merge(Self.phaseCountProvenance(map, detail: nil)) { _, new in new }
            return out
        }
        // Additive, and empty for `.search` — see `PhaseMappingRuleDefaults
        // .provenanceAdditions`'s own doc comment for why the shipped
        // default's provenance string must not move.
        if run.orientationSource != .structures {
            out.merge(PhaseMappingRuleDefaults.provenanceAdditions(for: run.matching)) { current, _ in current }
        }
        // DiffractoKit 0.9 `minimumMatrixEvidence`: off at 0 (a hidden setting, not in the UI); named when a run used it.
        if run.matching.minimumMatrixEvidence > 0 { out["minimum_matrix_evidence"] = String(run.matching.minimumMatrixEvidence) }
        if run.matrixInPlaneDegrees.isFinite {
            // Recorded with what it means: the in-plane angle is determined
            // only modulo the projected symmetry of the phase, which the gated
            // harness demonstrates on fcc [001] (P5a).
            out["matrix_in_plane_deg_mod_symmetry"] =
                String(format: "%.1f", run.matrixInPlaneDegrees)
        }
        let orientationStatements = phaseMapping.phases
            .filter { !$0.isMatrix && !$0.orientationRelationshipText.isEmpty }
            .map { "\($0.model.displayName): \($0.orientationRelationshipText)" }
        if !orientationStatements.isEmpty {
            out["orientation_relationships"] = orientationStatements.joined(separator: " | ")
            // The variants the run used: the typed pairs and the matrix's symmetry images of them (#342).
            if let matrixSlot = phaseMapping.phases.first(where: { $0.isMatrix }) {
                out["orientation_relationship_variants"] = phaseMapping.phases
                    .filter { !$0.isMatrix && !$0.orientationRelationshipText.isEmpty }
                    .map { slot in
                        let pairs = OrientationRelationshipVariants.expanded(slot.orientationRelationships,
                                                                             matrix: matrixSlot.model.structure, matrixZone: matrixSlot.zoneAxis)
                        return "\(slot.model.displayName): " + pairs.map(OrientationRelationshipVariants.text).joined(separator: ", ")
                    }
                    .joined(separator: " | ")
            }
        }
        out.merge(Self.phaseCountProvenance(map, detail: phaseMapping.runDetail)) { _, new in new }
        return out
    }

    /// The result's counts as provenance keys: each phase's positions, then the not-indexed and no-peak ones.
    static func phaseCountProvenance(_ map: PhaseMap, detail: PhaseMapPresentation.RunDetail?) -> [String: String] {
        var out: [String: String] = [:]
        let counts = map.phaseCounts
        for (index, name) in map.phaseNames.enumerated() {
            out["count_\(index)_\(name)"] = String(index < counts.count ? counts[index] : 0)
        }
        out["count_not_indexed"] = String(map.count(of: .notIndexed))
        out["count_no_peaks"] = String(PhaseMapPresentation.noPeaksCount(map, detail: detail))
        if let detail, detail.notRunCount > 0 { out["count_not_run"] = String(detail.notRunCount) }
        return out
    }

    static let phaseMapRegionNeedsStructures =
        "Part of the scan can be mapped only with the orientations found from the structures (Advanced > Typed zone axes off)."

    /// What the phase-mapping tolerances mean on the detector currently open.
    ///
    /// The settings are in Å⁻¹ and the measurement is on a pixel grid; the Q
    /// calibration is the only thing that joins them, and without this the
    /// conversion is invisible to the user. On the owner's cube the shipped
    /// 0.020 Å⁻¹ tolerances are 0.44 of one detector pixel (measured
    /// 2026-09-12) — matrix removal removed nothing at all, and the map came
    /// back empty.
    ///
    /// Nil when there is no Q scale to convert through — an exploratory scale
    /// is a slider value, and a pixel count derived from one would be a number
    /// wearing the look of a measurement.
    var phaseVectorResolution: PhaseVectorResolution? {
        let scale = acomScaleSemantics
        guard scale.provenance.isPhysical, scale.invAngstromPerPixel > 0 else { return nil }
        return PhaseVectorResolution(settings: phaseMapping.matching,
                                     invAngstromPerPixel: scale.invAngstromPerPixel)
    }

    /// Why phase mapping and the zone-axis fit cannot run on the Q scale in
    /// hand, in one line, or nil when they can. The same predicate as
    /// `ProductWorkflowReadiness.hasPhysicalACOMScale`, which gates the task's
    /// button: the scale the matcher reads (`acomScaleSemantics`) must be
    /// physical, not the exploratory slider value.
    var phaseMappingQScaleRefusal: String? {
        let scale = acomScaleSemantics
        if scale.provenance.isPhysical, scale.invAngstromPerPixel > 0 { return nil }
        return "Set the Q pixel scale in Prepare first — the phases are in Å⁻¹ and the "
            + "peaks in detector pixels, so without it every position reads not indexed."
    }

    /// Why the phase-mapping runs (Map Phases, Find Matrix Zone Axis) refuse the origin, or nil: they match vector LENGTHS
    /// in Å⁻¹, so the vectors must be centred on a measured beam centre (fitted maps or a recorded one), the same rule Q from a
    /// crystal applies (`SessionGates.reciprocalMetrologyRefusal`). mac4DSTEM#338: two dark-field detectors placed on spots
    /// set the fitted origin aside (`updateAperture`), the vectors were re-centred 18 px off the beam on the second spot, and
    /// Thronsen A read 26 of 2009 vectors on the matrix and θ′ face-on everywhere, with nothing said.
    var phaseMappingOriginRefusal: String? {
        guard let d = descriptor else { return nil }
        let origin = calibrationSession.calibration.referenceOrigin(
            detectorQX: d.qx, detectorQY: d.qy)
        guard !origin.kind.isMeasuredBeamCentre else { return nil }
        if canRestoreFittedOrigin {
            return "Phase mapping needs the measured beam centre, and it was set aside for a centre set by hand: the vectors "
                + "would be centred on that centre, not on a measured beam. Restore Fitted Origin in Calibration, or run "
                + "Calibrate Origin."
        }
        return "Phase mapping needs a measured beam centre: without one the vectors would be centred on a guess, not on "
            + "the beam. Run Calibrate Origin first."
    }

    /// The sentence strain, ACOM and q from crystal refuse stale disks with,
    /// for the two phase-mapping runs (mac4DSTEM#69). Disks restored without
    /// a recipe read stale too, through `diskDetectionSettingsAreStale`.
    static let phaseMappingStaleDisksRefusal =
        "Detection settings changed — run Detect All Disks again before phase mapping."
    static let matrixZoneAxisStaleDisksRefusal =
        "Detection settings changed — run Detect All Disks again before fitting the matrix zone axis."

    /// Why Find Matrix Zone Axis cannot run now, or nil: no disks, disks the
    /// current settings did not produce, or no physical Q scale. The button is
    /// disabled on this and shows it as its help, and `findMatrixZoneAxis`
    /// refuses on the same conditions.
    var matrixZoneAxisRefusal: String? {
        guard resultPresentation.braggVectors != nil else {
            return "Detect Bragg disks first — this fits the axis to the peaks disk detection found."
        }
        if diskDetectionSettingsAreStale { return Self.matrixZoneAxisStaleDisksRefusal }
        return phaseMappingQScaleRefusal ?? phaseMappingOriginRefusal
    }

    /// Why the zone-axis ranking on the panel belongs to an earlier Q scale,
    /// origin or ellipse, or nil. Called from a view body, only while a ranking
    /// is shown (the stamp digests the fitted origin maps).
    var zoneAxisStaleness: String? {
        guard !phaseMapping.zoneAxisFits.isEmpty, let d = descriptor else { return nil }
        let calibration = calibrationSession.calibration
        let origin = calibration.referenceOrigin(
            detectorQX: d.qx, detectorQY: d.qy).point
        return phaseMapping.zoneAxisStaleness(
            currentInvAngstromPerPixel: acomScaleSemantics.invAngstromPerPixel,
            currentCalibration: PhaseMappingProduct.CalibrationStamp(
                calibration: calibration, referenceOrigin: origin))
    }

    /// Put the three matching tolerances onto this detector's own grid.
    func scalePhaseMatchingToDetector() {
        guard let resolution = phaseVectorResolution else { return }
        phaseMapping.matching = resolution.scaledToDetector(phaseMapping.matching)
        statusText = "Phase matching scaled to this detector: "
            + "pair radius \(Num.fixed(Double(phaseMapping.matching.pairRadiusInvAngstrom), 4)) Å⁻¹, one detector pixel"
    }

    /// Ask the DATA which beam direction the matrix is on, and set it.
    ///
    /// The app's own diagnosis tells a user to check the matrix zone axis when
    /// nothing was removed as matrix. Telling someone to check something and
    /// giving them no way to answer it is half a feature — this is the other
    /// half.
    ///
    /// Reports the top three families: a user who sees only the winner cannot
    /// tell a fit from a coin toss, and symmetry-equivalent axes, which tie by
    /// construction, are one row (`ZoneAxisFit.onePerFamily`, #341).
    func findMatrixZoneAxis() async -> AnalysisRunOutcome {
        guard let descriptor else { return .failed("Open a dataset first.") }
        if diskDetectionSettingsAreStale {
            let reason = Self.matrixZoneAxisStaleDisksRefusal
            statusText = reason
            return .failed(reason)
        }
        guard let matrixIndex = phaseMapping.phases.firstIndex(where: \.isMatrix) else {
            return .failed("Mark one phase as the matrix first.")
        }
        guard let rawVectors = resultPresentation.braggVectors else {
            return .failed("Detect Bragg disks first — this fits the axis to the "
                           + "peaks disk detection found.")
        }
        // Without a physical Q scale the sweep compares Å⁻¹ references with
        // pixel vectors through the exploratory slider value, and every axis
        // reads "at chance" (drive 2026-09-24) — refuse and say why instead. An origin on the detector instead of the beam
        // reads at chance too (mac4DSTEM#338).
        if let refusal = phaseMappingQScaleRefusal ?? phaseMappingOriginRefusal {
            statusText = refusal
            return .failed(refusal)
        }
        let slot = phaseMapping.phases[matrixIndex]
        let calibrated = calibratedBraggVectors(rawVectors, descriptor: descriptor)
        let origin = calibrated.origin.point
        // Taken with the vectors, before the awaits (as in runPhaseMapping).
        let zoneAxisRun = PhaseMappingProduct.ZoneAxisRun(
            invAngstromPerPixel: acomScaleSemantics.invAngstromPerPixel,
            calibration: PhaseMappingProduct.CalibrationStamp(
                calibration: calibrationSession.calibration, referenceOrigin: origin),
            matrixPhase: slot.matrixIdentity,
            matrixToleranceInvAngstrom: phaseMapping.matching.matrixToleranceInvAngstrom)
        let scale = acomScaleSemantics
        // Read on the main actor, before the detach below — same reason as
        // runPhaseMapping's invAngstromPerPixel extraction, above.
        let invAngstromPerPixel = scale.invAngstromPerPixel
        var reference = phaseMapping.reference
        reference.kMaxInvAngstrom = phaseLibraryKMax(setting: reference.kMaxInvAngstrom, origin: origin,
                                                     descriptor: descriptor)
        let matching = Self.matchingWithinLibraryReach(phaseMapping.matching, libraryKMaxInvAngstrom: reference.kMaxInvAngstrom)
        let crystal = slot.model.structure
        let scan = calibrated.vectors.phaseScan
        let scanWidth = calibrated.vectors.scanWidth, scanHeight = calibrated.vectors.scanHeight

        let cancellation = beginCancellableOperation(
            "Matrix zone axis",
            status: "Fitting \(slot.model.displayName) against every low-index zone axis…")
        defer { finishCancellableOperation(cancellation) }
        let epoch = datasetSession.epoch

        let fitted: Result<[PhaseVectorMatcher.ZoneAxisFit], PhaseReferenceLibrary.Failure> =
            await Task.detached(priority: .userInitiated) {
                do throws(PhaseReferenceLibrary.Failure) {
                    return .success(try PhaseVectorMatcher.fitZoneAxis(
                        scan: scan, scanWidth: scanWidth, scanHeight: scanHeight, crystal: crystal,
                        referenceSettings: reference, settings: matching,
                        originX: origin.x, originY: origin.y,
                        invAngstromPerPixel: invAngstromPerPixel,
                        isCancelled: { cancellation.isCancelled }))
                } catch {
                    return .failure(error)
                }
            }.value
        let fits: [PhaseVectorMatcher.ZoneAxisFit]
        switch fitted {
        case .success(let value): fits = value
        case .failure(let failure): return .failed(Self.phaseLibraryFailureMessage(failure))
        }

        guard !cancellation.isCancelled else { return .cancelled }
        // The same two guards `runPhaseMapping` has: a fit against the peaks
        // of a dataset that is no longer open is not a fit for this one, and
        // the phase list is editable while the sweep runs, so the slot at
        // `matrixIndex` must still be the phase that was fitted.
        guard epoch == datasetSession.epoch else {
            return .failed("The dataset changed while the zone axis was being fitted.")
        }
        guard let winner = fits.first else {
            return .failed("No low-index zone axis of \(slot.model.displayName) "
                           + "presents any reflection this detector can reach.")
        }
        // `id` is the model's, so the same crystal at two zone axes shares
        // it; requiring `isMatrix` too pins the one slot that can be the
        // matrix (Gate B finding).
        guard phaseMapping.phases.indices.contains(matrixIndex),
              phaseMapping.phases[matrixIndex].id == slot.id,
              phaseMapping.phases[matrixIndex].isMatrix else { return .cancelled }
        // The marks on the panel used to be the only thing the two nulls
        // reached: the winner was written into the phase model regardless
        // (Gate B finding). A winner that is no better than a wrong axis, or
        // than chance, is shown and not written.
        // `fitZoneAxis` returns a total order (count, mean distance, then the
        // axis indices), so which three rows show — and which one is written
        // below — no longer depends on the order the sweep met the axes in.
        let families = PhaseVectorMatcher.ZoneAxisFit.onePerFamily(fits)
        phaseMapping.setZoneAxisFits(Array(families.prefix(3)), ranWith: zoneAxisRun)
        guard winner.isInformative(multiple: matching.chanceMatchMultiple) else {
            return .failed("No zone axis stands out for \(slot.model.displayName): the best, "
                           + "[\(winner.zoneAxis.x) \(winner.zoneAxis.y) \(winner.zoneAxis.z)], "
                           + "explains \(Num.fixed(100 * Double(winner.explainedFraction), 0)) %"
                           + (winner.rivalFraction.map { ", the best other axis \(Num.fixed(100 * $0, 0)) %" } ?? "")
                           + " — the matrix axis is not changed. The ranking is in the Phases panel.")
        }
        phaseMapping.phases[matrixIndex].u = winner.zoneAxis.x
        phaseMapping.phases[matrixIndex].v = winner.zoneAxis.y
        phaseMapping.phases[matrixIndex].w = winner.zoneAxis.z

        statusText = "\(slot.model.displayName) best fits "
            + "[\(winner.zoneAxis.x) \(winner.zoneAxis.y) \(winner.zoneAxis.z)], "
            + "explaining \(Num.fixed(100 * Double(winner.explainedFraction), 0)) % of the measured vectors "
            + "at \(Num.fixed(Double(winner.meanDistance), 4)) Å⁻¹"
        return .published
    }

    /// The phase list's minus button. The phase leaves the list at once; Edit > Undo Remove Phase puts it back where
    /// it stood (UI audit 2026-10-14). The same matrix rule as before: removing the matrix promotes the first phase.
    func removePhaseMappingSlot(slotID: UUID, undoManager: UndoManager? = nil) {
        guard let removal = phaseMapping.removePhase(slotID: slotID) else { return }
        let product = phaseMapping
        ReplaceUndo.register(in: undoManager, target: self, actionName: "Remove Phase",
                             undo: { product.reinsert(removal) },
                             redo: { product.removePhase(slotID: removal.slot.slotID) != nil })
    }

    /// What a finished map says about itself when it found nothing, or nil.
    var phaseMappingDiagnosis: String? {
        guard let map = phaseMapping.map, phaseMapping.lastGrainsRun == nil else { return nil }
        return PhaseMapPresentation.diagnosis(map, resolution: phaseVectorResolution,
                                             distortionCorrected: calibrationSession.calibration.hasEllipse,
                                             detail: phaseMapping.runDetail)
    }

    /// The evidence for the scan position the user is looking at, in one line.
    /// Nil when there is no map, or the position is outside it.
    var phaseMappingEvidenceLine: String? {
        guard let map = phaseMapping.map else { return nil }
        let x = selectedScan.x, y = selectedScan.y
        guard x >= 0, y >= 0, x < map.width, y < map.height else { return nil }
        if let grains = phaseMapping.lastGrainsRun {
            return grains.evidenceLine(at: y * map.width + x, reliableAbove: phaseMapping.grainsReliableAbove)
        }
        let position = y * map.width + x
        let run = phaseMapping.lastStructureRun
        return PhaseMapPresentation.evidenceLine(map.results[position], map: map, wasRun: run?.wasRun[position] ?? true,
                                                 reason: run?.noPhaseReasons[position])
    }
}
