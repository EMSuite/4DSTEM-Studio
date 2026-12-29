//
//  AppState+Open.swift
//  Opening a dataset: the file, the demo, the configured open and `activate`, the one path that puts a dataset in the window.
//

import Foundation
import ShellLayout
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    /// Open far enough to look at, then **stop and ask**.
    /// Reached only from "Open with options…" — `openFile` still loads the whole
    /// file with no interruption, which is the entry point almost every open
    /// uses. Everything done here is cheap: open the reader, discover the
    /// descriptor, sample a strided preview. The expensive pass waits for
    /// `commitPendingLoad`.
    ///
    /// `preprocess` makes the same pending open the "Preprocess Raw Data…"
    /// sheet's (X3): the previews and crop are the configurator's, the file
    /// written is a reduced copy instead of a load.
    func openFileForConfiguration(url: URL, preprocess: Bool = false) {
        // A Preprocess source is only read into a sheet, never opened as this window's document.
        if !preprocess, routesOpenToNewWindow(url, configure: true) { return }
        // As `openFile`: the load's own busy state would hide a save in flight, and Load would cancel it unwritten.
        if !preprocess, sessionSaveIsInFlight {
            statusText = Self.openWaitsForSave(url); return
        }
        if !preprocess, askBeforeOpening(url, configure: true) { return }   // a run or its results would go (#313, #583)
        // Review a6 / owner card D2 (a): a dataset another window holds is refused before this window changes, and
        // the open claims its file while in flight. A Preprocess source is only read — never a session, never its
        // sidecar — so it is neither refused nor claimed.
        if !preprocess, let refusal = OpenDatasetRegistry.refusal(opening: url, by: self) {
            presentOpenFailure(SimpleError(refusal))
            return
        }
        if !preprocess { guard claimOpen() else { return } }   // the one-load guard (mac4DSTEM#303)
        if !preprocess { OpenDatasetRegistry.beginOpening(url, by: self) }
        let answered = unsavedWork.waived
        Task {
            defer { if !preprocess { OpenDatasetRegistry.endOpening(url, by: self); releaseOpenClaim() } }
            if !preprocess, await openAsSpectrumImageIfApplicable(url) { return }   // v5.0 WP2: there are no load options for a spectrum image
            let load = beginDatasetLoading("Opening \(url.lastPathComponent)…")
            defer { finishDatasetLoading(owner: load) }
            let accessed = url.startAccessingSecurityScopedResource()
            do {
                try await CompanionFolderAccess.grantFolderIfNeeded(for: url)   // companions of other names need the folder (#120)
                let reader = try await Self.makeReader(for: url)
                beginDatasetLoadingStage("Reading file structure of \(url.lastPathComponent)…")
                let source = try await reader.discoverPrimaryDataset()
                guard source.is4D else {
                    if accessed { url.stopAccessingSecurityScopedResource() }
                    presentOpenFailure(H5Error.unsupportedRank(source.shape.count))
                    return
                }
                // Asked again by the dataset's own file: a reader can resolve another one (an EMPAD .xml names its .raw).
                if !preprocess, let refusal = OpenDatasetRegistry.refusal(
                    opening: URL(fileURLWithPath: source.filePath), by: self
                ) {
                    if accessed { url.stopAccessingSecurityScopedResource() }
                    presentOpenFailure(SimpleError(refusal))
                    return
                }
                if datasetSession.loadWasCancelled {
                    if accessed { url.stopAccessingSecurityScopedResource() }
                    return
                }
                // The file with the data (an EMPAD .xml names its .raw), and every file of a scan that has several.
                let size = (try? FileManager.default
                    .attributesOfItem(atPath: source.filePath)[.size]) as? NSNumber
                let scan = reader as? DetectorScanReader
                let pending = PendingLoad(
                    source: source, reader: reader, url: url,
                    accessedSecurityScope: accessed,
                    fileByteCount: scan == nil ? size?.intValue : scan?.fileByteCount
                )
                pending.heldElsewhere = residency.bytesHeldElsewhere()
                pending.answered = answered
                let pendingEpoch = datasetSession.epoch
                // Sample the full source through the pending array's shared cache.
                // Both open paths report determinate progress for the same epoch.
                beginDatasetLoadingStage("Sampling a preview…")
                let previewResult = await PendingLoad.makePreview(
                    data: pending.data, descriptor: source,
                    cancellation: datasetSession.loadCancellation,
                    progress: previewProgressHandler(
                        rows: DatasetPreviewBuilder.sampledRowCount(
                            for: source, readBytesPerPattern: pending.data.view.readBytesPerPattern
                        ), epoch: pendingEpoch
                    )
                )
                guard datasetSession.epoch == pendingEpoch, !datasetSession.loadWasCancelled else {
                    if accessed { url.stopAccessingSecurityScopedResource() }
                    return
                }
                switch previewResult {
                case .success(let preview):
                    pending.preview = preview
                    // The last progress tick ("Sampling a preview · row 24 of 25") would
                    // otherwise stay in the footer under the drawn previews (drive 3).
                    statusText = preprocess
                        ? "Preview ready — choose what to write"
                        : "Preview ready — choose what to load"
                case .failure(let error):
                    if error is CancellationError {
                        if accessed { url.stopAccessingSecurityScopedResource() }
                        return
                    }
                    pending.previewFailure = Self.errorDetail(error)
                    statusText = "Preview unavailable: \(Self.errorDetail(error))"
                }
                if preprocess { pending.preprocess = PreprocessDraft(origin: .rawFile) }
                pending.fetchDefaultSingleDP()
                if let displaced = promotionRun.replace(with: pending) {
                    displaced.cancelSingleDPFetch()
                    if displaced.accessedSecurityScope {
                        displaced.url.stopAccessingSecurityScopedResource()
                    }
                }
                finishDatasetLoading(owner: load)
            } catch {
                if accessed { url.stopAccessingSecurityScopedResource() }
                presentOpenFailure(error)
            }
        }
    }

    /// Shared progress for both open paths. Weak capture avoids retaining the
    /// window; epoch AND loading state reject late ticks from a previous open.
    func previewProgressHandler(rows: Int, epoch: Int) -> @Sendable (Double) -> Void {
        { [weak self] fraction in
            Task { @MainActor [weak self] in
                guard let self, self.datasetSession.epoch == epoch,
                      self.datasetSession.isLoading else { return }
                let done = min(rows, max(0, Int((fraction * Double(rows)).rounded())))
                self.reportDatasetLoadingProgress(
                    fraction, "Sampling a preview · row \(done) of \(rows)"
                )
            }
        }
    }
    /// Deterministic in-memory dataset shared by UI automation, repeatable
    /// design walkthroughs, and the welcome screen's Try Demo Data path —
    /// every workspace works without a file and nothing on disk is touched.
    /// `specification` exists for tests that need a *reduced* view without a
    /// file on disk (the promote wiring, v2 S3). The app's own callers pass
    /// nothing and open the demo whole.
    func openDemoFixture(
        calibrated: Bool = true,
        specification: LoadSpecification = .fullExtent
    ) async {
        let signpost = Signposts.begin("open.demo"); defer { Signposts.end(signpost) }
        let source = DemoFourDDataSource(includesCalibration: calibrated)
        // Same rule as `commitPendingLoad`: a dataset change outside
        // `openFileAsync` drops the previous dataset's restore-failure
        // flag (v2 S7).
        gates.clearSidecarRestoreFailure()
        sessionSidecar.endLeavingAside()
        let load = beginDatasetLoading("Opening demo dataset…")
        defer { finishDatasetLoading(owner: load) }
        do {
            beginDatasetLoadingStage("Reading file structure of the demo dataset…")
            let descriptor = try await source.discoverPrimaryDataset()
            datasetSession.prepare(reader: source, datasets: [descriptor])
            openURL = nil
            await activate(descriptor: descriptor, reader: source,
                           specification: specification)
            // Cancelled during the opening pass (inside `activate` here): back to the welcome screen, as every other open.
            if await unwindLoadIfNeeded(owner: load) { return }
            // `activate` fails by presenting and returning, not by throwing —
            // without this guard a specification that does not fit the demo
            // cube still printed "Demo ready…" over the error status, with
            // reader/datasets already swapped and nothing loaded. Both checks
            // are needed: the specification comparison catches a failed
            // re-open OVER a previous demo (a spec that fits the demo does
            // not fail, so a stale spec cannot equal the failing one), and
            // the file-path comparison catches a previous real dataset that
            // happened to share the requested spec (Gate A review).
            guard datasetSession.loadView?.specification == specification,
                  self.descriptor?.filePath == datasetSession.datasets.first?.filePath else { return }
            finishDatasetLoading(owner: load)
            acomSession.display = .ipfZ
            // Keep this string's step names in sync with the current
            // workspace titles — it is data, not a UI label, so a rename
            // elsewhere will not catch a stale name here.
            statusText = "Demo ready — start in Prepare"
        } catch {
            present(error)
        }
    }

    /// The reader for a URL, by extension. Extracted so the configured open and
    /// the direct open cannot drift apart on which formats they accept.
    /// Widened from `private` (seam 3, the archived notes):
    /// `App/AppState+DiskDetection.swift`'s `generateVacuumProbeKernel` calls
    /// it from outside this file.
    /// `@concurrent`: construction is file I/O (HDF5's `dlopen`, `HDF5Serial.acquire` — which waits behind another
    /// window's multi-second Velox read — and `H5Fopen`), so it always runs off the main actor; as a default
    /// main-actor function it blocked the UI thread behind that lock. The readers are actors, so the value
    /// that comes back crosses the hop safely.
    @concurrent
    static func makeReader(for url: URL) async throws -> any FourDDataSource {
        // A .mib's .hdr and an EMPAD .xml/.raw pair: the sandbox grants the picked file only (#120).
        RelatedFileAccess.grant(for: url)
        // By content (FormatoKit's sniff): the extension picks the candidates, the first bytes confirm them.
        // The sniff opens an HDF5 file under the HDF5 lock: off the main actor, like the readers.
        // A Merlin header (mac4DSTEM#262): the set opens from its .mib files, so the header is answered with them.
        if url.pathExtension.lowercased() == "hdr" {
            let folder = url.deletingLastPathComponent()
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            guard let mib = MerlinHeaderCompanion.mib(forHeader: url.lastPathComponent, among: names) else {
                throw SimpleError(MerlinHeaderCompanion.refusal(header: url.lastPathComponent, folderWasReadable: !names.isEmpty))
            }
            return try await makeReader(for: folder.appendingPathComponent(mib))
        }
        let path = url.path
        // With `HDF5ReadsInHelper` on, the helper process opens an HDF5 file before any libhdf5 call here does, the
        // sniff below included: a file that crashes or hangs libhdf5 on open is refused with a sentence.
        if HDF5HelperClient.isEnabled, HDF5HelperClient.hasHDF5Signature(path: path) {
            try await HDF5HelperClient.shared.preflight(url)
        }
        let route = await Task.detached(priority: .userInitiated) { FileRouting.route(path: path) }.value
        switch route {
        case .digitalMicrograph: return try await DM4Reader(path: url.path)
        case .merlinMIB: return try MIBReader(path: url.path)
        case .empad: return try EMPADReader(path: url.path)
        case .arina: return try DetectorScanReader(arinaMaster: url.path)
        case .blockfile: return try DetectorScanReader(blockfile: url.path)
        case .numpy: return try DetectorScanReader(numpy: url.path)
        case .hyperSpyStore: return try DetectorScanReader(hyperSpyStore: url.path)
        case .directElectron: return try DetectorScanReader(directElectron: url.path)
        case .hdf5: return try H5Reader(path: url.path)
        case .singleSpectrum:
            throw SimpleError("\(url.lastPathComponent) is a single spectrum: it opens in the Spectroscopy room, not as a 4D dataset.")
        case .refused(let why): throw SimpleError(why)
        }
    }

    /// "Ignore Session Sidecar…" (Dataset menu) and the inspector's "Reopen Without This Session": ASKS, never
    /// acts (owner card Q2 a, 2026-10-04). The reopen replaces the dataset, so every product computed in this
    /// window and not saved to the session goes with it. `UnsavedWork` knows only the results of the long runs, and a wrong
    /// "nothing to lose" would lose data silently, so the answer is always asked for. Raises the window's flag;
    /// `ReopenWithoutSessionDialog` shows the question and `confirmReopenIgnoringSessionSidecar()` is the Reopen.
    /// A dataset with no recorded reopen path is told so here, not after the question.
    func reopenIgnoringSessionSidecar() {
        guard reopenableRecent() != nil else { return }
        sessionSidecar.confirmsIgnore = true
    }

    /// The confirmed reopen: the dataset opens again with the saved session left aside for this one open
    /// (`ignoreSessionForDatasetID`, consumed by `loadSessionSnapshot`). The sidecar file is untouched.
    func confirmReopenIgnoringSessionSidecar() {
        sessionSidecar.confirmsIgnore = false
        guard let recent = reopenableRecent() else { return }
        // The commands wait for a run and for a save; an agent can have begun either while the question stood.
        guard !analysisIsRunning, !sessionSaveIsInFlight else {
            statusText = "Not reopened: \(activeOperation ?? "an analysis") has begun. Stop it or wait until it has finished."
            return
        }
        ignoreSessionForDatasetID = recent.id
        unsavedWork.withoutAsking { openRecent(recent) }   // just answered
    }

    /// The Recents entry this window's dataset reopens from, or an alert naming that there is none.
    private func reopenableRecent() -> RecentDataset? {
        guard let recoveryRecord,
              let recent = recents.entry(withID: recoveryRecord.datasetID) else {
            present(SimpleError("The current dataset has no recorded reopen path."))
            return nil
        }
        return recent
    }

    /// The session file beside the open dataset, by name, when one is there — what the reopen question tells
    /// the user stays on disk. Through the sidecar seam (a granted, renamed sidecar is the one in use).
    var existingSessionSidecarName: String? {
        guard let descriptor else { return nil }
        let url = sessionSidecar.location(for: descriptor)
        return FileManager.default.fileExists(atPath: url.path) ? url.lastPathComponent : nil
    }

    /// The dataset files this window holds, for `OpenDatasetRegistry` (review a6, owner card D2 a): the loaded dataset,
    /// and an Open with Options… waiting in the configurator (the file picked and the file its reader resolved). A
    /// Preprocess source is only read, never a session, so it holds nothing.
    var heldDatasetFilePaths: [String] {
        var paths = descriptor.map { [$0.filePath] } ?? []
        if let pending = promotionRun.pendingLoad, pending.preprocess == nil {
            paths += [pending.url.path, pending.source.filePath]
        }
        return paths
    }

    /// Enrols this window's state graph, weakly, with the process's open-dataset registry — from `init`, and again
    /// when its window reappears (the window withdraws it on close). Nothing is stored on AppState for it.
    func enrollInOpenDatasetRegistry() {
        OpenDatasetRegistry.enroll(self) { [weak self] in self?.heldDatasetFilePaths ?? [] }
    }

    /// `claimed`: the caller already holds the open's claim (`claimOpen`); otherwise it is claimed here, before the first await.
    func openFileAsync(url: URL, claimed: Bool = false) async {
        if !claimed { guard claimOpen() else { return } }
        defer { releaseOpenClaim() }
        // v5.0 WP2: a Velox EMD (or a DM4 with an EDS spectrum image and no cube) opens as a spectrum image, never as a cube.
        if await openAsSpectrumImageIfApplicable(url) { return }
        // Review a6 / owner card D2 (a): one dataset, one window — the two windows' saves would replace each other's
        // session sidecar. Refused before anything of this window changes; this window's own dataset (a reopen,
        // Open with Options…) is never refused. The open claims its file while in flight (`OpenDatasetRegistry`).
        if let refusal = OpenDatasetRegistry.refusal(opening: url, by: self) {
            presentOpenFailure(SimpleError(refusal))
            return
        }
        OpenDatasetRegistry.beginOpening(url, by: self)
        defer { OpenDatasetRegistry.endOpening(url, by: self) }
        let load = beginDatasetLoading("Opening \(url.lastPathComponent)…")
        errorMessage = nil
        defer { finishDatasetLoading(owner: load) }

        let previousOpenURL = openURL
        let accessed = url.startAccessingSecurityScopedResource()

        do {
            try await CompanionFolderAccess.grantFolderIfNeeded(for: url)   // companions of other names need the folder (#120)
            let reader = try await Self.makeReader(for: url)
            beginDatasetLoadingStage("Reading file structure of \(url.lastPathComponent)…")
            let descriptor = try await reader.discoverPrimaryDataset()
            if await unwindLoadIfNeeded(owner: load) {
                // The scope is this call's own, released whoever owns the reset.
                if accessed { url.stopAccessingSecurityScopedResource() }
                finishDatasetLoading(owner: load)
                return
            }
            // Asked again by the dataset's own file, before the current dataset is released: a reader can resolve
            // another one (an EMPAD .xml names its .raw).
            if let refusal = OpenDatasetRegistry.refusal(opening: URL(fileURLWithPath: descriptor.filePath), by: self) {
                if accessed { url.stopAccessingSecurityScopedResource() }
                finishDatasetLoading(owner: load)
                presentOpenFailure(SimpleError(refusal))
                return
            }
            if let previousOpenURL {
                previousOpenURL.stopAccessingSecurityScopedResource()
            }
            sessionSidecar.release()
            // Paired with every `release()`: the restore-failure gate must
            // never outlive the dataset it describes. // v2 S7
            gates.clearSidecarRestoreFailure()
            openURL = accessed ? url : nil
            datasetSession.prepare(reader: reader, datasets: [descriptor])
            let recorded = await recordedLoadSpecification(
                forSourcePath: url.path, source: descriptor
            )
            await activate(
                descriptor: descriptor, reader: reader,
                specification: recorded ?? .fullExtent,
                runInitialAnalysis: false
            )
            if await unwindLoadIfNeeded(owner: load, orNoDataset: true) {
                // `activate` unwinds itself on cancellation; this catches the
                // case where it did, and stops the open continuing into an
                // analysis of a dataset that is no longer there.
                finishDatasetLoading(owner: load)
                return
            }
            // The first whole-cube pass IS part of opening, from the user's
            // point of view: the welcome card is still on screen and the
            // workspace has no image yet. Finishing the load before it ran was
            // what left the bar parked at its last stage and then vanishing
            // into a generic operation indicator.
            await runOpeningAnalysis()
            if await unwindLoadIfNeeded(owner: load) {
                finishDatasetLoading(owner: load)
                return
            }
            // REMEMBERED ONLY ONCE THE LOAD HAS ACTUALLY FINISHED. Moved here
            // from before the whole-cube pass so that a cancel at any point
            // leaves Recents untouched — a cancelled file is one you did not
            // want, and putting it at the top of the list is backwards.
            rememberOpenedDataset(url)
            // v5.0 WP2: a GMS file's EDS spectrum image comes with its 4D cube (same run), as the window's second document.
            finishDatasetLoading(owner: load)
            await attachGMSSpectrumImage(of: url, descriptor: descriptor)   // after the cube shows (round 2)
        } catch {
            if accessed { url.stopAccessingSecurityScopedResource() }
            presentOpenFailure(error)
        }
    }

    func activate(
        descriptor sourceDescriptor: DatasetDescriptor,
        reader: any FourDDataSource,
        specification: LoadSpecification = .fullExtent,
        runInitialAnalysis: Bool = true,
        keepInMemory: Bool? = nil,
        initialScan: ScanPos? = nil
    ) async {
        guard sourceDescriptor.is4D else {
            presentOpenFailure(H5Error.unsupportedRank(sourceDescriptor.shape.count))
            return
        }
        // The load this activation belongs to: every caller brackets it with
        // `beginDatasetLoading` first. Its cancelled tails reset the session
        // only while that load is still the current one (S18).
        let loadOwner = datasetSession.loadCancellation

        // Dataset replacement is also a cancellation boundary. The epoch still
        // independently prevents any non-cooperative GPU result from landing.
        operationCenter.reset()
        if !isBusy { progress = nil }
        datasetSession.beginActivation()
        beginDatasetLoadingStage("Reading calibration metadata…")
        // ONE view, built once and shared: the array reads through it, the
        // calibration is re-referenced into it, and `loadedView` records it.
        // The specification is `.fullExtent` on every path except L5's
        // configurator, which only offers specifications it has already
        // validated against the source — a specification that does not fit
        // is a caller error, not a user error, so there is no silent
        // fallback to full extent here.
        let view: LoadView
        do {
            view = try LoadView(source: sourceDescriptor, specification: specification)
        } catch {
            presentOpenFailure(error)
            return
        }
        self.descriptor = view.descriptor
        datasetSession.install(reader: reader, view: view)

        // EVERYTHING BELOW USES THE VIEW, and the parameter is deliberately
        // named `sourceDescriptor` so that reaching for the file's own extent
        // is something you have to type on purpose. The two are identical on
        // every shipped path today — which is exactly the trap: an
        // adversarial review found four detector-frame defaults still
        // derived from the source, and a fifth (`minPeakSpacing`) whose unit
        // test pinned the function by calling `detectorAdapted` with a view
        // descriptor directly rather than pinning the call site. A crop or
        // bin would have made all five wrong at once, and every one
        // plausible-looking.
        let descriptor = view.descriptor
        // A new array is a new (absent) buffer; the old cube dies with the old
        // array. Resetting here keeps the panel from claiming residency that
        // belonged to the previous dataset.
        residency.reset()
        // Every dataset is individual (mac4DSTEM#322, as #294): an EDS spectrum image attached with another file's cube
        // does not stay under this one's name. A reopen of the same file (promote) keeps it; a GMS file attaches its own
        // after the load (`attachGMSSpectrumImage`).
        if hasSpectrumImage, let attached = spectroscopy.attachedCubePath, attached != sourceDescriptor.filePath {
            detachSpectrumImage()
        }
        loadedView.reset()
        sessionLoadSpecification = nil
        datasetSession.publishPreview(nil)
        // The scan position a caller carries across the reopen (promote), only
        // where it is a real position of THIS view; otherwise the origin.
        selectedScan = initialScan.flatMap { start in
            (0..<descriptor.rx).contains(start.x) && (0..<descriptor.ry).contains(start.y) ? start : nil
        } ?? ScanPos(x: 0, y: 0)
        resultPresentation.displayRangeLo = 0
        resultPresentation.displayRangeHi = 1
        resultPresentation.resultGamma = 1
        patternDisplayRangeLo = 0
        patternDisplayRangeHi = 1
        patternGamma = 1
        lastRotationResult = nil
        calibrationSession.lastEllipseFit = nil   // before activate suspends (GB3)
        phaseContrast.parallaxPreprocess = nil
        phaseContrast.parallaxAlignment = nil
        phaseContrast.singleslicePtychography = nil
        phaseContrast.parallaxResultProduct = .preprocess
        // THE VIEW'S detector, not the source's. These four are lengths and a
        // position in DETECTOR PIXELS, and a binned or cropped view has
        // fewer of them: on a 256 px detector binned by 4, a "quarter of the
        // detector" aperture read against the source would come out at 64 px
        // on a 64 px detector, with `ellipseFitOuterRadius` at 115 px
        // entirely off it — both plausible-looking numbers, which is what
        // makes this class of bug dangerous (adversarial review finding;
        // trap for L5).
        // `CalibrationReReference` takes the aperture CENTRE as a parameter
        // on the principle that every detector-frame rule belongs in one
        // file. These are defaults rather than re-referenced values — there
        // is no prior value to move — so they belong here, but must be
        // derived from the same frame.
        let detectorHalfSize = Double(min(descriptor.qx, descriptor.qy)) / 2
        calibrationSession.ellipseFitInnerRadius = max(1, detectorHalfSize * 0.35)
        calibrationSession.ellipseFitOuterRadius = max(calibrationSession.ellipseFitInnerRadius + 2, detectorHalfSize * 0.9)
        aperture = Aperture(
            centerX: Float(descriptor.qx) / 2,
            centerY: Float(descriptor.qy) / 2,
            inner: 0,
            outer: Float(defaultBrightFieldRadius(qx: descriptor.qx, qy: descriptor.qy))  // one source with the preview's bright-field disk
        )
        // One app convention, kV — the rule (the stated unit, else eV above 1000) is Core's, shared with the preprocessing export.
        calibrationSession.acceleratingVoltage = await AcceleratingVoltage.kilovolts(from: reader)
        calibrationSession.convergenceSemiAngleMrad = nil   // typed per dataset (#511)
        // Strain dies BEFORE the calibration reset: `activate` suspends on reader
        // awaits in between, the export menu is reachable during a suspension, and
        // the strain frame keys come from the LIVE calibration — an uncleared map
        // would export the previous dataset's scan-frame pixels under this reset's
        // "rotation not calibrated" claim (Gate B finding 3). The group
        // and phase maps are scan-indexed for the same reason.
        strain.clear()
        diffractionGroups.clear()
        phaseMapping.clear()
        unsavedWork.clear()
        // Every dataset is individual (mac4DSTEM#294): a new dataset starts with an empty phase list, so a list tuned for
        // the last file (its phases, their excitation slabs) never runs on this one unasked. A session file of this
        // dataset brings its own list back (`restorePhaseSetupFromLineage`, below).
        phaseMapping.phases = []
        // The analysis settings go the same way (#538), but only when the dataset is another one: a promote or a reopen of
        // the same file keeps them. Before the session restore below, whose own settings win.
        resetAnalysisSettingsIfNewDataset(sourceDescriptor)
        // Built from the phase map's OWN scan positions and this session's
        // calibration; neither survives a dataset change, so this dies with
        // the map that produced it, not on its own later trigger.
        precipitateClassification.clear()
        clearCalibration()
        // How the file was read (a DM4 opened WITHOUT its pixel sizes because its axis units cannot be trusted, a scan taken
        // as a square, a file cut short) goes to the log, and the status line is what the log records. The load's own stage
        // lines replace it at once: `runOpeningAnalysis` puts it back, and the Dataset section keeps it.
        if let note = sourceDescriptor.openingNote { statusText = note }
        // The aperture centre the FILE recorded, in SOURCE detector pixels — the only
        // aperture position `CalibrationReReference` may move. The default above is a
        // VIEW-frame value (already binned / cropped); re-referencing it a second time
        // put the ring at 7.75 on a 32 px view after bin 2 (drive 3, shot 52).
        var fileApertureCenter: CalibrationReReference.DetectorPoint?
        // Pixel sizes from file metadata (DM4 tags or py4DSTEM EMD bundle).
        if let pc = await reader.pixelCalibration() {
            var rSize = pc.rSize
            var rUnits = pc.rUnits
            // Normalize µm → nm (STEM-scale bars read better in nm).
            if let r = rSize, ["µm", "um", "micron"].contains(rUnits?.lowercased() ?? "") {
                rSize = r * 1000
                rUnits = "nm"
            }
            calibrationSession.calibration.rPixelSize = rSize
            calibrationSession.calibration.rPixelUnits = rUnits
            calibrationSession.calibration.qPixelSize = pc.qSize
            calibrationSession.calibration.qPixelUnits = pc.qUnits
            if rSize.map({ $0.isFinite && $0 > 0 }) == true {
                calibrationSession.provenance.rScale = .importedFile
            }
            if pc.qSize.map({ $0.isFinite && $0 > 0 }) == true {
                calibrationSession.provenance.qScale = .importedFile
            }
            if let flip = pc.qrFlip { calibrationSession.calibration.transposeQR = flip }
            // ADR 040: a file's QR_rotation is py4DSTEM's sign; the app's is its negative.
            calibrationSession.calibration.rotationRad = pc.qrRotationRad
                .map { Float(RQRotationConvention.app(fromPy4DSTEM: $0)) }
            calibrationSession.calibration.probeRadius = pc.probeSemiangle.map(Float.init)
            calibrationSession.calibration.ellipseA = pc.ellipseA
            calibrationSession.calibration.ellipseB = pc.ellipseB
            calibrationSession.calibration.ellipseTheta = pc.ellipseTheta
            if calibrationSession.calibration.hasRotation { calibrationSession.provenance.rotation = .importedFile }
            // S15: an R–Q rotation this app exported before 2026-09-28 carries no sign
            // marker; the value is read as today and the doubt is shown, never resolved.
            if calibrationSession.calibration.hasRotation, let note = pc.qrRotationNote {
                calibrationSession.provenance.rotationImportNote = note
                statusText = note
            }
            if calibrationSession.calibration.probeRadius.map({ $0.isFinite && $0 > 0 }) == true {
                calibrationSession.provenance.probe = .importedFile
            }
            if calibrationSession.calibration.hasEllipse { calibrationSession.provenance.ellipse = .importedFile }
            // Row 29: a file ellipse the reader refused is said by name, not left as an empty Ellipse row.
            if let note = pc.ellipseRefusalNote {
                activityLog.record(note)
                statusText = note
            }
            // AXIS SWAP (single documented conversion point — see
            // PixelCalibration.qx0Mean/qy0Mean doc comment): py4DSTEM indexes
            // patterns (qx, qy) with qx as the first/row axis, which is this
            // app's detector y; qy is the second/column axis, this app's x.
            // So app aperture x = qy0Mean, app aperture y = qx0Mean.
            if let qx0 = pc.qx0Mean, let qy0 = pc.qy0Mean {
                aperture.centerX = Float(qy0)
                aperture.centerY = Float(qx0)
                fileApertureCenter = .init(x: Float(qy0), y: Float(qx0))
                // The value gets a HOME, not just a provenance label (v2
                // S13) — stored only in the aperture it would be lost the
                // moment the user moved the detector, leaving every analysis
                // fall through to the detector's geometric middle while the
                // inspector still displayed the file's origin (S11).
                calibrationSession.calibration.recordedOriginX = Float(qy0)
                calibrationSession.calibration.recordedOriginY = Float(qx0)
                calibrationSession.calibration.originProvenance = .fileMean
            }
            // Full py4DSTEM origin maps use real-space order [R_Nx, R_Ny],
            // matching app [Ry, Rx]. Detector coordinates still need the one
            // documented swap: py4DSTEM qx -> app y, qy -> app x.
            // Read at the SOURCE extent — a file's origin map describes the
            // whole scan, not the loaded crop — and moved into the view's frame
            // by `CalibrationReReference` below. Sizing this against the *view*
            // instead would fail the shape check and drop the origin silently,
            // which is the quiet-failure shape this stage exists to remove.
            if let maps = pc.originMaps,
               let appMaps = maps.appOriginMaps(width: sourceDescriptor.rx,
                                                height: sourceDescriptor.ry) {
                calibrationSession.calibration.origin = appMaps
                if let origin = calibrationSession.calibration.meanOrigin {
                    aperture.centerX = origin.x
                    aperture.centerY = origin.y
                    fileApertureCenter = .init(x: origin.x, y: origin.y)
                }
                calibrationSession.calibration.originProvenance = .fileMaps
            }
        }

        // MOVE THE CALIBRATION INTO THE LOADED FRAME, or lose the values that
        // cannot make the trip — with a named reason for each.
        // Everything above read the file at its SOURCE extent, because that is
        // what the file describes. This is the single point where those values
        // become values *about the view*. At full extent it is the identity, so
        // the shipped path is unchanged; it stops being the identity the moment
        // L5's configurator hands `activate` a real specification.
        // The rules are in `CalibrationReReference`, deliberately not here: they
        // are pure geometry and they are testable without an AppState.
        let reReferenced = CalibrationReReference.apply(
            view, to: calibrationSession.calibration, provenance: calibrationSession.provenance,
            apertureCenter: fileApertureCenter
        )
        calibrationSession.calibration = reReferenced.calibration
        calibrationSession.provenance = reReferenced.provenance
        if let center = reReferenced.apertureCenter {
            aperture.centerX = center.x
            aperture.centerY = center.y
        } else if fileApertureCenter != nil {
            // The beam is not inside the diffraction crop. Fall back to the
            // geometric default rather than leaving the aperture pointed at a
            // detector pixel that is no longer loaded.
            aperture.centerX = Float(view.descriptor.qx) / 2
            aperture.centerY = Float(view.descriptor.qy) / 2
            calibrationSession.calibration.originProvenance = .geometricDefault
        }
        loadedView.publish(
            view: view,
            pushdown: reader.loadPushdown(for: view),
            outcome: reReferenced
        )

        patternDisplayMode = .current
        meanPattern = nil
        maxPattern = nil
        resultPresentation.replaceProduct(nil)
        scanNavigationImage = nil
        scanNavigationVersion = 0
        sessionInventory = .empty
        sessionLoadSpecification = nil
        // The recipe belongs to the session it was built in. A restore of the
        // NEW dataset's sidecar re-adopts its own record two stages later —
        // this only guarantees the previous dataset's recipe cannot leak
        // into it. // v2 S5
        replay.reset()
        // The previous dataset's promote-run summary would be misread under a
        // new dataset. No-op while a run executes — the executor sees the
        // epoch change and halts through `finish`, keeping the keep-awake
        // release on its one path. // v2 S6
        replayRun.clearUnlessRunning()
        // Viewer-level inspection state belongs to the product being inspected,
        // not to the app. Left set, it carried a previous dataset's "show me the
        // fit residual instead" into a fresh file.
        resultPresentation.inspectQualityField = false
        comField = nil
        probeKernel = nil
        learnedDetection.clear()
        // Labels are dataset-scoped (C7 session 4): drop the old, bind to the
        // new, restore from the sidecar if there is one. A restore failure is
        // status-line only, the same non-blocking treatment every other
        // restore below gets — never a modal, never a refusal.
        diskCentreLabels.reset(filePath: descriptor.filePath, datasetPath: descriptor.datasetPath)
        let labelsURL = sessionSidecar.location(for: descriptor)
        let labelsEpoch = datasetSession.epoch
        do {
            if let json = try await Task.detached(priority: .utility, operation: {
                try BraggVectorEMDWriter.loadDiskCentreLabelsJSON(from: labelsURL)
            }).value, labelsEpoch == datasetSession.epoch {
                if try !diskCentreLabels.restore(
                    from: Data(json.utf8), expecting: descriptor.filePath,
                    frame: DiskCentreLabelStore.frameTag(loadedView.specification),
                    scanY: descriptor.ry, scanX: descriptor.rx, detectorY: descriptor.qy, detectorX: descriptor.qx) {
                    // Not applied: the sidecar keeps them — `restore` flagged the store, so a later save keeps them
                    // too instead of replacing them (review 2026-10-02 a3) — and the line says why (never silent).
                    statusText = diskCentreLabels.importRefusal ?? ""
                }
            }
        } catch {
            if labelsEpoch == datasetSession.epoch {
                diskCentreLabels.noteSidecarLabelsNotRestored()
                statusText = "Could not restore disk-centre labels: \(Self.errorDetail(error))"
            }
        }
        resultPresentation.setBraggVectors(nil)
        completedDiskSummary = nil
        restoredDiskSummary = nil
        resultPresentation.setBraggPeakCount(nil)
        currentPeaks = []
        currentDiskDiagnostics = nil
        currentPatternScan = nil
        detectedPatternScan = nil
        // L3 step 3 — "a real-space crop makes existing scan-indexed results
        // AMBIGUOUS, not stale" — is satisfied here rather than by a second
        // mechanism, and deliberately so. Changing the load specification is a
        // *reopen* (docs/v2-scope.md §6.1), a reopen runs `activate`, and
        // `activate` already clears every scan-indexed product below. What the
        // user needed and did not have is the *reason*, which
        // `loadedView.invalidatedCalibration` now carries. Adding a separate
        // invalidation pass would be a second code path clearing the same state.
        // (Strain cleared earlier, before the calibration reset — see the
        // Gate B finding 3 comment above the `calibration = Calibration()`
        // line.)
        acomSession.resetForDataset(rx: descriptor.rx, ry: descriptor.ry)
        acomSession.lastMeasuredTemplateCount = nil
        acomSession.lastMeasuredBackend = nil
        realSpaceDisplayOrientation = .identity
        realSpaceDisplayMirrored = false
        activePane = .diffraction
        realSpaceShape = .point
        resultPresentation.setVirtualDiffractionPattern(nil)
        realSpaceRadius = Float(max(3, min(descriptor.rx, descriptor.ry) / 12))
        navigation.workspaceArea = .prepare

        // Seeded with the probe radius when the file already carried one (an
        // imported py4DSTEM/EMD calibration), so an import that never runs
        // Origin calibration still gets a probe-scaled minimum spacing. Read
        // after `probeKernel = nil` above, so this cannot pick up the previous
        // dataset's kernel radius.
        diskDetection.diskParams = .detectorAdapted(
            qy: descriptor.qy, qx: descriptor.qx, probeRadius: fittedProbeRadius
        )

        if let recovery = pendingRecovery,
           recovery.datasetID == URL(fileURLWithPath: descriptor.filePath).standardizedFileURL.path,
           // The position is applied only when it is honest in THIS view —
           // same frame, inside the extents. The old clamp forced a
           // full-extent position (e.g. persisted after a promote) into a
           // crop-restored view: a defensible pixel the user never chose
           // (S3's carried finding, fixed v2 S5). No position beats a
           // manufactured one.
           let position = recovery.position(
               inViewWith: loadedView.specification,
               rx: descriptor.rx, ry: descriptor.ry
           ) {
            selectedScan = ScanPos(x: position.x, y: position.y)
            // The remembered task is restored, but the WORKSPACE is not: a
            // reopened dataset always lands on Prepare. Dropping the user
            // back into Map or Reconstruct would start them mid-flow, past
            // the step that confirms the dataset and its calibration are
            // what they think — and calibration is per-session state the
            // recovery record does not carry.
            if let mode = AnalysisMode(rawValue: recovery.analysisMode) {
                navigation.analysisMode = mode
            }
        }
        pendingRecovery = nil

        if await unwindLoadIfNeeded(owner: loadOwner) { return }
        beginDatasetLoadingStage("Checking for a saved session…")
        let sessionSnapshot = await loadSessionSnapshot(for: descriptor)
        beginDatasetLoadingStage("Loading first diffraction pattern…")
        await loadCurrentPattern()
        if let sessionSnapshot {
            restoreSessionResult(from: sessionSnapshot, for: descriptor)
        }
        if datasetSession.isLoading {
            // statusText is about to be driven by the measured whole-cube pass;
            // don't flash a finished-looking bar in the performance panel first.
            beginDatasetLoadingStage("Preparing workspace…")
        } else {
            statusText = "Loaded \(descriptor.fileName) at \(descriptor.datasetPath)"
            progress = 1
        }
        if await unwindLoadIfNeeded(owner: loadOwner) { return }
        await buildDatasetPreview()
        if await unwindLoadIfNeeded(owner: loadOwner) { return }
        await preloadResidentCube(keepInMemory: keepInMemory)
        if await unwindLoadIfNeeded(owner: loadOwner) { return }
        // After the cube is settled, before the opening pass. That pass shows
        // only the virtual image (Prepare's own result): restored disks reach
        // the screen when Bragg Disks is entered, not here. The status line is
        // re-asserted after the pass because that analysis (and the load's own
        // stage lines) would otherwise overwrite the one sentence that says
        // what happened to the stored disks.
        let peaksNote = await restoreSessionPeaks(from: sessionSnapshot, for: descriptor)
        await restoreWorkingMaps(from: sessionSnapshot, for: descriptor)
        if await unwindLoadIfNeeded(owner: loadOwner) { return }
        if runInitialAnalysis {
            await runOpeningAnalysis()
        }
        if let peaksNote { statusText = peaksNote }
        storedDisksNotUsedNote = peaksNote?.hasPrefix("Stored disks not used") == true ? peaksNote : nil
    }
}
