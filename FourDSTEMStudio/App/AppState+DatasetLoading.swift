//
//  AppState+DatasetLoading.swift
//  The stages of a dataset load: the preview, the cube in memory, progress, and unwinding a load that was cancelled.
//

import Foundation
import ShellLayout
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    /// Sample a cheap preview before the expensive passes, so the open shows
    /// something real early. Bounded by a byte budget rather than a fixed grid,
    /// so the wait is roughly the same on a 64² and a 512² detector.
    /// Failure is not fatal; the status strip records why it was unavailable.
    func buildDatasetPreview() async {
        guard let fourD = datasetSession.fourD, let d = descriptor, d.is4D else { return }
        let epoch = datasetSession.epoch
        beginDatasetLoadingStage("Sampling a preview…")
        let previewResult = await PendingLoad.makePreview(
            data: fourD, descriptor: d, cancellation: datasetSession.loadCancellation,
            progress: previewProgressHandler(
                rows: DatasetPreviewBuilder.sampledRowCount(
                    for: d, readBytesPerPattern: fourD.view.readBytesPerPattern
                ), epoch: epoch
            )
        )
        guard datasetSession.epoch == epoch else { return }
        switch previewResult {
        case .success(let preview): datasetSession.publishPreview(preview)
        case .failure(let error):
            if !(error is CancellationError) {
                statusText = "Preview unavailable: \(Self.errorDetail(error))"
            }
        }
    }

    /// Hold the cube in memory when this machine admits it, before the first
    /// whole-cube pass so that pass benefits from it.
    /// Reported in the same two quantities L1 established — patterns and MB —
    /// because on a multi-gigabyte cube this read is the longest single phase
    /// of the whole open. A silent preload would reintroduce the stall L1 just
    /// removed, one layer down (invariant I5). It is a *distinct* phase from
    /// the one L1 wired: L1 routes the first analysis pass, this is the read
    /// into the buffer that happens before it.
    /// Does nothing visible when the cube is not admitted, which today is
    /// always — the shipped default request is `.streamed` (`.automatic` was
    /// dropped, v2 S3), and nothing in the UI requests `.resident` yet.
    /// `keepInMemory` nil: the default rule decides (#314), a cube whose held size fits a quarter of the RAM beside what
    /// other windows hold is kept; true or false: the configurator's switch, as the person set it.
    func preloadResidentCube(keepInMemory choice: Bool? = nil) async {
        guard let fourD = datasetSession.fourD, let d = descriptor else { return }
        let totalPatterns = d.ry * d.rx
        guard totalPatterns > 0 else { return }
        let cubeBytes = fourD.residentByteCountIfHeld
        let elsewhere = residency.bytesHeldElsewhere()
        let physical = ProcessInfo.processInfo.physicalMemory
        let refused = KeepInMemoryDecision.decideOnThisMac(cubeBytes: cubeBytes) == .refused
        let keepInMemory: Bool
        if refused {
            keepInMemory = false
            residency.explain("Streaming: \(displayByteString(cubeBytes)) is above what this Mac's GPU can hold in one buffer.")
        } else if let choice {
            keepInMemory = choice
            residency.explain(choice ? "Kept in memory: Keep in memory was on when it was opened."
                                     : "Streaming: Keep in memory was off when it was opened.")
        } else {
            keepInMemory = KeepInMemoryDecision.keepsByDefault(cubeBytes: cubeBytes, heldElsewhere: elsewhere, physicalMemory: physical)
            residency.explain(KeepInMemoryDecision.defaultReason(cubeBytes: cubeBytes, heldElsewhere: elsewhere, physicalMemory: physical))
        }
        // What one position takes in memory: the stored bit depth (#260), not Float32.
        let heldBytesPerPattern = fourD.residentByteCountIfHeld / totalPatterns
        // The per-open "Keep in memory" switch is the only caller that asks
        // for `.resident`; `preload` stamps the seam's mode, so it is set first.
        if keepInMemory { await residency.request(.resident, on: fourD) }
        let held = await residency.preload(fourD, cancellation: datasetSession.loadCancellation) { [weak self] fraction in
            guard let self, self.datasetSession.isLoading else { return }
            let processed = min(
                totalPatterns, max(0, Int((fraction * Double(totalPatterns)).rounded()))
            )
            self.reportDatasetLoadingProgress(
                fraction,
                SystemMonitor.scanProgressStatus(
                    "Loading into memory", processed: processed,
                    total: totalPatterns, descriptor: d, bytesPerPattern: heldBytesPerPattern
                )
            )
        }
        // CR1 4a: a cancelled preload is the user's own Cancel, not a failure to hold.
        if keepInMemory, !held, !datasetSession.loadWasCancelled { statusText = "Could not hold the cube in memory; streaming" }
    }

    /// Give the cube's memory back. Streaming resumes on the next pass, with
    /// identical numbers — the parity harness asserts exactly that.
    func releaseResidentCube() async {
        await residency.release(datasetSession.fourD)
    }

    /// The tail every load runs after a step that can notice a cancel: true
    /// means "stop". A load stops when its OWN token is cancelled or the
    /// current one is, but resets the session only while its own load is still
    /// the current one — a superseded load's tail must not discard whatever
    /// load replaced it (S18; the owned cancel token of S5 stopped it clearing
    /// busy, not this).
    /// `orNoDataset` also stops (and resets) when `activate` left nothing
    /// loaded — the failure path that presents its own error.
    func unwindLoadIfNeeded(
        owner: AnalysisCancellationToken?, orNoDataset: Bool = false
    ) async -> Bool {
        let cancelled = (owner?.isCancelled ?? false) || datasetSession.loadWasCancelled
        guard cancelled || (orNoDataset && !hasDataset) else { return false }
        if let owner, datasetSession.loadCancellation === owner {
            await discardPartialLoad()
        }
        return true
    }

    /// Unwind a cancelled open back to the welcome screen.
    /// **The failure mode this is written against is a half-loaded dataset that
    /// LOOKS loaded** — an inspector showing dimensions and a calibration for a
    /// cube whose pixels were never read. That would be worse than having no
    /// cancel at all, because every number computed afterwards would be about
    /// data the app never finished reading.
    /// The invariant that makes it tractable: `hasDataset` is
    /// `descriptor?.is4D == true`, and every workspace view is gated on the
    /// descriptor. So clearing the descriptor is what returns the app to the
    /// welcome screen, and the rest of this is releasing what was already
    /// allocated rather than hiding it.
    /// Internal rather than private **so the invariant can be tested**: the
    /// value of this function is entirely in what it leaves behind, and a test
    /// that could not call it would be testing the button instead of the
    /// property.
    func discardPartialLoad() async {
        if let fourD = datasetSession.fourD { await residency.release(fourD) }
        residency.reset()
        loadedView.reset()
        datasetSession.clearReaderAndArray()
        descriptor = nil
        datasetSession.clearDatasetListAndPreview()
        clearCalibration()
        unsavedWork.clear()   // the dataset before is gone, and what it held with it: nothing left to ask about (#583)
        // A cancelled open must not be remembered — owner decision: you
        // cancelled because it was the wrong file, so promoting it to the
        // top of Recents is precisely backwards. `openFileAsync` also defers
        // `rememberOpenedDataset` until the load has actually finished, so
        // on the normal path there is nothing here to undo.
        if let openURL {
            openURL.stopAccessingSecurityScopedResource()
            self.openURL = nil
        }
        sessionSidecar.release()
        gates.clearSidecarRestoreFailure() // paired with release() // v2 S7
        // The sidecar inventory (Results badge, session tree) describes the
        // dataset just discarded; `openFile` clears it only when the NEXT
        // dataset starts, so without this the sidebar kept its Results badge
        // on the welcome screen.
        sessionInventory = .empty
        sessionLoadSpecification = nil
        datasetSession.advanceEpochAfterDiscard()
        operationCenter.reset()
        statusText = "Load cancelled"
    }

    /// Returns the load's token: pass it to `finishDatasetLoading(owner:)`
    /// so this load's tail can only ever end this load (S5).
    @discardableResult
    func beginDatasetLoading(_ status: String) -> AnalysisCancellationToken {
        let load = datasetSession.beginLoading(status)
        operationCenter.setBusy(true)
        progress = nil
        statusText = status
        return load
    }

    /// A superseded or already-finished load's tail touches nothing — not the
    /// session's loading state, and not the newer load's busy flag.
    func finishDatasetLoading(owner load: AnalysisCancellationToken) {
        guard datasetSession.finishLoading(owner: load) else { return }
        operationCenter.setBusy(false)
        progress = nil
    }

    /// A named phase with no knowable denominator: spinner, no percentage.
    /// Deliberately does **not** fabricate a fraction — see the
    /// `datasetSession.loadingProgress` doc comment.
    func beginDatasetLoadingStage(_ status: String) {
        guard datasetSession.isLoading else { return }
        datasetSession.beginLoadingStage(status)
        if activeOperation == nil { progress = nil }
        statusText = status
    }

    /// A measured phase: `fraction` must come from work actually completed,
    /// never from an estimate of how far through the open we probably are.
    func reportDatasetLoadingProgress(_ fraction: Double, _ status: String) {
        guard datasetSession.isLoading else { return }
        let clipped = min(1, max(0, fraction))
        datasetSession.reportLoadingProgress(clipped, status)
        if activeOperation == nil { progress = clipped }
        statusText = status
    }
}
