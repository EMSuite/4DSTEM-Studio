//
//  SessionSaving.swift
//  Writing the session file (the HDF5 sidecar, py4DSTEM 0.14 / EMD 1.0): the current result, the calibration, Save As, and the
//  access macOS grants to its place.
//

import AppKit
import DiffractoOrientation
import ShellLayout
import UniformTypeIdentifiers
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import CuboPhase
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    func refreshSessionInventory(from url: URL, isCurrent: () -> Bool) async -> String? {
        do {
            let inventory = try await Task.detached(priority: .utility) {
                try BraggVectorEMDWriter.loadInventory(from: url)
            }.value
            guard isCurrent() else { return nil }
            sessionInventory = inventory
            return nil
        } catch { return Self.errorDetail(error) }
    }

    /// First save uses a standard panel, defaulted beside the source dataset.
    /// That user action grants sandbox access to create the companion, and the
    /// grant is remembered by `AppState.sessionSidecar` (S1's seam) so later
    /// opens can read it. The bookmark is stored only after atomic publication:
    /// Foundation cannot bookmark the not-yet-existing URL NSSavePanel returns.
    ///
    /// Location and grant logic used to live here, in a `resolvedSessionSidecarURL`
    /// that consulted its cache BEFORE looking at the descriptor — so once any
    /// dataset's bookmark resolved, every later dataset was handed that same
    /// sidecar. Both moved into `App/SessionSidecarLocator.swift`, which keys the
    /// cache by source path. // v2 S1
    /// Persist the grant for a sidecar the app has just published.
    ///
    /// **Both publish paths must call this, and one of them did not.** Found by
    /// Track B row F1.3h on 2026-08-19: `saveCalibrationToSessionSidecar` wrote
    /// the file — crop and all — and never stored a bookmark, so the grant lived
    /// exactly as long as the launch. Its sibling
    /// `saveCurrentResultToSessionSidecar` had always stored one. The two paths
    /// were indistinguishable to the user and differed only in that.
    ///
    /// Worse, the refusal S1 added told the user to *"Save the session once
    /// (File ▸ Save Calibration to Session Sidecar)… which grants access for
    /// future opens"* — naming the one path that did not. The app printed a
    /// remedy that could not work. (That remedy was retired by Slot 4⅞ lane S:
    /// the sandbox sentence now names Allow Access…, the control that exists.)
    ///
    /// Called only AFTER atomic publication: Foundation cannot bookmark a URL
    /// that does not exist yet, which is why this is a separate step rather than
    /// part of `writableSessionSidecarURL`. // v2 S1
    func rememberSidecarGrant(_ url: URL, for descriptor: DatasetDescriptor, what: String) {
        do {
            try sessionSidecar.remember(url, for: descriptor)
        } catch {
            statusText = "Saved \(what); choose the session file again after relaunch"
            errorMessage = "\(what) was saved to \(url.lastPathComponent), but \(AppName.display) could not "
                + "remember access for a future launch: \(Self.errorDetail(error))"
        }
    }

    /// Error text that names the failure, not just restates its human summary:
    /// the domain and code, plus the underlying error where the real cause
    /// hides. The sidecar-grant and recent-file "could not remember access"
    /// reports read identically to a real sandbox denial without this. The
    /// cause of one such report (2026-09-17, `docs/open-items.md`) was
    /// `errSecCSStaticCodeChanged` (-67034), which a bare `localizedDescription`
    /// ("The file couldn't be opened") never showed. Same shape as
    /// `Core/ML/LearnedDiskDetector.swift`'s runtime-error text. Delegates to
    /// `Session/SessionSidecarLocator.swift`'s `sessionErrorDetail` — that
    /// file needs the identical formatting and `Session/` may not depend on
    /// `App/`, so the canonical body lives there and this is the `App/`-side
    /// name every existing call site already uses.
    static func errorDetail(_ error: Error) -> String { sessionErrorDetail(error) }

    /// The panel that asks, once per dataset, where its session file goes. It said "Choose Session Sidecar" and "the
    /// companion file mac4DSTEM may update and reopen": two words of ours for one of the user's.
    enum SessionSavePanelWording {
        static let title = "Save Session"
        static let message = "Choose where \(AppName.display) keeps this dataset's analysis. It is reopened with the dataset."

        /// The dataset was opened without its session (#576).
        static func message(aside name: String) -> String {
            "\(name) was left aside when this dataset was opened, and stays as it is. " + message
        }

        static func refusal(aside name: String) -> String {
            "\(name) was left aside when this dataset was opened, and stays as it is. Choose another name for this window's session."
        }
    }

    func writableSessionSidecarURL(for descriptor: DatasetDescriptor) -> URL? {
        let current = sessionSidecar.location(for: descriptor), aside = sessionSidecar.isSetAside(current)
        if !aside, let granted = sessionSidecar.grant(for: descriptor) { return granted }
        guard let url = runSidecarSavePanel(
            title: SessionSavePanelWording.title,
            message: aside ? SessionSavePanelWording.message(aside: current.lastPathComponent) : SessionSavePanelWording.message,
            suggesting: aside ? sessionSidecar.freeLocation(forSourcePath: descriptor.filePath)
                : sessionSidecar.derivedLocation(forSourcePath: descriptor.filePath)
        ) else {
            statusText = "Session not saved"
            return nil
        }
        guard !sessionSidecar.isSetAside(url) else {
            present(SimpleError(SessionSavePanelWording.refusal(aside: url.lastPathComponent)))
            return nil
        }
        sessionSidecar.adopt(url, for: descriptor)
        return url
    }

    /// Save the current scalar or scan-shaped scientific RGBA result to the stable companion
    /// `<source>.mac4dstem.h5`. Existing BraggVectors are preserved when the
    /// current session has none, and a current detection replaces the saved
    /// vectors together with the map in one atomic publication.
    func saveCurrentResultToSessionSidecar() {
        guard let descriptor else { return }
        // Same rewrite gate as the calibration save — see
        // `saveCalibrationToSessionSidecar`. // v2 S7
        if let refusal = gates.sidecarRewriteRefusal() {
            present(SimpleError(refusal))
            return
        }
        let scalarMap: ScalarResultMap?
        let rgbaMap: RGBAResultMap?
        let metadata: (kind: String, displayName: String, valueUnits: String) =
            resultPresentation.product.map { ($0.kind, $0.displayName, $0.valueUnits) }
            ?? currentScalarResultMetadata
        if let map = currentScalarResultMapForPersistence() {
            scalarMap = map
            rgbaMap = nil
        } else if let image = resultPresentation.resultRGBA,
                  image.width == descriptor.rx, image.height == descriptor.ry {
            let persistence = currentResultPersistenceMetadata
            scalarMap = nil
            rgbaMap = RGBAResultMap(
                width: image.width, height: image.height, rgba: image.rgba,
                kind: metadata.kind, displayName: metadata.displayName,
                valueUnits: metadata.valueUnits,
                pixelSizeRow: persistence.row,
                pixelSizeColumn: persistence.column,
                pixelUnits: persistence.units,
                provenance: persistence.provenance
            )
        } else {
            present(SimpleError("No scalar or scan-shaped RGBA result is available to save."))
            return
        }
        guard let url = writableSessionSidecarURL(for: descriptor) else { return }
        let pixelCalibration = sessionPixelCalibration(descriptor: descriptor)
        let vectors = resultPresentation.braggVectors
        // Disks restored without a recipe are saved as such, or the reopen
        // after this save refuses them (mac4DSTEM#61).
        let vectorsWithoutRecipe = resultPresentation.braggVectorsWithoutRecipe
        // The picture goes to Results, and the maps the window holds go with it as maps (#576).
        let maps = heldWorkingMaps()
        let unsaved = unsavedWork.stamp(for: carriedItems(vectors: vectors, maps: maps))
        let picture = resultPresentation.productNumber
        let epoch = datasetSession.epoch
        let token = beginCancellableOperation(
            "Session file", status: "Saving \(metadata.displayName)…"
        )
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.finishCancellableOperation(token) }
            var productMark: (step: String, previous: String?)?
            var mapMarks: [(step: String, previous: String?)] = []
            do {
                let progressUpdate: @Sendable (Double) -> Void = { [weak self] fraction in
                    Task { @MainActor [weak self] in
                        self?.updateCancellableOperation(
                            token, progress: fraction,
                            status: "Saving \(metadata.displayName)… \(Int(fraction * 100)) %"
                        )
                    }
                }
                // Captured on the MainActor before the detached write: the
                // view the products belong to, and the session recipe. Every
                // rewrite restates BOTH — a result save that omitted the
                // specification silently erased the crop attribute from the
                // sidecar (found by S5). // v2 S5
                let specification = loadedView.specification
                // The run that made this map stops being collapsible (ADR 047
                // R3) — marked BEFORE the lineage is captured, so the file that
                // carries the map also names its run; undone if the save fails.
                productMark = self.markLineageProductSaved(
                    productKind: scalarMap?.kind ?? rgbaMap?.kind ?? metadata.kind)
                mapMarks = self.markLineageMapsKept(maps)
                let recipe = replay.recordForSaving
                let sourceStamp = SessionSourceStamp(sourcePath: descriptor.filePath, shape: descriptor.shape)
                let lineageOmission = try await Task.detached(priority: .userInitiated) { () -> String? in
                    let workingMaps = try maps.stored()
                    if let scalarMap {
                        return try BraggVectorEMDWriter.mergeResultMap(
                            scalarMap, vectors: vectors,
                            qWidth: descriptor.qx, qHeight: descriptor.qy,
                            calibration: pixelCalibration, to: url,
                            loadSpecification: specification, replayRecord: recipe, source: sourceStamp,
                            vectorsWithoutRecipe: vectorsWithoutRecipe, workingMaps: workingMaps,
                            cancellation: token, progress: progressUpdate
                        )
                    } else if let rgbaMap {
                        return try BraggVectorEMDWriter.mergeRGBAResultMap(
                            rgbaMap, vectors: vectors,
                            qWidth: descriptor.qx, qHeight: descriptor.qy,
                            calibration: pixelCalibration, to: url,
                            loadSpecification: specification, replayRecord: recipe, source: sourceStamp,
                            vectorsWithoutRecipe: vectorsWithoutRecipe, workingMaps: workingMaps,
                            cancellation: token, progress: progressUpdate
                        )
                    }
                    return nil
                }.value
                self.reportLineageOmission(lineageOmission)
                guard self.isCurrentOperation(token), self.datasetSession.epoch == epoch else { return }
                self.unsavedWork.saved(unsaved)
                self.resultPresentation.savedProductNumber = picture
                self.sessionSidecar.noteWritten()
                self.sessionLoadSpecification = specification   // the file now records this view (review a5)
                let inventoryRefreshError = await self.refreshSessionInventory(from: url) {
                    self.isCurrentOperation(token) && self.datasetSession.epoch == epoch
                }
                guard self.isCurrentOperation(token), self.datasetSession.epoch == epoch else { return }
                // The published target now exists and can back a bookmark.
                self.statusText = inventoryRefreshError.map {
                    "Saved \(metadata.displayName), but Results could not be refreshed: \($0)"
                } ?? "Saved \(metadata.displayName) → \(url.lastPathComponent)"
                self.rememberSidecarGrant(url, for: descriptor, what: metadata.displayName)
            } catch BraggVectorEMDWriter.WriterError.cancelled {
                self.undoLineageProductMark(productMark)
                mapMarks.forEach(self.undoLineageProductMark)
                guard self.isCurrentOperation(token) else {
                    // Same as the calibration save (review 2026-10-02 c4): a superseded save is logged, never silent.
                    self.activityLog.record("Saving \(metadata.displayName) was cancelled before it was written — "
                        + "superseded by another dataset or task; nothing was saved to \(url.lastPathComponent)")
                    return
                }
                self.statusText = "Session file save cancelled"
            } catch {
                self.undoLineageProductMark(productMark)
                mapMarks.forEach(self.undoLineageProductMark)
                guard self.isCurrentOperation(token) else { return }
                self.present(error)
            }
        }
    }

    // MARK: - Save Session Sidecar As… (v2 S4)

    // `SidecarCopyOutcome` and `copySidecarFile` moved to
    // `SessionSidecarLocator` (C7 session 4, budget relocation) — pure
    // Foundation file work with no AppState dependency.

    /// The one sidecar save panel, shared by the first-save path
    /// (`writableSessionSidecarURL`) and Save As — the S1 lesson in panel
    /// form: two hand-built copies of the grant sequence is how one of them
    /// ends up missing a step. Returns the chosen URL with its security scope
    /// started, or nil on cancel (the caller words its own cancel status).
    private func runSidecarSavePanel(title: String, message: String, suggesting suggested: URL) -> URL? {
        let panel = NSSavePanel()
        panel.title = title
        panel.message = message
        panel.directoryURL = suggested.deletingLastPathComponent()
        panel.nameFieldStringValue = SessionSidecarFormat.savePanelSeedName(for: suggested)
        panel.allowedContentTypes = [UTType(filenameExtension: "h5") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        // Never the dataset itself (review 2026-10-02 a1): both callers would write or copy a session over it.
        if let descriptor, let line = SessionSidecarLocator.sidecarDestinationRefusal(url, sourcePath: descriptor.filePath) {
            present(SimpleError(line))
            return nil
        }
        _ = url.startAccessingSecurityScopedResource()
        return url
    }

    /// The way in for a sidecar this Mac was never granted (owner's drive, 2026-09-30: on a freshly migrated Mac
    /// every session beside every dataset read "could not be read", errno 1, and the only remedy was the save
    /// panel above — choose the same file, confirm "Replace", then reopen by hand). An OPEN panel at the sidecar,
    /// then the grant is remembered and the dataset reopens so the session restores at once. The sandbox fact it
    /// answers is in `SessionSidecarLocator`'s header; a related-item declaration was tried first and refused
    /// (the sidecar's own extension is the dataset's `.h5`, so the sandbox never sees it as a related type).
    func allowAccessToSessionSidecar() {
        guard let descriptor else { present(SimpleError("No dataset is open.")); return }
        let expected = sessionSidecar.location(for: descriptor)
        let panel = NSOpenPanel()
        panel.title = "Allow Access to the Session File"
        panel.message = "Choose \(expected.lastPathComponent) so \(AppName.display) may read the session saved beside this dataset."
        panel.prompt = "Allow Access"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        // The file, not its folder: the panel opens in the file's folder and can select the file (#592).
        panel.directoryURL = expected
        panel.allowedContentTypes = [UTType(filenameExtension: "h5") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else {
            statusText = "Session file not read — no file chosen"
            return
        }
        _ = url.startAccessingSecurityScopedResource()
        // The grant is for THIS dataset's sidecar, by file identity, not by name: a sidecar of another cube
        // would be read as this one's session.
        guard SessionSidecarLocator.isSameFile(url, expected) else {
            present(SimpleError("\(url.lastPathComponent) is not this dataset's session file (\(expected.lastPathComponent)); nothing was read."))
            return
        }
        sessionSidecar.adopt(url, for: descriptor)
        rememberSidecarGrant(url, for: descriptor, what: "Session file access")
        // Reopen through the recorded path so the session restores exactly as it would have on open.
        if let recoveryRecord, let recent = recents.entry(withID: recoveryRecord.datasetID) {
            statusText = "Access granted — reopening \(descriptor.fileName) with its session"
            openRecent(recent)
            if pendingRunInterruption == nil { return }   // reopening, unless the question about unsaved results stands (#583)
        }
        statusText = "Access to \(url.lastPathComponent) granted; reopen the dataset to restore its session"
    }

    /// Re-offer the save panel that `writableSessionSidecarURL` only shows
    /// while no grant exists. Before S1 no bookmark ever resolved, so that
    /// panel appeared on every save; S1 made grants resolve, which armed the
    /// early return and made a misplaced sidecar PERMANENTLY misplaced —
    /// observed 2026-08-19 (three saves, no panel), and it withdrew Track B
    /// row F1.3i by construction. This is the way home.
    func saveSessionSidecarAs() {
        guard let descriptor else {
            present(SimpleError("No dataset is open."))
            return
        }
        let current = sessionSidecar.location(for: descriptor)
        let aside = sessionSidecar.isSetAside(current)
        guard let url = runSidecarSavePanel(
            title: "Change Session File",
            message: aside ? SessionSavePanelWording.message(aside: current.lastPathComponent)
                : "Choose the companion file \(AppName.display) keeps this dataset's session in. Existing saved results are copied across.",
            suggesting: aside ? sessionSidecar.freeLocation(forSourcePath: descriptor.filePath) : current
        ) else {
            statusText = "Session file unchanged"
            return
        }
        adoptSessionSidecar(at: url, movingFrom: current, for: descriptor)
    }

    /// The panel-free half: copy what exists, retarget the seam, persist the
    /// grant when there is a file to bookmark, and re-read the inventory from
    /// the file the inspector will now be describing. Internal so the wiring
    /// is testable — the S1 lesson about tests that cannot reach the call site.
    func adoptSessionSidecar(at url: URL, movingFrom current: URL, for descriptor: DatasetDescriptor) {
        // A session that was left aside is not this window's: its results do not come along (#576).
        let outcome = sessionSidecar.isSetAside(current) ? .nothingToCopy : SessionSidecarLocator.copySidecarFile(from: current, to: url)
        // Same-file detection by the SAME identity test `copySidecarFile`
        // uses, not by path string: a symlink or case-differing spelling of
        // one file would otherwise skip the re-grant below while the copy
        // correctly did nothing — the grant then never persists and the
        // remedy silently fails on reopen. One question, one derivation
        // (Gate B, 2026-08-25).
        let sameFile: Bool = {
            if url.standardizedFileURL == current.standardizedFileURL { return true }
            if let chosen = try? url.resourceValues(
                   forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
               let existing = try? current.resourceValues(
                   forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
               chosen.isEqual(existing) { return true }
            return false
        }()
        if case .nothingToCopy = outcome, sameFile {
            // Choosing the SAME existing file is not a no-op: the panel pick
            // is a sandbox grant, and re-granting access to a sidecar the app
            // could not read is the remedy the unreadable-restore refusal
            // names (`SessionGates.sidecarRewriteRefusal`). Discarding it
            // here left that remedy printed but unworkable — the F1.3h shape
            // again, a message naming a path that cannot work. // v2 S7
            if FileManager.default.fileExists(atPath: url.path) {
                sessionSidecar.adopt(url, for: descriptor)
                rememberSidecarGrant(url, for: descriptor, what: "Session file")
                statusText = "Session file unchanged — access to "
                    + "\(url.lastPathComponent) re-granted; reopen the dataset "
                    + "to restore its recorded session"
            } else {
                statusText = "Session file unchanged — the same file was chosen"
            }
            return
        }
        sessionSidecar.adopt(url, for: descriptor)
        switch outcome {
        case .copied:
            // Foundation can only bookmark a URL that exists — which it now
            // does. The `nothingToCopy` branch leaves persistence to the next
            // real save, exactly as a first-ever save does.
            rememberSidecarGrant(url, for: descriptor, what: "Session file")
            statusText = "Session file is now \(url.lastPathComponent) — copied from "
                + "\(current.lastPathComponent); the previous file was not deleted"
        case .nothingToCopy:
            // Known limit, stated in the message: with no file to bookmark,
            // the retarget lives in memory and survives only until the next
            // dataset change — the first real save persists it.
            statusText = "Session file will be \(url.lastPathComponent) from the next save in this session"
        case .failed(let reason):
            // Honest split outcome: the retarget stands (that is the user's
            // stated intent), the copy did not happen, and the message says
            // which half is which rather than pretending either way.
            statusText = "Session file is now \(url.lastPathComponent), but the existing file could not be copied"
            errorMessage = "New session saves go to \(url.lastPathComponent), but the existing "
                + "session file \(current.lastPathComponent) could not be copied across: \(reason)"
        }
        // The inspector's tree is drawn from `sessionInventory` under the name
        // from the seam — re-read it from the NEW location so a failed copy
        // shows an empty section rather than the old file's results under the
        // new file's name (a tree describing a file that does not exist).
        let epoch = datasetSession.epoch
        Task { @MainActor [weak self] in
            guard let self else { return }
            let isCurrent = { self.datasetSession.epoch == epoch && self.sessionSidecar.location(for: descriptor) == url }
            let inventoryRefreshError = await self.refreshSessionInventory(from: url, isCurrent: isCurrent)
            guard isCurrent() else { return }
            self.sessionSidecar.noteWritten()
            if let inventoryRefreshError {
                self.sessionInventory = .empty
                self.statusText = "Session file location changed, but Results could not be read: \(inventoryRefreshError)"
            }
        }
    }

    /// Publish calibration independently of the currently displayed result.
    /// Existing maps and BraggVectors are copied into the replacement file.
    func saveCalibrationToSessionSidecar() {
        guard let descriptor else {
            present(SimpleError("No dataset is open."))
            return
        }
        // Every sidecar rewrite restates the current view, so a rewrite after
        // a failed crop restore would erase the recorded crop and mislabel
        // the preserved results (S5 finding F9). One gate, asked at every
        // rewrite entry point. // v2 S7
        if let refusal = gates.sidecarRewriteRefusal() {
            present(SimpleError(refusal))
            return
        }
        guard let url = writableSessionSidecarURL(for: descriptor) else { return }
        let snapshot = sessionPixelCalibration(descriptor: descriptor)
        let epoch = datasetSession.epoch
        // The view these values were calibrated in. A calibration measured on a
        // binned cube is in that cube's detector pixels, so saving it without
        // saying which view it came from would make it unreadable later — the
        // labelling half of invariant I3.
        let specification = loadedView.specification
        // The recipe travels with every publish, captured on the MainActor
        // before the detached write. // v2 S5
        let recipe = replay.recordForSaving
        let sourceStamp = SessionSourceStamp(sourcePath: descriptor.filePath, shape: descriptor.shape)
        // Labels ride along the same way (C7 session 4); nil (an empty
        // store) tells `mergeCalibration` to preserve what the sidecar has.
        // Review 2026-10-02 a3: labels this view refused to restore are still in the sidecar, and a non-nil value
        // would replace them. They are kept (nil preserves), the calibration still saves, and the line says so.
        let labelsWithheld = !diskCentreLabels.isEmpty && diskCentreLabels.sidecarHoldsUnrestoredLabels
        let labelsJSON: String?
        do {
            labelsJSON = diskCentreLabels.isEmpty || labelsWithheld
                ? nil : String(decoding: try diskCentreLabels.encodedJSON(frame: DiskCentreLabelStore.frameTag(specification)), as: UTF8.self)
        } catch {
            present(error)
            return
        }
        let token = beginCancellableOperation(
            "Session calibration", status: "Saving calibration…"
        )
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.finishCancellableOperation(token) }
            do {
                let lineageOmission = try await Task.detached(priority: .userInitiated) {
                    try BraggVectorEMDWriter.mergeCalibration(
                        snapshot, qWidth: descriptor.qx, qHeight: descriptor.qy,
                        to: url, loadSpecification: specification,
                        replayRecord: recipe, source: sourceStamp, diskCentreLabelsJSON: labelsJSON,
                        cancellation: token
                    )
                }.value
                self.reportLineageOmission(lineageOmission)
                guard self.isCurrentOperation(token), self.datasetSession.epoch == epoch else { return }
                self.sessionSidecar.noteWritten()
                self.sessionLoadSpecification = specification   // the file now records this view (review a5)
                let inventoryRefreshError = await self.refreshSessionInventory(from: url) {
                    self.isCurrentOperation(token) && self.datasetSession.epoch == epoch
                }
                guard self.isCurrentOperation(token), self.datasetSession.epoch == epoch else { return }
                let saved = inventoryRefreshError.map {
                    "Saved calibration, but Results could not be refreshed: \($0)"
                } ?? "Saved calibration → \(url.lastPathComponent)"
                self.statusText = labelsWithheld ? saved + " · " + DiskCentreLabelStore.withheldLabelsLine : saved
                self.rememberSidecarGrant(url, for: descriptor, what: "Calibration")
            } catch BraggVectorEMDWriter.WriterError.cancelled {
                guard self.isCurrentOperation(token) else {
                    // Superseded — another dataset was opened (`activate` resets the operation centre). The user
                    // asked for this save: the durable log says it did not happen (review 2026-10-02 c4).
                    self.activityLog.record("Session calibration save cancelled before it was written — "
                        + "superseded by another dataset or task; nothing was saved to \(url.lastPathComponent)")
                    return
                }
                self.statusText = "Session calibration save cancelled"
            } catch {
                guard self.isCurrentOperation(token) else { return }
                self.present(error)
            }
        }
    }
}
