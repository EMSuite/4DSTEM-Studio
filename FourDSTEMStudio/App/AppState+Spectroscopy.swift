import Foundation
import ShellLayout
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
import SpectroCore
#endif

/// The window's two documents (v5.0 WP2, ADR 053 item 3): a 4D cube, an EDX
/// spectrum image, or both. Placement, not an owner — the state is
/// `spectroscopy` (`SpectroscopySession`) and the 4D owners.
///
/// **The split.** `hasDataset` keeps its meaning, a 4D cube is open
/// (`descriptor?.is4D == true`), and every 4D gate keeps reading it, so no 4D
/// behaviour changes. `hasDocument` is the new, wider question — does the
/// window hold anything — asked only where a spectrum-only window must not
/// fall back to the welcome screen.
extension AppState {
    /// An EDX spectrum image is open in this window.
    var hasSpectrumImage: Bool { spectroscopy.source != nil }

    /// The window holds a document of either kind.
    var hasDocument: Bool { hasDataset || hasSpectrumImage }

    /// A spectrum image and no 4D cube: the 4D rooms have nothing to show.
    var isSpectrumOnly: Bool { hasSpectrumImage && !hasDataset }

    /// Whether the Go to <room> menu item may be chosen (`WorkspaceArea.isAvailable`).
    func isWorkspaceAvailable(_ area: WorkspaceArea) -> Bool {
        area.isAvailable(hasFourDCube: hasDataset, hasSpectrumImage: hasSpectrumImage)
    }

    /// Whether the sidebar disables this room and `selectWorkspace` declines
    /// it: a 4D room in a spectrum-only window. Narrower than
    /// `!isWorkspaceAvailable` on purpose — with no document at all the
    /// sidebar's rooms stay selectable, as they were before the seventh room.
    /// With a 4D cube and no spectrum image, Spectroscopy is withheld: it would open empty.
    func isWorkspaceWithheld(_ area: WorkspaceArea) -> Bool {
        (isSpectrumOnly && area.needsFourDCube)
            || (hasDataset && !hasSpectrumImage && area.needsSpectrumImage)
    }

    /// Opening a 4D file while this window holds only a spectrum image opens a
    /// NEW window (supervisor's decision, 2026-10-05, on Fable's advice): Velox
    /// and GMS open every file as its own document, and attaching the cube here
    /// would assert a registration between the two scans that the app cannot
    /// state until WP3's registration record. Both open funnels (`openFile`,
    /// `openFileForConfiguration`) ask this first; true means the URL went to
    /// the new window and this window does nothing. With no spectrum image, or
    /// with a 4D cube already open, it is false and the open runs as before.
    /// No route set (a test, a harness) also leaves the open as before.
    func routesOpenToNewWindow(_ url: URL, configure: Bool) -> Bool {
        guard isSpectrumOnly, let route = openInNewWindow else { return false }
        route(url, configure)
        if agentLastRun?.finished == false { agentLastRun?.openedNewWindow = true }   // a job must not go on in this window (#518)
        return true
    }

    /// The entry point a reader calls with an opened EDX spectrum image. The image becomes this window's — beside the
    /// 4D cube when one is open, which it leaves untouched — and the window shows its room.
    func openSpectrumImage(_ source: any SpectrumImageSource) {
        attachSpectrumImage(source)
        selectWorkspace(.spectroscopy)
        statusText = "Opened \(source.metadata.fileName)"
    }

    /// Makes `source` the window's spectrum image and binds the room to it, WITHOUT changing the room: the GMS joint open
    /// lands on the 4D cube's room as before and the Spectroscopy room is then one ⌘6 away.
    func attachSpectrumImage(_ source: any SpectrumImageSource) {
        spectroscopy.open(source)
        spectroscopy.attachedCubePath = hasDataset ? descriptor?.filePath : nil
        wireEDS()
        dropThicknessOfAnotherFile(opening: source.metadata.filePath)   // before the bind, which cancels the old image's work
        edx.bind(source)
        // E1: the only registration the app states is the identity of a GMS joint attach (same Experiment ID and scan grid).
        if hasDataset, source.metadata.sameScanAsCube {
            spectroscopy.registration = PoolCatalogue.identityRegistration(width: source.nx, height: source.ny)
            spectroscopy.registeredCubePath = descriptor?.filePath
        }
        wirePoolHooks()
        refreshSpectroscopyPools()
    }

    /// Lets go of the window's spectrum image: the EDS room drops its source and stops its runs, and the session forgets it.
    func detachSpectrumImage() {
        if edx.hasImage || edx.isOpening { edx.close() }
        spectroscopy.close()
    }

    // MARK: Pools of the 4D scan (E1)

    /// The 4D products tell the window when they change (a publish or a clear): the pools are rebuilt, never stale (H8).
    /// Set once; the products hold nothing of the room.
    func wirePoolHooks() {
        phaseMapping.onChange = { [weak self] in self?.refreshSpectroscopyPools() }
        diffractionGroups.onChange = { [weak self] in self?.refreshSpectroscopyPools() }
    }

    /// Builds the catalogue off the main actor and lands it if nothing newer was asked meanwhile (`poolRequest`). The pool
    /// masks come from `MaskTransport` through the session's registration; no spectrum is summed here.
    func refreshSpectroscopyPools() {
        guard let source = spectroscopy.source else { return }
        // The identity was stated for one cube; with another (or none) in the window the claim is gone.
        if spectroscopy.registration != nil, !hasDataset || descriptor?.filePath != spectroscopy.registeredCubePath {
            spectroscopy.registration = nil; spectroscopy.registeredCubePath = nil
        }
        spectroscopy.poolTask?.cancel()
        spectroscopy.poolRequest += 1
        let request = spectroscopy.poolRequest
        let inputs = PoolCatalogue.Inputs(
            hasFourDCube: hasDataset, registration: spectroscopy.registration, spectrumWidth: source.nx, spectrumHeight: source.ny,
            // A map of part of the scan makes no pools: its "Not indexed" would hold every position it left out (#332).
            phaseMap: phaseMapping.lastRun?.region == nil ? phaseMapping.map : nil, phaseGeneration: phaseMapping.generation,
            groups: diffractionGroups.result, groupGeneration: diffractionGroups.generation)
        spectroscopy.poolTask = Task { @MainActor [weak self] in
            let catalogue = await Task.detached(priority: .userInitiated) { PoolCatalogue.build(inputs) }.value
            guard let self, !Task.isCancelled, self.spectroscopy.poolRequest == request else { return }
            self.refreshPrecipitateJoins()   // the registration may have changed with the pools
            self.edx.applyPools(Self.edsPools(catalogue))   // the EDS room owns the pools and the fallback of a vanished one
        }
    }

    /// v5.0 WP2: the shipped-behaviour change. A Velox EMD (it used to open as a one-row cube, open-items) or a DM4 whose
    /// only 3D+ object is an EDS spectrum image opens as a spectrum image: no cube, the Spectroscopy room selected.
    /// Returns false, having touched nothing, for every other file, so the 4D open that follows is exactly as before.
    ///
    /// Off the main actor: sniffing the file and decoding it (~3.6 s for a 1.7 GB Velox file) run in detached tasks, the
    /// open is bracketed as a load (progress, Cancel) like the 4D open, and a cancel stops the read at its next step (#572). A spectrum image
    /// holds no security-scoped access after the read (it is read whole) and is not added to Recents (a Recent re-opens through
    /// `openFile`, which routes it again, but Recents carry sidecar semantics that spectrum images do not have yet).
    /// The security-scope calls and the sniff, injectable so a test can see the order. The sniff MUST run inside the scope: for
    /// a sandboxed Recents or Reopen bookmark URL it cannot read the file outside it, answers `.other`, and the 4D open would
    /// take the Velox HAADF stack for a one-row cube (the shipped defect).
    nonisolated struct SpectrumOpenAccess {
        var start: (URL) -> Bool = { $0.startAccessingSecurityScopedResource() }
        var stop: (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }
        var kind: @Sendable (String) -> SpectrumFileKind = { SpectrumImageOpener.kind(ofFileAt: $0) }
        /// The read itself, asked for a cancel at each step and reporting how far it is.
        var read: @Sendable (String, SpectrumFileKind, @escaping @Sendable () -> Bool, @escaping @Sendable (Double) -> Void) throws -> LoadedSpectrumImage = {
            try SpectrumImageOpener.open(path: $0, kind: $1, cancelled: $2, progress: $3)
        }
    }

    func openAsSpectrumImageIfApplicable(_ url: URL, access: SpectrumOpenAccess = SpectrumOpenAccess()) async -> Bool {
        guard Self.mayHoldSpectra(url) else { return false }
        let accessed = access.start(url)
        defer { if accessed { access.stop(url) } }
        return await openSpectra(await Self.spectra(in: url, sniff: access.kind), of: url, access: access)
    }

    /// What a file holds for the Spectroscopy room; `none` is a 4D open.
    nonisolated enum SpectrumContent {
        case none
        /// A single spectrum (.msa, EMSA/MAS): a one-pixel spectrum image.
        case msa
        /// A Velox file with only single spectra is not a spectrum image to the kit: its first spectrum opens as a one-pixel image.
        case veloxSpectrum(LoadedSpectrumImage, liveTimeSeconds: Double?, realTimeSeconds: Double?)
        case image(SpectrumFileKind)
    }

    /// The extension picks the candidates (FormatoKit's rule); any other file is a 4D open and is never sniffed.
    nonisolated static func mayHoldSpectra(_ url: URL) -> Bool { ["msa", "emd", "dm4"].contains(url.pathExtension.lowercased()) }

    /// One detached pass sniffs the file (FormatoKit's route, then the spectrum kind): both open an HDF5 file under the HDF5 lock,
    /// so neither runs on the main actor, and the file is not routed twice (design review 2026-10-22). The caller holds the file's
    /// security scope.
    nonisolated static func spectra(in url: URL, sniff: @escaping @Sendable (String) -> SpectrumFileKind) async -> SpectrumContent {
        let ext = url.pathExtension.lowercased(), path = url.path
        return await Task.detached(priority: .userInitiated) { () -> SpectrumContent in
            if FileRouting.route(path: path) == .singleSpectrum { return .msa }
            guard ext == "emd" || ext == "dm4" else { return .none }   // an .msa whose content is not one: a 4D open decides
            let kind = sniff(path)
            if kind != .other { return .image(kind) }
            guard ext == "emd", let single = FileRouting.veloxSpectrum(path: path) else { return .none }
            return .veloxSpectrum(single.image, liveTimeSeconds: single.liveTimeSeconds, realTimeSeconds: single.realTimeSeconds)
        }.value
    }

    /// Opens what `spectra(in:)` found. False, having touched nothing, for a file that holds none.
    func openSpectra(_ content: SpectrumContent, of url: URL, access: SpectrumOpenAccess) async -> Bool {
        let path = url.path, kind: SpectrumFileKind
        switch content {
        case .none: return false
        case .msa:
            do { openSpectrumImage(try FileRouting.spectrumImage(msaPath: path)) } catch { present(error) }
            return true
        case .veloxSpectrum(let image, let liveTime, let realTime):
            openSpectrumImage(image)
            // The detector's live and real time are said in the session log.
            let times = [liveTime.map { String(format: "live time %.4g s", locale: .autoupdatingCurrent, $0) },
                         realTime.map { String(format: "real time %.4g s", locale: .autoupdatingCurrent, $0) }].compactMap { $0 }
            if !times.isEmpty { activityLog.record("\(url.lastPathComponent): single spectrum, " + times.joined(separator: ", ")) }
            return true
        case .image(let found): kind = found
        }
        // One window rule (owner's reverse case, R2 round 2): a window that holds a 4D cube does not take a spectrum image
        // from a file open either; it goes to a NEW window, as a 4D file does from a spectrum-only one. (The joint GMS
        // attach does not come through here.)
        if hasDataset, let route = openInNewWindow {
            route(url, false)
            if agentLastRun?.finished == false { agentLastRun?.openedNewWindow = true }
            return true
        }
        let load = beginDatasetLoading("Opening \(url.lastPathComponent)…")
        errorMessage = nil
        defer { finishDatasetLoading(owner: load) }
        let reading = kind == .veloxSpectrumImage
            ? "Reading the spectrum stream of \(url.lastPathComponent)…"
            : "Reading the EDS spectrum image of \(url.lastPathComponent)…"
        beginDatasetLoadingStage(reading)
        let progress: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { @MainActor [weak self] in
                guard let self, self.datasetSession.owns(load), !load.isCancelled else { return }   // a late report never covers "Cancelling…"
                self.datasetSession.reportLoadingProgress(fraction, reading)
            }
        }
        let read = access.read
        do {
            let image = try await Task.detached(priority: .userInitiated) {
                try read(path, kind, { load.isCancelled }, progress)
            }.value
            guard datasetSession.owns(load) else { return true }   // another open took the window meanwhile
            if load.isCancelled || datasetSession.loadWasCancelled { statusText = "Load cancelled"; return true }
            openSpectrumImage(image)
        } catch {
            guard datasetSession.owns(load) else { return true }
            if load.isCancelled { statusText = "Load cancelled" } else { present(error) }
        }
        return true
    }

    /// After a 4D cube opened from a GMS file: attaches the file's EDS spectrum image, if it has one, as the window's
    /// spectrum image, registered by identity (same Experiment ID and scan grid) or with the reason it is not. A failure
    /// here never fails the cube's open: it is said in the status line.
    func attachGMSSpectrumImage(of url: URL, descriptor: DatasetDescriptor) async {
        guard url.pathExtension.lowercased() == "dm4" else { return }
        let path = url.path
        let identity = GMSFourDIdentity(objectIndex: Self.gmsObjectIndex(descriptor.datasetPath),
                                        scanWidth: descriptor.rx, scanHeight: descriptor.ry,
                                        voltageKV: calibrationSession.hasUsableVoltage ? calibrationSession.acceleratingVoltage : nil)
        // The status line says what is going on; it must not outlive it: every way out replaces it (success, none, failure, a
        // different window document) — the line is put back to what it said before only if it still says this.
        let looking = "Looking for an EDS spectrum image in \(url.lastPathComponent)…"
        let before = statusText
        statusText = looking
        let result: Result<LoadedSpectrumImage?, Error> = await Task.detached(priority: .userInitiated) {
            Result { try SpectrumImageOpener.openGMSEDS(path: path, fourD: identity) }
        }.value
        // The cube is already showing (this runs after the load finished): attach only if it is still this window's cube.
        guard self.descriptor?.filePath == descriptor.filePath, hasDataset else {
            if statusText == looking { statusText = before }
            return
        }
        switch result {
        case .success(let image?):
            attachSpectrumImage(image)
            // The session's sentence on its stored disks (set by the open just before) is not written over: it is the only
            // place that says what happened to them.
            let disksNote = before.hasPrefix("Disks restored") || before.hasPrefix("Stored disks not used")
            statusText = disksNote ? before + " · EDS spectrum image attached" : "Attached the EDS spectrum image of \(url.lastPathComponent)"
        case .success(nil): if statusText == looking { statusText = before }
        case .failure(let error): statusText = "The EDS spectrum image in \(url.lastPathComponent) was not attached: \(error.localizedDescription)"
        }
    }

    /// `ImageList.4.ImageData.Data` -> 4.
    static func gmsObjectIndex(_ datasetPath: String) -> Int? {
        let parts = datasetPath.split(separator: ".")
        return parts.count >= 2 && parts[0] == "ImageList" ? Int(parts[1]) : nil
    }
}

// MARK: Quantify rows in Results (owner card P4 b, ADR 061 §3)

/// What a recorded Quantify step shows in the Results room of a 4D window: one row per step, read from the step's own
/// parameters (nothing is recomputed). The result strings are written into the step when the run lands
/// (`AppState.edsResultParameters`), so a step recorded before this wrote none says so.
struct QuantificationRow: Identifiable, Equatable {
    struct Entry: Equatable { let key: String; let value: String }
    /// The lineage node's id.
    let id: String
    /// What was quantified: "Whole map", "Region 1 · drawn region", "A · phase pool", "Not indexed pool", "Group 1 · group pool".
    let title: String
    /// "Polynomial background · Computed k · Least squares".
    let method: String
    /// "Al 97.6 ± 0.5 · Si 1.5 ± 0.3 at%", or why there is none.
    let result: String
    /// The step's readable keys (not the method JSON or the registration record).
    let parameters: [Entry]
}

enum QuantificationRows {
    /// The Quantify steps of `lineage`, newest first. A run whose inputs are unchanged collapses into the previous step
    /// (`SessionLineage.recordRun`, ADR 047 R3), so a rerun of the same step is one row, as the lineage says.
    static func rows(in lineage: SessionLineage) -> [QuantificationRow] {
        lineage.nodes.filter { $0.kind == QuantificationStep.kind }.reversed().map { row($0) }
    }

    static func regionLabel(kind: String, name: String) -> String {
        switch kind {
        case "wholeMap": return "Whole map"
        case "drawn": return "\(name) \u{00B7} drawn region"
        case "phase": return "\(name) \u{00B7} phase pool"
        case "group": return "\(name) \u{00B7} group pool"
        case "notIndexed": return "Not indexed pool"
        case "object": return "\(name) \u{00B7} object"
        default: return name
        }
    }

    static func row(_ node: SessionLineage.Node, locale: Locale = .autoupdatingCurrent) -> QuantificationRow {
        let p = node.parameters
        let kind = p["region_kind"] ?? "wholeMap"
        let method = ["background", "k_factors", "estimator"].compactMap { p[$0] }
        let unit = p["result_unit"] ?? "at%"
        let result: String
        if let at = p["result_at"], !at.isEmpty { result = "\(CalibrationUnitConversion.localizedRecordLine(at, locale: locale)) \(unit)" }
        else if p["result_at"] != nil { result = "no at% computed" }
        else { result = "no result recorded in this step" }
        // `validation` is hidden too: a step recorded before `method_reference` replaced it still carries it.
        let hidden: Set<String> = ["method_json", "registration", "result_at", "result_wt", "result_unit", "validation"]
        let shown = p.filter { !hidden.contains($0.key) }.sorted { $0.key < $1.key }.map { QuantificationRow.Entry(key: $0.key, value: $0.value) }
        var entries = shown
        if let wt = p["result_wt"], !wt.isEmpty {
            entries.insert(.init(key: "result_wt%", value: CalibrationUnitConversion.localizedRecordLine(wt, locale: locale)), at: 0)
        }
        return QuantificationRow(
            id: node.id, title: regionLabel(kind: kind, name: p["region_name"] ?? "Whole map"),
            method: method.isEmpty ? "method not recorded" : method.joined(separator: " \u{00B7} "), result: result,
            parameters: entries)
    }
}

extension AppState {
    /// The Results room's Quantify rows. Only a window with a 4D cube has them; an EMD opened alone stays Export-only (P4 b).
    var quantificationRows: [QuantificationRow] { hasDataset ? QuantificationRows.rows(in: replay.lineage) : [] }
}

#if DEBUG
/// A small synthetic spectrum image (32 x 32 px, 1024 channels of 10 eV; an Al matrix with a Mg-Si blob), so the room can be
/// seen without a file: `--demo-spectrum-fixture` opens it in a fresh window (`DatasetWindow`, the `--demo-fixture` shape).
/// DEBUG builds only. Its counts are made up and say nothing about any sample.
enum DemoSpectrumImageSource {
    /// The launch flag's once-guard, process-wide (`DatasetWindow`).
    static var openedAtLaunch = false

    /// `beamEnergyKeV` nil keeps the metadata the goldens were recorded with; the launch flag states 200 kV so Auto ID and Quantify can run.
    static func make(beamEnergyKeV: Double? = nil) -> LoadedSpectrumImage {
        let ny = 32, nx = 32, channels = 1024
        var counts = [UInt32](repeating: 0, count: ny * nx * channels)
        var state: UInt64 = 0x9E3779B97F4A7C15
        func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 40) / Double(1 << 24)
        }
        let peaks: [(keV: Double, matrix: Double, blob: Double)] = [(1.487, 40, 12), (1.254, 0.4, 14), (1.740, 0.4, 16)]
        for y in 0..<ny { for x in 0..<nx {
            let inBlob = pow(Double(x) - 16, 2) + pow(Double(y) - 16, 2) < 64
            for c in 0..<channels {
                let e = Double(c) * 0.01
                var mean = 0.4 * exp(-e / 3)
                for p in peaks { mean += (inBlob ? p.blob : p.matrix) * exp(-pow(e - p.keV, 2) / (2 * 0.0035)) * 0.02 }
                counts[(y * nx + x) * channels + c] = UInt32(max(0, mean + (next() - 0.5) * sqrt(max(mean, 0.01))))
            }
        } }
        var meta = SpectrumImageMetadata(fileName: "Demo spectrum image", filePath: "", scanWidth: nx, scanHeight: ny,
                                         channelCount: channels, energyOffsetEV: 0, energyDispersionEV: 10,
                                         scanPixelSize: 1, scanPixelUnit: "nm")
        meta.origin = nil
        meta.beamEnergyKeV = beamEnergyKeV
        return LoadedSpectrumImage(image: DenseSpectrumImage(ny: ny, nx: nx, channels: channels, counts: counts), metadata: meta,
                                   energyAxis: EnergyAxis(offset: 0, scale: 0.01, size: channels))
    }
}
#endif
import ShellEDXModel
