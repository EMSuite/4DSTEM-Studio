//
//  AppState+SaveSession.swift
//  Role: File > Save Session (#576): everything this window holds of the dataset's analysis goes into its session file at once, the
//        calibration, the detected disks, the disk labels, the strain, orientation and phase maps and the recipe. And which finished
//        results are not in that file yet, for the question before they would be lost (`AppState+RunGuard.swift`) and the sidebar.
//
//  Save Current Result to Session keeps a picture for Results. This command keeps the work: the maps come back as maps
//  (`restoreWorkingMaps`). Neither removes what the other wrote.
//

import Foundation
#if canImport(DSTEMCore)
import DSTEMCore
import DSTEMSession
#endif
import ShellLayout

extension AppState {

    // MARK: - What is not saved yet

    /// The results of a run that this window holds and its session file does not. A map of a region is a trial and never counts; a
    /// result that another one has replaced is gone and is not asked about. While a dataset loads, the open was already answered for,
    /// and a second one keeps its own refusal ("Already opening a dataset").
    var unsavedResults: [UnsavedWork.Item] {
        guard descriptor != nil, !unsavedWork.isWaived, !openInFlight, !datasetSession.isLoading else { return [] }
        return UnsavedWork.Item.allCases.filter { unsavedWork.isUnsaved($0) && holds($0) }
    }

    private func holds(_ item: UnsavedWork.Item) -> Bool {
        switch item {
        case .disks: resultPresentation.braggVectors != nil
        case .strain: strain.map != nil
        case .orientation: acomSession.orientationMap != nil && acomSession.lastRunScope == .fullScan
        case .phase: phaseMapping.map != nil && phaseMapping.lastSetup != nil && phaseMapping.lastRun?.region == nil
        }
    }

    /// What a save with these disks and maps keeps.
    func carriedItems(vectors: BraggVectors?, maps: [WorkingMapCodec.Source]) -> [UnsavedWork.Item] {
        (vectors == nil ? [] : [.disks]) + maps.map { UnsavedWork.Item($0.kind) }
    }

    // MARK: - Save Session

    /// Whether the command can run now. A running analysis keeps it off: a save takes the window's one operation.
    var maySaveSession: Bool {
        descriptor != nil && !isBusy && !datasetSession.isLoading && gates.mayWriteSidecar
    }

    /// Writes the session file. True once it is written; false when it was refused, cancelled or failed, which it has said by then.
    @discardableResult
    func saveSession() async -> Bool {
        guard let descriptor, !datasetSession.isLoading else {
            present(SimpleError("No dataset is open."))
            return false
        }
        guard !isBusy else {
            statusText = "Session not saved — wait for \(activeOperation ?? "the running analysis") to finish, or stop it first"
            return false
        }
        // Same gate as every other rewrite (`saveCalibrationToSessionSidecar`).
        if let refusal = gates.sidecarRewriteRefusal() {
            present(SimpleError(refusal))
            return false
        }
        guard let url = writableSessionSidecarURL(for: descriptor) else { return false }

        // Everything the file is to hold, as it stands now.
        let specification = loadedView.specification
        let calibration = sessionPixelCalibration(descriptor: descriptor)
        let vectors = resultPresentation.braggVectors
        let vectorsWithoutRecipe = resultPresentation.braggVectorsWithoutRecipe
        let source = SessionSourceStamp(sourcePath: descriptor.filePath, shape: descriptor.shape)
        // Labels this view refused to restore stay as the file has them (`saveCalibrationToSessionSidecar`).
        let labelsWithheld = !diskCentreLabels.isEmpty && diskCentreLabels.sidecarHoldsUnrestoredLabels
        let labels: String?
        do {
            labels = diskCentreLabels.isEmpty || labelsWithheld
                ? nil : String(decoding: try diskCentreLabels.encodedJSON(frame: DiskCentreLabelStore.frameTag(specification)), as: UTF8.self)
        } catch {
            present(error)
            return false
        }
        let maps = heldWorkingMaps()
        let stamp = unsavedWork.stamp(for: carriedItems(vectors: vectors, maps: maps))
        let epoch = datasetSession.epoch
        let token = beginCancellableOperation("Session file", status: "Saving the session…")
        defer { finishCancellableOperation(token) }
        let marks = markLineageMapsKept(maps)
        let recipe = replay.recordForSaving
        do {
            let progress: @Sendable (Double) -> Void = { [weak self] fraction in
                Task { @MainActor [weak self] in
                    self?.updateCancellableOperation(token, progress: fraction, status: "Saving the session… \(Int(fraction * 100)) %")
                }
            }
            let omission = try await Task.detached(priority: .userInitiated) {
                try BraggVectorEMDWriter.mergeSessionWork(
                    vectors: vectors, workingMaps: try maps.map { try $0.stored() },
                    qWidth: descriptor.qx, qHeight: descriptor.qy, calibration: calibration, to: url,
                    loadSpecification: specification, replayRecord: recipe, source: source, diskCentreLabelsJSON: labels,
                    vectorsWithoutRecipe: vectorsWithoutRecipe, cancellation: token, progress: progress)
            }.value
            reportLineageOmission(omission)
            guard isCurrentOperation(token), datasetSession.epoch == epoch else { return false }
            unsavedWork.saved(stamp)
            sessionSidecar.noteWritten()
            sessionLoadSpecification = specification   // the file now records this view
            let inventoryError = await refreshSessionInventory(from: url) {
                self.isCurrentOperation(token) && self.datasetSession.epoch == epoch
            }
            guard isCurrentOperation(token), datasetSession.epoch == epoch else { return true }
            let saved = inventoryError.map { "Saved the session, but Results could not be refreshed: \($0)" }
                ?? "Saved the session → \(url.lastPathComponent)"
            statusText = labelsWithheld ? saved + " · " + DiskCentreLabelStore.withheldLabelsLine : saved
            sayWhatWasNotSaved(with: maps)
            rememberSidecarGrant(url, for: descriptor, what: "The session")
            return true
        } catch BraggVectorEMDWriter.WriterError.cancelled {
            marks.forEach(undoLineageProductMark)
            guard isCurrentOperation(token) else {
                activityLog.record("Saving the session was cancelled before it was written — superseded by another dataset or task; "
                    + "nothing was saved to \(url.lastPathComponent)")
                return false
            }
            statusText = "Session save cancelled"
            return false
        } catch {
            marks.forEach(undoLineageProductMark)
            guard isCurrentOperation(token) else { return false }
            present(error)
            return false
        }
    }

    /// Takes one map out of the session file. What the window holds stays, counts as not saved, and the next save would write it again.
    func removeKeptMap(_ kind: StoredWorkingMap.Kind) async {
        guard let descriptor, !isBusy else { return }
        if let refusal = gates.sidecarRewriteRefusal() {
            present(SimpleError(refusal))
            return
        }
        let url = sessionSidecar.location(for: descriptor)
        let calibration = sessionPixelCalibration(descriptor: descriptor)
        let specification = loadedView.specification
        let recipe = replay.recordForSaving
        let source = SessionSourceStamp(sourcePath: descriptor.filePath, shape: descriptor.shape)
        let epoch = datasetSession.epoch
        let token = beginCancellableOperation("Session result removal", status: "Removing the \(kind.name)…")
        defer { finishCancellableOperation(token) }
        do {
            let omission = try await Task.detached(priority: .userInitiated) {
                try BraggVectorEMDWriter.removeWorkingMap(
                    kind, qWidth: descriptor.qx, qHeight: descriptor.qy, calibration: calibration, from: url,
                    loadSpecification: specification, replayRecord: recipe, source: source, cancellation: token)
            }.value
            reportLineageOmission(omission)
            guard isCurrentOperation(token), datasetSession.epoch == epoch else { return }
            sessionSidecar.noteWritten()
            sessionLoadSpecification = specification
            if holds(UnsavedWork.Item(kind)) { unsavedWork.landed(UnsavedWork.Item(kind)) }
            let inventoryError = await refreshSessionInventory(from: url) {
                self.isCurrentOperation(token) && self.datasetSession.epoch == epoch
            }
            guard isCurrentOperation(token), datasetSession.epoch == epoch else { return }
            statusText = inventoryError.map { "Removed the \(kind.name), but Results could not be refreshed: \($0)" }
                ?? "Removed the \(kind.name) from \(url.lastPathComponent)"
        } catch BraggVectorEMDWriter.WriterError.cancelled {
            guard isCurrentOperation(token) else { return }
            statusText = "Session result removal cancelled"
        } catch {
            guard isCurrentOperation(token) else { return }
            present(error)
        }
    }

    /// A map the window shows and the file does not keep: a trial of a region or a preview, or a map of grains.
    private func sayWhatWasNotSaved(with maps: [WorkingMapCodec.Source]) {
        var left: [String] = []
        if acomSession.orientationMap != nil, !maps.contains(where: { $0.kind == .orientation }) { left.append("the orientation preview") }
        if phaseMapping.map != nil, !maps.contains(where: { $0.kind == .phase }) {
            left.append(phaseMapping.lastRun?.orientationSource == .grains ? "the grain map" : "the phase map of a region")
        }
        guard !left.isEmpty else { return }
        activityLog.record("Not in the session file: " + SentenceList.and(left)
            + ". Save Current Result to Session keeps a picture.")
    }
}
