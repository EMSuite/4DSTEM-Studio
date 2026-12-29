//
//  AppState+WorkingMaps.swift
//  Role: the strain, orientation and phase maps of this window and the session file (#576): which of them a save carries, and how they
//        come back when the session opens. The file's side is `WorkingMapStore`, the meaning `WorkingMapCodec`.
//
//  A map that comes back is the map: its room, its reports, its exports and the next run's controls find what they found before the file
//  was closed. It belongs to the run in the session's record that made it, so the record decides whether it is still current, exactly
//  as for a map made in this window; and it comes back only beside the disks and the calibration it was made from, or, when the record
//  holds its run, those the file has now (`WorkingMapCodec.refusal`). A map that cannot be used is left in the file, and the Output
//  says why.
//

import Foundation
#if canImport(DSTEMCore)
import DSTEMCore
import DSTEMSession
#endif
import DiffractoOrientation
import ShellLayout

extension AppState {

    // MARK: - The maps a save carries

    /// The maps of the whole scan this window holds. A preview or a region's map is a trial: it stays a picture, and the file keeps the
    /// map it has.
    func heldWorkingMaps() -> WorkingMapCodec.Held {
        guard descriptor != nil else { return .none }
        func run(_ kind: StoredWorkingMap.Kind) -> WorkingMapCodec.Run? { lineageProducer(ofKind: kind.rawValue).map(WorkingMapCodec.Run.init) }
        let maps = [
            WorkingMapCodec.source(of: strain, run: run(.strain)),
            WorkingMapCodec.source(of: acomSession, model: resolvedACOMModel, run: run(.orientation)),
            WorkingMapCodec.source(of: phaseMapping, run: run(.phase)),
        ].compactMap { $0 }
        let revision = resultPresentation.braggVectorsRevision
        return WorkingMapCodec.Held(
            maps: maps, view: loadedView.specification,
            madeFromDisks: Set(maps.map(\.kind).filter { unsavedWork.isMade(UnsavedWork.Item($0), fromDisks: revision) }),
            disks: resultPresentation.braggVectors)
    }

    /// The origin and the ellipse in force, as a run records them.
    func calibrationStamp(for descriptor: DatasetDescriptor) -> PhaseMappingProduct.CalibrationStamp {
        let calibration = calibrationSession.calibration
        return .init(calibration: calibration, referenceOrigin: calibration.referenceOrigin(detectorQX: descriptor.qx, detectorQY: descriptor.qy).point)
    }

    /// Whether the origin and the ellipse in force are the session file's: a save would write what is there. They are not when the file's
    /// were refused at the open, or when the file has none and the dataset's own changed since.
    private func holdsCalibration(of saved: PixelCalibration?, for descriptor: DatasetDescriptor) -> Bool {
        guard let saved else { return false }
        let now = sessionPixelCalibration(descriptor: descriptor)
        return now.qx0Mean == saved.qx0Mean && now.qy0Mean == saved.qy0Mean
            && now.ellipseA == saved.ellipseA && now.ellipseB == saved.ellipseB && now.ellipseTheta == saved.ellipseTheta
            && now.originMaps?.fittedQX == saved.originMaps?.fittedQX && now.originMaps?.fittedQY == saved.originMaps?.fittedQY
    }

    /// Before a trial (a preview, a region) takes the place of a map of the whole scan that no file holds: the Output says it is gone.
    func sayWhatATrialReplaces(_ maps: UnsavedWork.Item...) {
        for item in unsavedResults where maps.contains(item) {
            activityLog.record("This trial takes the place of \(item.name) of the whole scan, which was not in the session file."
                + (item.isKept ? " File > Save Session before a trial keeps it." : ""))
        }
    }

    /// What a step's record says of a map that the file keeps.
    private func keptMark(_ kind: StoredWorkingMap.Kind) -> String { "The \(kind.name), kept in the session" }

    /// The runs behind maps that are about to be written stay in the record (ADR 047 R3 folds a run nothing was kept of into the next
    /// one), or the file would hold a map of a run it no longer names. Marked before the record is captured; undone when the save fails.
    func markLineageMapsKept(_ held: WorkingMapCodec.Held) -> [(step: String, previous: String?)] {
        held.maps.compactMap { map in
            guard let node = lineageNode(named: map.run?.step, kind: map.kind.rawValue), node.product == nil else { return nil }
            replay.markProduct(step: node.id, as: keptMark(map.kind))
            return (node.id, nil)
        }
    }

    /// The opposite, before a save that takes the map out of the file: no step says any more that it is kept. Undone when that fails.
    func unmarkLineageMapKept(_ kind: StoredWorkingMap.Kind) -> [(step: String, previous: String?)] {
        let mark = keptMark(kind)
        return replay.lineage.nodes.filter { $0.kind == kind.rawValue && $0.product == mark }.map { node in
            replay.restoreProduct(step: node.id, to: nil)
            return (node.id, mark)
        }
    }

    // MARK: - Bringing them back

    /// Puts the session's maps back into their rooms. Publishes no picture: a room shows its map when it is entered. Each map comes back
    /// or not on its own, and the Output says which.
    func restoreWorkingMaps(from snapshot: SessionSidecarSnapshot?, for descriptor: DatasetDescriptor) async {
        guard let snapshot, !snapshot.inventory.workingMaps.isEmpty else { return }
        let url = sessionSidecar.location(for: descriptor)
        let epoch = datasetSession.epoch
        beginDatasetLoadingStage("Restoring the session's maps…")
        let reads: [StoredWorkingMapRead]
        do {
            reads = try await Task.detached(priority: .userInitiated) { try BraggVectorEMDWriter.loadWorkingMaps(from: url) }.value
        } catch {
            guard epoch == datasetSession.epoch else { return }
            activityLog.record("The session's maps could not be read: \(Self.errorDetail(error))")
            return
        }
        let disks = resultPresentation.braggVectors
        let stamp = await Task.detached(priority: .userInitiated) { disks.map(WorkingMapCodec.DisksStamp.init) }.value
        guard epoch == datasetSession.epoch else { return }
        let now = WorkingMapCodec.Basis(disks: stamp, calibration: calibrationStamp(for: descriptor))
        let isTheFiles = holdsCalibration(of: snapshot.calibration, for: descriptor)
        var restored: [StoredWorkingMap.Kind] = []
        for read in reads {
            guard epoch == datasetSession.epoch else { return }
            switch read {
            case .refused(let kind, let reason):
                sayWorkingMapNotUsed(kind, reason)
            case .map(let stored):
                do {
                    let (context, note) = try await restoreWorkingMap(stored, for: descriptor, now: now, isTheFiles: isTheFiles, epoch: epoch)
                    guard epoch == datasetSession.epoch else { return }
                    guard let context else { continue }   // the room holds a map already
                    replay.creditRestoredProduct(kind: stored.kind.rawValue, step: recordedStep(of: context, stored.kind))
                    unsavedWork.restored(UnsavedWork.Item(stored.kind), disks: context.madeFrom.disks == nil || context.madeFrom.disks != stamp
                                         ? nil : resultPresentation.braggVectorsRevision)
                    if stored.kind == .phase { await restorePrecipitateObjects() }
                    restored.append(stored.kind)
                    if let note { activityLog.record("The \(stored.kind.name) is back from the session; \(note).") }
                } catch let refusal as WorkingMapCodec.Refusal {
                    sayWorkingMapNotUsed(stored.kind, refusal.reason)
                } catch {
                    sayWorkingMapNotUsed(stored.kind, Self.errorDetail(error))
                }
            }
        }
        guard epoch == datasetSession.epoch, !restored.isEmpty else { return }
        activityLog.record("Restored from the session, ready to work with: "
            + SentenceList.and(restored.map { "the \($0.name)" }) + ".")
        refreshPrecipitateJoins()
    }

    private func sayWorkingMapNotUsed(_ kind: StoredWorkingMap.Kind, _ reason: String) {
        unsavedWork.cannotUse(kind, because: reason)   // Results says it beside the map
        activityLog.record("The session's \(kind.name) is not used: \(reason). It stays in the session file.")
    }

    /// The step of the session's record that made a map, when the record still holds that very run.
    private func recordedStep(of context: WorkingMapCodec.Context, _ kind: StoredWorkingMap.Kind) -> String? {
        guard let run = context.run, let node = lineageNode(named: run.step, kind: kind.rawValue), run.isRecorded(as: node) else { return nil }
        return node.id
    }

    /// One map back into its room, with what is worth saying about it; no context when the room is taken. Throws a refusal.
    private func restoreWorkingMap(_ stored: StoredWorkingMap, for descriptor: DatasetDescriptor, now: WorkingMapCodec.Basis,
                                   isTheFiles: Bool, epoch: Int) async throws -> (WorkingMapCodec.Context?, note: String?) {
        switch stored.kind {
        case .strain:
            let (map, header) = try await Task.detached(priority: .userInitiated) { try WorkingMapCodec.strain(from: stored) }.value
            guard epoch == datasetSession.epoch, strain.map == nil else { return (nil, nil) }
            try checkWorkingMap(stored, header.context, descriptor, now: now, isTheFiles: isTheFiles, scale: nil)
            WorkingMapCodec.restore(map, header, into: strain)
            return (header.context, nil)
        case .orientation:
            let (map, header) = try await Task.detached(priority: .userInitiated) { try WorkingMapCodec.orientation(from: stored) }.value
            guard epoch == datasetSession.epoch, acomSession.orientationMap == nil else { return (nil, nil) }
            let isPhysical = ACOMQScaleProvenance(rawValue: header.semantics.scaleProvenance)?.isPhysical ?? false
            try checkWorkingMap(stored, header.context, descriptor, now: now, isTheFiles: isTheFiles,
                                scale: (header.semantics.invAngstromPerPixel, isPhysical))
            let note = try WorkingMapCodec.restore(map, header, into: acomSession, held: heldAndLibraryCrystalModels) { model, cif in
                if let cif {
                    holdCrystalModel(model)
                    acomSession.importedCIFSources[model.id] = cif
                } else {
                    holdLibraryPhase(id: model.id)
                }
            }
            rebuildOrientationTemplates(for: descriptor)
            return (header.context, note)
        case .phase:
            return try await restorePhaseMap(stored, for: descriptor, now: now, isTheFiles: isTheFiles, epoch: epoch)
        }
    }

    /// The templates of an orientation map that came back: Fit draws the predicted reflections from them, and the next run takes them.
    /// Made beside the open, which does not wait: the map is usable without them. Left out when they would be others than the map's.
    private func rebuildOrientationTemplates(for descriptor: DatasetDescriptor) {
        guard let map = acomSession.orientationMap, let run = acomSession.lastRunSemantics, let model = resolvedACOMModel,
              model.id == run.materialModelID, model.structure.unsupportedElements.isEmpty, acomTemplateCount == map.templateCount,
              acomScale == run.scale.invAngstromPerPixel, acomSession.lastRunCalibration == calibrationStamp(for: descriptor) else { return }
        let epoch = datasetSession.epoch, reach = acomPlanKMax
        Task {
            let plan = await makeOrientationPlan(for: model, cancellation: AnalysisCancellationToken()).plan
            guard let plan, epoch == datasetSession.epoch, acomSession.orientationPlan == nil, acomSession.lastRunSemantics == run,
                  model.revisionID == resolvedACOMModel?.revisionID, plan.count == map.templateCount, reach == acomPlanKMax else { return }
            acomSession.orientationPlan = plan
            acomSession.hasOrientationPlan = true
        }
    }

    /// The scan and the view a map belongs to must be the loaded ones, and so must its disks and its calibration
    /// (`WorkingMapCodec.refusal`; `isTheFiles`: the calibration in force is the session file's). `scale` is the diffraction scale it
    /// was matched at: without its run in the record nothing else would say that the scale has changed since.
    private func checkWorkingMap(_ stored: StoredWorkingMap, _ context: WorkingMapCodec.Context, _ descriptor: DatasetDescriptor,
                                 now: WorkingMapCodec.Basis, isTheFiles: Bool, scale: (invAngstromPerPixel: Double, isPhysical: Bool)?) throws {
        guard stored.view == loadedView.specification else {
            throw WorkingMapCodec.Refusal("it was made on another view of the file (\(stored.view.provenanceSummary ?? "the whole file")) "
                + "than the one open now")
        }
        guard stored.width == descriptor.rx, stored.height == descriptor.ry else {
            throw WorkingMapCodec.Refusal("it has \(stored.width) × \(stored.height) positions and the scan has \(descriptor.rx) × \(descriptor.ry)")
        }
        let isRecorded = recordedStep(of: context, stored.kind) != nil
        if let refusal = WorkingMapCodec.refusal(context, now: now, runIsRecorded: isRecorded,
                                                 windowHoldsTheFilesCalibration: isTheFiles) { throw refusal }
        if let scale, !isRecorded {
            let here = acomScaleSemantics
            guard here.provenance.isPhysical ? here.invAngstromPerPixel == scale.invAngstromPerPixel : !scale.isPhysical else {
                throw WorkingMapCodec.Refusal("the diffraction scale is not the one it was made with. Run it again")
            }
        }
    }

    private func restorePhaseMap(_ stored: StoredWorkingMap, for descriptor: DatasetDescriptor, now: WorkingMapCodec.Basis,
                                 isTheFiles: Bool, epoch: Int) async throws -> (WorkingMapCodec.Context?, note: String?) {
        let header = try await Task.detached(priority: .userInitiated) { try WorkingMapCodec.phaseHeader(from: stored) }.value
        guard epoch == datasetSession.epoch, phaseMapping.map == nil else { return (nil, nil) }
        try checkWorkingMap(stored, header.context, descriptor, now: now, isTheFiles: isTheFiles,
                            scale: (header.run.invAngstromPerPixel, header.run.qScaleIsPhysical))
        let setup: PhaseSetupRecord.Restored
        switch header.setup.restored(held: heldAndLibraryCrystalModels) {
        case .success(let value): setup = value
        case .failure(let refusal): throw WorkingMapCodec.Refusal(refusal.reason)
        }
        let record = try WorkingMapCodec.runRecord(from: header, reference: setup.reference, matching: setup.matching)
        let slots = setup.phases
        let candidateSlots = slots.indices.filter { !slots[$0].isMatrix }
        guard let matrixSlot = slots.firstIndex(where: \.isMatrix), candidateSlots.count == slots.count - 1 else {
            throw WorkingMapCodec.Refusal("its phase list cannot be read")
        }

        // Off the main actor: the structures' reflections, or every reference orientation of a run with typed zone axes.
        let map: PhaseMap
        var library: PhaseReferenceLibrary?, structures: StructurePhaseMapping?, note: String?
        if let runHeader = header.structureRun {
            let (matrix, candidates, _) = structurePhases(slots, matrixSlot: matrixSlot, candidateSlots: candidateSlots)
            let found = try await Task.detached(priority: .userInitiated) {
                try WorkingMapCodec.structureRun(from: stored, header: runHeader, matrix: matrix, candidates: candidates)
            }.value
            guard let ordered = PhaseMappingProduct.mapInListOrder(found.map, slotNames: slots.map(\.model.displayName),
                                                                   matrixSlot: matrixSlot, candidateSlots: candidateSlots) else {
                throw WorkingMapCodec.Refusal("its phase list cannot be read")
            }
            (map, structures) = (ordered, found)
        } else {
            let definitions = Self.phaseDefinitions(of: slots)
            let names = definitions.map(\.displayName)
            map = try await Task.detached(priority: .userInitiated) {
                try WorkingMapCodec.typedPhaseMap(from: stored, header: header, phaseNames: names, matrixPhaseIndex: matrixSlot)
            }.value
            var settings = setup.reference
            settings.kMaxInvAngstrom = record.libraryKMaxInvAngstrom
            let built = settings, entries = record.libraryEntryCount
            library = await Task.detached(priority: .userInitiated) {
                (try? PhaseReferenceLibrary.build(phases: definitions, settings: built)).flatMap { $0.entries.count == entries ? $0 : nil }
            }.value
            if library == nil { note = "which disks each phase took is not shown, because its reference orientations are built differently now" }
        }
        guard epoch == datasetSession.epoch else { return (nil, nil) }
        // The record's newest phase run has put the list back by now (`restorePhaseSetupFromLineage`); without one the map's own does.
        if phaseMapping.phases.isEmpty { applyPhaseSetup(setup, of: header.setup) }
        phaseMapping.publish(map, ranWith: record, library: library, structureRun: structures, setup: header.setup)
        return (header.context, note)
    }

    /// The precipitate objects follow from the phase map: made again at the size the session counted from, and credited to the run that
    /// made them, when that is what they are.
    private func restorePrecipitateObjects() async {
        let kind = "precipitate_objects"
        let standing = replay.lineage.activeNodes().last { $0.kind == kind }
        if let text = standing?.parameters["minimum_object_area_px"], let area = Int(text), area > 0 {
            precipitateClassification.minimumObjectAreaPx = area
        }
        await publishPrecipitateClassificationFromPhaseMap(records: false)
        guard let standing, precipitateClassification.result != nil, standing.parameters == objectsRunParameters,
              let phaseStep = replay.producedStep[StoredWorkingMap.Kind.phase.rawValue],
              standing.inputs?.contains(where: { $0.step == phaseStep }) == true else { return }
        replay.creditRestoredProduct(kind: kind, step: standing.id)
    }
}
