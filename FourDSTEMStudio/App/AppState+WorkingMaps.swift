//
//  AppState+WorkingMaps.swift
//  Role: the strain, orientation and phase maps of this window and the session file (#576): which of them a save carries, and how they
//        come back when the session opens. The file's side is `WorkingMapStore`, the meaning `WorkingMapCodec`.
//
//  A map that comes back is the map: its room, its reports, its exports and the next run's controls find what they found before the file
//  was closed. It belongs to the run in the session's record that made it, so the record decides whether it is still current, exactly
//  as for a map made in this window. A map that cannot be used is left in the file, and the Output says why.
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
    func heldWorkingMaps() -> [WorkingMapCodec.Source] {
        guard descriptor != nil else { return [] }
        let view = loadedView.specification
        func step(_ kind: StoredWorkingMap.Kind) -> String? { lineageProducer(ofKind: kind.rawValue)?.id }
        return [
            WorkingMapCodec.source(of: strain, view: view, lineageStep: step(.strain)),
            WorkingMapCodec.source(of: acomSession, model: resolvedACOMModel, view: view, lineageStep: step(.orientation)),
            WorkingMapCodec.source(of: phaseMapping, view: view, lineageStep: step(.phase)),
        ].compactMap { $0 }
    }

    /// The runs behind maps that are about to be written stay in the record (ADR 047 R3 folds a run nothing was kept of into the next
    /// one), or the file would hold a map of a run it no longer names. Marked before the record is captured; undone when the save fails.
    func markLineageMapsKept(_ maps: [WorkingMapCodec.Source]) -> [(step: String, previous: String?)] {
        maps.compactMap { map in
            guard let node = lineageNode(named: map.lineageStep, kind: map.kind.rawValue), node.product == nil else { return nil }
            replay.markProduct(step: node.id, as: "The \(map.kind.name), kept in the session")
            return (node.id, nil)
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
        var restored: [StoredWorkingMap.Kind] = []
        for read in reads {
            guard epoch == datasetSession.epoch else { return }
            switch read {
            case .refused(let kind, let reason):
                sayWorkingMapNotUsed(kind, reason)
            case .map(let stored):
                do {
                    let note = try await restoreWorkingMap(stored, for: descriptor, epoch: epoch)
                    guard epoch == datasetSession.epoch else { return }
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
            + ListFormatter.localizedString(byJoining: restored.map { "the \($0.name)" }) + ".")
        refreshPrecipitateJoins()
    }

    private func sayWorkingMapNotUsed(_ kind: StoredWorkingMap.Kind, _ reason: String) {
        activityLog.record("The session's \(kind.name) is not used: \(reason). It stays in the session file.")
    }

    /// One map back into its room; what is worth saying about it, or a refusal.
    private func restoreWorkingMap(_ stored: StoredWorkingMap, for descriptor: DatasetDescriptor, epoch: Int) async throws -> String? {
        switch stored.kind {
        case .strain:
            let (map, header) = try await Task.detached(priority: .userInitiated) { try WorkingMapCodec.strain(from: stored) }.value
            guard epoch == datasetSession.epoch else { return nil }
            try checkWorkingMap(stored, header.context, descriptor)
            guard strain.map == nil else { return nil }
            WorkingMapCodec.restore(map, header, into: strain)
            replay.creditRestoredProduct(kind: stored.kind.rawValue, step: header.context.lineageStep)
            return nil
        case .orientation:
            let (map, header) = try await Task.detached(priority: .userInitiated) { try WorkingMapCodec.orientation(from: stored) }.value
            guard epoch == datasetSession.epoch else { return nil }
            try checkWorkingMap(stored, header.context, descriptor)
            guard acomSession.orientationMap == nil else { return nil }
            let note = try WorkingMapCodec.restore(map, header, into: acomSession, held: heldAndLibraryCrystalModels) { model, cif in
                if let cif {
                    holdCrystalModel(model)
                    acomSession.importedCIFSources[model.id] = cif
                } else {
                    holdLibraryPhase(id: model.id)
                }
            }
            replay.creditRestoredProduct(kind: stored.kind.rawValue, step: header.context.lineageStep)
            return note
        case .phase:
            return try await restorePhaseMap(stored, for: descriptor, epoch: epoch)
        }
    }

    /// The scan and the view a map belongs to must be the loaded ones. When the session's record holds the run that made it, the record
    /// says whether the map is still current; without that run the calibration has to be the map's own.
    private func checkWorkingMap(_ stored: StoredWorkingMap, _ context: WorkingMapCodec.Context, _ descriptor: DatasetDescriptor) throws {
        guard context.view == loadedView.specification else {
            throw WorkingMapCodec.Refusal("it was made on another view of the file (\(context.view.provenanceSummary ?? "the whole file")) "
                + "than the one open now")
        }
        guard stored.width == descriptor.rx, stored.height == descriptor.ry else {
            throw WorkingMapCodec.Refusal("it has \(stored.width) × \(stored.height) positions and the scan has \(descriptor.rx) × \(descriptor.ry)")
        }
        guard lineageNode(named: context.lineageStep, kind: stored.kind.rawValue) == nil else { return }
        let calibration = calibrationSession.calibration
        let now = PhaseMappingProduct.CalibrationStamp(
            calibration: calibration, referenceOrigin: calibration.referenceOrigin(detectorQX: descriptor.qx, detectorQY: descriptor.qy).point)
        if let refusal = WorkingMapCodec.calibrationRefusal(context, current: now) { throw refusal }
    }

    private func restorePhaseMap(_ stored: StoredWorkingMap, for descriptor: DatasetDescriptor, epoch: Int) async throws -> String? {
        let header = try await Task.detached(priority: .userInitiated) { try WorkingMapCodec.phaseHeader(from: stored) }.value
        guard epoch == datasetSession.epoch, phaseMapping.map == nil else { return nil }
        try checkWorkingMap(stored, header.context, descriptor)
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
        guard epoch == datasetSession.epoch else { return nil }
        // The record's newest phase run has put the list back by now (`restorePhaseSetupFromLineage`); without one the map's own does.
        if phaseMapping.phases.isEmpty { applyPhaseSetup(setup, of: header.setup) }
        phaseMapping.publish(map, ranWith: record, library: library, structureRun: structures, setup: header.setup)
        replay.creditRestoredProduct(kind: stored.kind.rawValue, step: header.context.lineageStep)
        await restorePrecipitateObjects()
        return note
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
