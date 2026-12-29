import Foundation
#if canImport(DSTEMCore)
import DSTEMCore
import DSTEMSession
#endif
import ShellEDXModel

/// Lifecycle orchestration for the `DatasetSession` owner: window-level
/// recovery, navigation and error presentation.
extension AppState {

    /// #538, the one rule: every analysis setting that depends on the dataset returns to its default when another dataset
    /// opens in this window (py4DSTEM takes every setting per call, so nothing carries there either). A new setting joins
    /// its owner's `resetSettingsForNewDataset`; a new owner joins this list. Settings `activate` derives from the new
    /// detector (aperture, disk detection, ellipse radii) are set there. What stays: display choices, the ACOM engine,
    /// imported structures and the active learned model.
    func resetAnalysisSettingsIfNewDataset(_ source: DatasetDescriptor) {
        defer { analysisSettingsDataset = (source.filePath, source.datasetPath) }
        // A fresh window has only defaults.
        guard let previous = analysisSettingsDataset,
              previous.filePath != source.filePath || previous.datasetPath != source.datasetPath else { return }
        calibrationSession.resetSettingsForNewDataset()
        learnedDetection.resetSettingsForNewDataset()
        strain.resetSettingsForNewDataset()
        acomSession.resetSettingsForNewDataset()
        diffractionGroups.settings = DiffractionEmbedding.Settings()
        phaseMapping.resetSettingsForNewDataset()
        precipitateClassification.minimumObjectAreaPx = 1
        assignPrecipitateThickness(nil)
        assignPrecipitateVariantSettings(nil)
        phaseContrast.resetSettingsForNewDataset()
        ptychography.resetSettingsForNewDataset()
    }

    func openRecent(_ recent: RecentDataset) {
        do {
            let resolved = try WorkspaceRecoveryStore.resolve(recent.bookmark)
            if recoveryRecord?.datasetID == recent.id { pendingRecovery = recoveryRecord }
            if resolved.stale { refreshStoredBookmark(for: resolved.url, id: recent.id) }
            openFile(url: resolved.url)
        } catch {
            // Two different fates: a volume that is merely NOT MOUNTED keeps
            // its recent-list entry — deleting it would destroy the only
            // place the NAS path is shown, for a dataset that is otherwise
            // fine — while a genuinely dead bookmark is still removed.
            // `.withoutMounting` is what makes the unmounted case reach this
            // catch fast instead of freezing the UI ~30 s per click.
            if let volume = WorkspaceRecoveryStore.unmountedVolumeName(
                forBookmark: recent.bookmark
            ) {
                presentOpenFailure(SimpleError(
                    "The volume “\(volume)” is not mounted. Connect it in Finder, then open the dataset again."
                ))
            } else {
                // `removeRecent`, not `recents.remove`: a dead entry that is
                // also the recovery record's must take the record with it, or
                // "Reopen Last Dataset" stays offered for an entry that no
                // longer exists and answers "No recoverable dataset" (S5).
                // A bookmark that fails to resolve (the volume case is above)
                // means the file is gone: "renew permission" was the wrong advice.
                removeRecent(recent)
                presentOpenFailure(SimpleError(
                    "“\(recent.displayName)” can no longer be found — it was moved, renamed or deleted, so it was removed from Recents. Open it again with File › Open Dataset…"
                ))
            }
        }
    }

    func reopenLastDataset() {
        guard let record = recoveryRecord else {
            present(SimpleError("No recoverable dataset is available.")); return
        }
        guard let recent = recents.entry(withID: record.datasetID) else {
            // A record whose Recents entry is gone can never reopen: drop it
            // so the Reopen command stops being offered, and name the file
            // rather than answering a visible command with "none". // S5
            recoveryRecord = nil
            WorkspaceRecoveryStore.clearRecovery()
            let name = URL(fileURLWithPath: record.datasetID).lastPathComponent
            presentOpenFailure(SimpleError("“\(name)” is no longer in Recents. Open it again with File › Open Dataset…"))
            return
        }
        openRecent(recent)
    }

    func removeRecent(_ recent: RecentDataset) {
        recents.remove(id: recent.id)
        if recoveryRecord?.datasetID == recent.id {
            recoveryRecord = nil
            WorkspaceRecoveryStore.clearRecovery()
        }
    }

    func rememberOpenedDataset(_ url: URL) {
        do {
            let bookmark = try WorkspaceRecoveryStore.bookmark(for: url)
            let id = url.standardizedFileURL.path
            recents.remember(RecentDataset(id: id, displayName: url.lastPathComponent,
                                           bookmark: bookmark, lastOpened: Date()))
            recoveryRecord = DatasetRecoveryRecord(
                datasetID: id, bookmark: bookmark,
                selectedX: selectedScan.x, selectedY: selectedScan.y,
                analysisMode: navigation.analysisMode.rawValue, updated: Date(),
                loadSpecification: loadedView.specification
            )
            WorkspaceRecoveryStore.saveRecovery(recoveryRecord!)
        } catch {
            statusText = "Loaded data, but recent-file access could not be remembered: \(Self.errorDetail(error))"
        }
    }

    private func refreshStoredBookmark(for url: URL, id: String) {
        guard let bookmark = try? WorkspaceRecoveryStore.bookmark(for: url) else { return }
        recents.updateBookmark(bookmark, forID: id)
    }

    func persistRecoveryPosition() {
        guard descriptor != nil, var record = recoveryRecord else { return }
        record.selectedX = selectedScan.x
        record.selectedY = selectedScan.y
        record.analysisMode = navigation.analysisMode.rawValue
        record.updated = Date()
        // Every stamp restates the frame, so a position persisted after a
        // promote is knowably full-extent, not silently reinterpreted by the
        // next crop-restoring relaunch.
        record.loadSpecification = loadedView.specification
        recoveryRecord = record
        WorkspaceRecoveryStore.saveRecovery(record)
    }

    /// The window is closing: stop what it is running. Without this a running ACOM, ptychography or detection
    /// job kept the CPU busy, and the cube alive through the job's captures, until it ended on its own.
    /// Cooperative, like every Stop: the operation's token is cancelled (`reset` also frees the busy state and
    /// the keep-awake assertion), a dataset load in flight is asked to unwind, and a bound spectroscopy room
    /// lets go of its source and cancels its Auto ID / check runs. Called from the window's `onDisappear`.
    ///
    /// It also lets go of the dataset itself (#426): the resident cube's buffer is released and the reader and array are dropped,
    /// so the file's mapping goes with them. Freeing used to wait for `AppState`'s deinit, and SwiftUI keeps a closed window's
    /// state alive (Instruments, #291: 2.16 GiB cube buffer and the DM4 mapping still held minutes after the close). The returned
    /// task is the cube's release, for tests to await; the window does not wait for it.
    @discardableResult
    func windowClosed() -> Task<Void, Never> {
        operationCenter.reset()
        endOpenLook()   // or its file would load into the closed window
        cancelDatasetLoad()
        if edx.hasImage || edx.isOpening { edx.close() }   // the EDS room lets go of its source and stops its runs
        let fourD = datasetSession.fourD
        residency.reset()
        datasetSession.clearReaderAndArray()
        if let openURL {
            openURL.stopAccessingSecurityScopedResource()
            self.openURL = nil
        }
        return Task { await fourD?.releaseResident() }
    }
}
