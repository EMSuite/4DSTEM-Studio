import DiffractoOrientation
import Foundation
import ShellEDXModel
import ShellLayout
import ShellMetal
import ShellSpectroscopy
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import CuboPhase
import DSTEMCore
import DSTEMSession
#endif

struct SimpleError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}

/// A real-space scan position. x is the scan column and y is the scan row.
struct ScanPos: Equatable {
    var x: Int
    var y: Int
}

enum PatternDisplayMode: String, CaseIterable, Identifiable {
    case current = "Current"
    case mean = "Mean"
    case max = "Max"

    var id: String { rawValue }
}

enum PatternScaleUnit: String, CaseIterable, Identifiable {
    case reciprocal = "Reciprocal"
    case milliradians = "mrad"
    var id: String { rawValue }
}

// `ParallaxResultProduct` moved to `Session/PhaseContrastProduct.swift` (seam
// 1, the archived notes): a Session-layer owner cannot reference a
// type defined in App/, so it moved with the state that uses it.

/// Which image pane the user is currently operating on. Determines which ROI
/// tools the left panel shows and where interactions are routed.
enum ActivePane {
    case diffraction   // detector ROI → real-space image (virtual imaging)
    case realSpace     // region ROI → diffraction pattern (virtual diffraction)
}

// `RegionShape` moved to `Core/Analysis/VirtualDetector.swift` (C7 session 4,
// budget relocation) — a placement change, not a policy change.

enum ComparisonSlot: Hashable { case a, b }

/// What one analysis entry point did — returned by the five run functions so
/// S6's replay executor learns the verdict from a typed value written at the
/// exit site, never by scraping a UI string that a copy edit could reword
/// (Gate A findings A1/A2/B6, 2026-08-25). Interactive call sites ignore it.
enum AnalysisRunOutcome: Equatable {
    /// The result published — the recipe-recording path, exactly.
    case published
    /// The user (or a dataset change) stopped it; deliberately distinct from
    /// `failed` so an overnight summary never calls a cancel a failure.
    case cancelled
    /// Ran and did not publish, with the reason in the app's voice.
    case failed(String)
}

@Observable
final class AppState {
    /// Seam 6: the live reader/array pair,
    /// dataset list, preview, loading state and stale-publish epoch. Readers go
    /// directly to the owner; AppState has no forwarding properties.
    let datasetSession = DatasetSession()

    /// Whether the open cube is held in memory, and the preload's progress.
    /// Owned by its own type, with no forwarding properties on `AppState` —
    /// see `DatasetResidency.swift` for why. Views read `residency.…`.
    let residency = DatasetResidency()

    /// Which part of the source file is loaded, and what moving the calibration
    /// into that frame cost. Stage L3's seam — see `Session/LoadedView.swift`.
    let loadedView = LoadedView()

    var openURL: URL?
    @ObservationIgnored var pendingRecovery: DatasetRecoveryRecord?
    /// S1's seam (the archived notes §7): the one
    /// owner of where this dataset's session sidecar is and whether the app
    /// may read it. Replaces a bare `scopedSessionSidecarURL` that eight call
    /// sites derived around in two different ways — see
    /// `Session/SessionSidecarLocator.swift`.
    /// Injectable because the locator persists bookmarks into `UserDefaults`,
    /// and the demo dataset's file path is a CONSTANT — a test that saves a
    /// sidecar for the demo through the real defaults plants a grant for
    /// every other demo-opening test (including one in a parallel worker
    /// PROCESS, which shares the persisted domain), which then adopts that
    /// test's calibration and recipe as session state. Measured 2026-08-25:
    /// `.mixed` replay frames and `sessionSidecar`-stamped Q scales appearing
    /// in unrelated suites. Tests that publish sidecars must construct
    /// `AppState(sessionSidecar:)` with a suite-private store.
    let sessionSidecar: SessionSidecarLocator

    init(
        sessionSidecar: SessionSidecarLocator = SessionSidecarLocator(),
        preferences: AppPreferences? = nil,
        recents: RecentDatasets? = nil
    ) {
        self.sessionSidecar = sessionSidecar
        self.recents = recents ?? RecentDatasets()
        // Local `let`, not `self.preferences`, so the closures handed to
        // `OperationCenter` below capture a plain value instead of `self`
        // before every other stored property has one (two-phase init).
        //
        // Finding C (adversarial review, 2026-09-21): the fallback must not
        // be `AppPreferences()`, whose default store is the real
        // `UserDefaults.standard` — `sessionSidecar` keeps
        // that same real store out of a bare `AppState()` by staying LAZY
        // (nothing touches the store until a caller asks a specific
        // question), but `AppPreferences.init` cannot be made lazy the same
        // way: by design (its own header) it decodes every key into a stored
        // `@Observable` property immediately, so it always has to read
        // something at construction. The mirror that fits here is instead
        // a private, uniquely named suite nothing else ever opens, applied
        // automatically so none of the ~123 bare `AppState()`/
        // `AppState(recents:)` call sites in FourDSTEMStudioTests (this file is
        // hosted inside mac4DSTEM.app under the unit gate, so `.standard` IS
        // the app's own domain) can seed from, or write into, the owner's
        // real Settings. Production never reaches this branch — the one
        // production call site (`App/FourDSTEMStudioApp.swift`) always supplies
        // its own `AppPreferences(defaults: .standard)` explicitly — so nothing
        // about shipped behaviour changes.
        let preferences = preferences ?? AppPreferences(defaults: Self.scratchPreferencesDefaults())
        self.preferences = preferences
        self.operationCenter = OperationCenter(
            beginKeepAwake: {
                ProcessInfo.processInfo.beginActivity(
                    options: AppState.analysisActivityOptions(keepAwake: preferences.keepAwake),
                    reason: "4DSTEM Studio analysis run"
                )
            },
            endKeepAwake: { ProcessInfo.processInfo.endActivity($0) }
        )
        // Session S21 (`ROADMAP.md` "Settings window"): a FRESH window's
        // starting colormap/intensity/engine choice, read once here — never
        // re-applied later, so an analysis's own colormap choice (a
        // diverging strain or DPC-difference map, `AppState+DPC.swift`,
        // `AppState+ResultPresentation.swift`) is never overridden by a
        // stale default.
        //
        // `patternColormap`/`logScale` bump `patternVersion` on every
        // assignment (their own `didSet`, below) — restore it after seeding
        // so this one-time default is invisible to version-gated caches, the
        // same reason `resultPresentation.seedInitialColormap` exists rather
        // than a plain `resultColormap =`.
        let priorPatternVersion = patternVersion
        patternColormap = preferences.diffractionColormap
        logScale = preferences.intensityDisplay.isLog
        patternVersion = priorPatternVersion
        resultPresentation.seedInitialColormap(preferences.mapColormap)
        // The seam signals presentation changes (component switches); the
        // displayed image is shared display state, so the derivation stays
        // here. Weak: AppState owns the seam, never the reverse.
        strain.onPresentationChange = { [weak self] in
            self?.applyStrainDisplay()
        }
        // Same ownership direction as the strain seam: AppState owns
        // navigation, never the reverse. This closure is the recovery
        // persist the old stored `navigation.analysisMode`'s didSet performed.
        // 7c 4b: the ACOM effects that need the window. The scope drives the
        // region selection on the real-space pane; display writes republish
        // the map; an invalidated map clears the published product.
        acomSession.onScopeChange = { [weak self] scope in
            guard let self else { return }
            if scope == .selectedRegion {
                acomSession.regionSelectionActive = true
                realSpaceShape = .rectangle
                realSpaceRadius = Float(acomSession.regionRadius)
                Task { await self.ensureScanNavigator() }
            } else {
                acomSession.regionSelectionActive = false
            }
        }
        acomSession.onRegionRadiusChange = { [weak self] radius in
            guard let self, acomSession.scope == .selectedRegion else { return }
            acomSession.regionSelectionActive = true
            realSpaceRadius = Float(radius)
        }
        acomSession.onDisplayChange = { [weak self] in self?.applyACOMDisplay() }
        acomSession.onResultInvalidated = { [weak self] in
            guard let self, navigation.analysisMode == .acom else { return }
            resultPresentation.replaceProduct(nil)
            resultPresentation.bumpResultVersion()
        }
        navigation.onModeChange = { [weak self] in
            self?.persistRecoveryPosition()
        }
        // Seam 3: the live overlay needs
        // `probeKernel`/`navigation`/`displayedPattern`, none of which
        // `diskDetection` holds — same hook shape as `strain
        // .onPresentationChange` above. Body unchanged from the pre-seam
        // `diskParams` `didSet`.
        diskDetection.onParamsChange = { [weak self] in
            Task { await self?.detectCurrentPattern() }
        }
        // Seam 4: the display derivation needs
        // `comField`/`descriptor`/`navigation`/`calibrationSession`, none of
        // which `dpc` holds — same hook shape as `diskDetection
        // .onParamsChange` above. Body unchanged from the pre-seam
        // `dpcDisplay` `didSet` (its return value was ignored there too).
        dpc.onDisplayChange = { [weak self] in
            _ = self?.applyDPCDisplay()
        }
        detectorTraining.install(in: learnedDetection)
        // Review a5 / owner card D3 (a): the sidecar-rewrite gate asks which view the sidecar records, which view is
        // loaded and what the sidecar holds — this object's facts, read live, the same hook shape as the seams above.
        gates.sessionView = { [weak self] in
            guard let self else { return nil }
            return SessionGates.SessionView(
                recorded: sessionLoadSpecification, loaded: loadedView.specification,
                savedResults: sessionInventory.results.map { .init(kind: $0.kind, name: $0.displayName) },
                keptMaps: sessionInventory.workingMaps
            )
        }
        // Review a6 / owner card D2 (a): every window's state is known, weakly, to the open-dataset registry.
        enrollInOpenDatasetRegistry()
    }

    /// A private, uniquely named `UserDefaults` suite for `init`'s
    /// `preferences` fallback — see Finding C's note above. `init` only reads
    /// from it, and an unwritten suite leaves no file behind. A write through
    /// `preferences` later does leave one, for good: a test that changes a
    /// setting passes an `AppPreferences` of its own (#627).
    private static func scratchPreferencesDefaults() -> UserDefaults {
        let suite = "mac4dstem.appstate-default-preferences.\(UUID().uuidString)"
        return UserDefaults(suiteName: suite) ?? .standard
    }

    /// The recents list and its location labels. S3's seam
    /// (the archived notes §7) — see `Session/RecentDatasets.swift`.
    /// Views read `recents.…`; no forwarding properties. // v2 S3
    let recents: RecentDatasets
    /// The session's recipe — which analyses ran, with which parameters. S5's
    /// seam (the archived notes §7) — see `Session/SessionReplay.swift`.
    /// No forwarding properties. // v2 S5
    let replay = SessionReplay()
    /// The state of the unattended promote run — S6's seam
    /// (the archived notes §7) — see `Session/ReplayRun.swift`.
    /// Views read `replayRun.…`; no forwarding properties. // v2 S6
    let replayRun = ReplayRun()
    /// The dataset epoch the promote run replays on, nil during its reopen
    /// (`executeReplay` sets it). A file the user opens mid-run is not the
    /// promote run's, and its own runs are not refused (`promoteRunRefusesUserRuns`).
    @ObservationIgnored var promoteRunEpoch: Int?
    /// The configured-open slot consumed by commit or discard. The payload's
    /// preview/configuration remain owned by `PendingLoad`; no forwarding.
    let promotionRun = PromotionRun<PendingLoad>()
    /// The session's "may I?" policy gates — S7's seam
    /// (the archived notes §7) — see `Session/SessionGates.swift`.
    /// Views read `gates.…`; no forwarding properties. // v2 S7
    let gates = SessionGates()
    /// The strain product and its run controls — S8's seam
    /// (the archived notes §7) — see `Session/StrainProduct.swift`.
    /// Views read `strain.…`; no forwarding properties. // v2 S8
    let strain = StrainProduct()
    let diffractionGroups = DiffractionGroupsProduct()
    let phaseMapping = PhaseMappingProduct()
    /// Spatial precipitate objects. Session S3
    /// (archived `docs/v3-features.md#precipitates-mp-plan`) wired its first
    /// producer: `AppState+PhaseMapping.swift` publishes here from every
    /// finished vector-matched phase map, via the pure
    /// `PhaseMapObjectsBridge`. The pre-registered FULL-diffraction-pattern
    /// classification route this owner was originally scoped for
    /// (archived `docs/v3-features.md#precipitate-classification` §2) remains unbuilt and
    /// would be a second producer, not a replacement. Neither producer nor
    /// this owner adds a method of its own beyond the phase map's. Views read
    /// `precipitateClassification.…` directly; no forwarding properties.
    let precipitateClassification = PrecipitateClassificationProduct()
    /// The specimen thickness behind the precipitate counts (typed, with its source); recorded on the objects run's lineage node
    /// so the sidecar carries it. Set through `setPrecipitateThickness`.
    private(set) var precipitateThickness: ThicknessEntry?
    /// Composition and strain under each precipitate object (task 42), joined off the main actor from the quantified maps and the
    /// strain map; the object report reads them. Recomputed by `refreshPrecipitateJoins`.
    private(set) var precipitateJoins = PrecipitateJoins()
    @ObservationIgnored var precipitateJoinGeneration = 0
    /// Owner: the precipitate object report (`precipitateObjectReport`). The last refusal of the report said in the Output, so a
    /// refusal is said once, not at every redraw that reads the report (mac4DSTEM#300).
    @ObservationIgnored var lastPrecipitateReportRefusal: String?
    /// The running join (one pooled fit per object can take a while): a newer request cancels it.
    @ObservationIgnored var precipitateJoinTask: Task<Void, Never>?
    /// What the standing composition per object was fitted with (the room's method hash; nil: not quantified).
    @ObservationIgnored var precipitateCompositionKey: String?
    /// The axes the standing strain per object is in (#591); nil: no strain map was joined.
    @ObservationIgnored var precipitateStrainFrame: StrainPresentationFrame?
    /// `watchInputsOfObjectJoins` is armed: once per window, by the first join.
    @ObservationIgnored var watchesObjectJoinInputs = false
    /// The variant run's settings (suite task 40); nil is off. Recorded on the objects run's lineage node like the thickness; set through
    /// `setPrecipitateVariantSettings`. Nothing is computed without them.
    private(set) var precipitateVariantSettings: VariantSettings?
    func assignPrecipitateVariantSettings(_ settings: VariantSettings?) { precipitateVariantSettings = settings }
    func assignPrecipitateThickness(_ entry: ThicknessEntry?) { precipitateThickness = entry }
    func assignPrecipitateJoins(_ joins: PrecipitateJoins) {
        precipitateJoins = joins
        // An object table that is already open follows its run (`PrecipitateReportUpdates`): the joins land after it opened.
        if let report = precipitateObjectReport { onPrecipitateReportChange?(report) }
    }
    /// Set by the dataset window: hands the report to the app's relay for open object tables.
    @ObservationIgnored var onPrecipitateReportChange: ((PrecipitateObjectReport) -> Void)?
    /// The precipitate glyph overlay's switches (Precipitates section): a view choice of this window, never persisted or published.
    var precipitateOverlay = PrecipitateOverlaySettings()
    /// The object under the pointer on a scan pane (the overlay writes its readout beside it).
    private(set) var precipitateHoverID: Int?
    func updatePrecipitateHover(x: Int?, y: Int?) {
        var id: Int?
        if let x, let y, precipitateOverlay.onPanes, let set = cachedPrecipitateGlyphSet() {
            id = set.hit(x: Double(x), y: Double(y), settings: precipitateOverlay)?.id
        }
        if id != precipitateHoverID { precipitateHoverID = id }
    }
    /// The glyphs for the scan panes, remembered per (classification run, minimum size).
    @ObservationIgnored private let glyphSetCache = LastValueCache<GlyphKey, PrecipitateGlyphSet?>()
    private struct GlyphKey: Equatable { var source: UUID?; var minimum: Int }
    /// The glyph set of the current objects report, nil without one. Cheap after the first read per run and minimum size.
    func cachedPrecipitateGlyphSet() -> PrecipitateGlyphSet? {
        guard precipitateOverlay.onPanes, let source = precipitateClassification.sourceID else { return nil }
        return glyphSetCache.value(for: GlyphKey(source: source, minimum: precipitateClassification.minimumObjectAreaPx)) {
            precipitateObjectReport.map(PrecipitateGlyphSet.make)
        }
    }
    /// The Settings window's state (session S21, `ROADMAP.md` "Settings
    /// window, Xcode-style sidebar"). Reached from here only for the few
    /// places `AppState` itself must consult a default — seeding a fresh
    /// window's colormap/intensity/engine choices and the primary "Open
    /// Dataset…" behaviour in `init`/`requestOpenDataset` below, and the
    /// keep-awake closure handed to `operationCenter`. Every VIEW reads
    /// `AppPreferences` from `.environment(preferences)` instead
    /// (`App/FourDSTEMStudioApp.swift`), never through this property. Injectable
    /// for the same reason `sessionSidecar` is — a test that wants to
    /// assert on a CHOSEN preference must supply its own
    /// `AppPreferences(defaults:)` — but unlike `sessionSidecar`, the omitted
    /// case is ALSO safe: `init`'s fallback is a private scratch suite, never
    /// `.standard` (Finding C, adversarial review 2026-09-21; see `init`'s
    /// `scratchPreferencesDefaults()`), so a bare `AppState()` cannot read or
    /// write the owner's real Settings either way.
    let preferences: AppPreferences
    /// Seam 5: the retained product, result
    /// controls and their derived caches. Views read `resultPresentation.…`;
    /// cross-owner combiners are placed in `AppState+ResultPresentation.swift`.
    let resultPresentation = ResultPresentation()
    /// The last reciprocal-pixel calibration attempt — S13's seam
    /// (the archived notes §7) — see `Session/QCalibrationRun.swift`.
    /// Views read `qCalibration.…`; no forwarding properties. // v2 S13
    let qCalibration = QCalibrationRun()
    /// The distortion fitted on the matrix's spots, pending until applied (mac4DSTEM#210).
    let spotDistortion = SpotDistortionRun()
    /// What happened this session, for the output strip
    /// (the archived notes §7) — see `App/ActivityLog.swift`.
    /// Views read `activityLog.messages`; no forwarding properties.
    let activityLog = ActivityLog()

    /// The ONE entry for recipe steps. Recording is suppressed while a
    /// dataset load is in flight: the automatic re-establishing pass on open
    /// (and after a promote or reconfigure) runs with whatever parameters the
    /// fresh session holds — DEFAULTS — and recording it would overwrite an
    /// adopted colleague's step with them. Merely opening a file must never
    /// mutate its recipe (Gate B-lite refutation F1, 2026-08-24). // v2 S5
    /// Also suppressed when the run was replay-initiated (`replaying`, passed
    /// down from the executor through the entry point): replaying a recipe
    /// must not mutate the recipe. Without this, a replayed disk detection's
    /// `invalidating:` would DELETE the strain and ACOM steps mid-run, so a
    /// replay that halted between them would have destroyed the very recipe
    /// it was executing. Keyed on the CALLER, not on `replayRun.isRunning`
    /// (Gate A findings A4/B3, 2026-08-25). A user-initiated run no longer
    /// interleaves with the replay on its dataset — `beginCancellableOperation`
    /// refuses it (`promoteRunRefusesUserRuns`) — but a run on a file opened
    /// mid-replay is that file's own pipeline edit and records as one. The
    /// recipe keeps its rehearsal values; what actually ran is the results'
    /// own provenance and the run summary. // v2 S6
    /// Widened from `private` (seam 2, the archived notes):
    /// `App/AppState+ACOM.swift`'s `runACOM` calls it from outside this file.
    ///
    /// Lineage (ADR 047 R2): the node this run became is remembered as the run
    /// that made the in-memory product of `kind` (`replay.producedStep`), and a
    /// suppressed run FORGETS it — a product must not be credited to a node
    /// whose settings it did not use. `stampsDisplayedProduct` is for the two
    /// run sites (virtual detector, DPC) that publish BEFORE they record: the
    /// product on screen is this run's, and gets its `lineage_step` now.
    func recordReplayStep(kind: String,
                                  parameters: [String: String],
                                  invalidating downstream: [String] = [],
                                  replaying: Bool,
                                  stampsDisplayedProduct: Bool = false) {
        guard !datasetSession.isLoading, !replaying else {
            replay.forgetProducedStep(kind: kind)
            // CR1 item 1: `publishProduct` stamped this product from the PREVIOUS run's
            // step before this site recorded; a skipped run made no node, so the
            // product must name none (a save would credit the wrong run).
            if stampsDisplayedProduct { unstampDisplayedProduct(lineageKind: kind) }
            return
        }
        let step = replay.record(kind: kind, parameters: parameters, invalidating: downstream,
                                 under: ReplayParameterFrame.of(loadedView.specification))
        if stampsDisplayedProduct { stampDisplayedProduct(lineageKind: kind, step: step) }
    }
    var recoveryRecord: DatasetRecoveryRecord? = WorkspaceRecoveryStore.recovery()
    var descriptor: DatasetDescriptor?
    var selectedScan = ScanPos(x: 0, y: 0)

    var currentPattern: DiffractionPattern?

    /// Last structural scan-space image available for positioning regions.
    /// This is navigation context, not a scientific result: selecting an ACOM
    /// region must not replace the Bragg map/result that can still be saved.
    var scanNavigationImage: FloatImage?
    var scanNavigationVersion = 0
    func bumpScanNavigationVersion() { scanNavigationVersion &+= 1 }

    /// The navigator inset's display-normalised pixels, remembered per scan
    /// navigation version. `normalized()` is O(scan) and the inset's body ran it
    /// on every scrub tick (review 2026-10-07, F4). The pixels are in the key as
    /// well as the version: they share the image's buffer, so an unchanged image
    /// compares by identity without a walk, and an image replaced without a bump
    /// (a dataset reopen resets the version to 0) cannot be served stale.
    @ObservationIgnored private let scanNavigationNormCache =
        LastValueCache<ScanNavigationNormKey, [Float]>()
    var scanNavigationNormComputeCount: Int { scanNavigationNormCache.computeCount }

    private struct ScanNavigationNormKey: Equatable {
        var version: Int
        var width: Int
        var height: Int
        var pixels: [Float]
    }

    func normalizedScanNavigationPixels(of image: FloatImage) -> [Float] {
        scanNavigationNormCache.value(for: ScanNavigationNormKey(
            version: scanNavigationVersion, width: image.width, height: image.height,
            pixels: image.pixels)
        ) { image.normalized() }
    }
    /// Set only while `resultPresentation.resultImage` is the scalar map restored from the stable
    /// session sidecar. New scientific results clear it at publication.
    /// Read-only inventory of supported objects in the stable companion file.
    var sessionInventory: SessionSidecarInventory = .empty
    var comparisonProductA: DisplayedProduct?
    var comparisonProductB: DisplayedProduct?
    /// Owner: the saved-result picks (`selectSavedSessionResult`, `loadSavedSessionResult`). The latest pick for the view and for
    /// each comparison slot: an earlier pick whose file read finishes later does not land over it (mac4DSTEM#303).
    @ObservationIgnored var savedResultPick = 0
    @ObservationIgnored var comparisonPicks: [ComparisonSlot: Int] = [:]
    /// Called after a saved result's file read, before it lands; tests hold one pick there while another finishes. Nil in the app.
    @ObservationIgnored var savedResultReadForTesting: ((SessionResultDescriptor) async -> Void)?

    var meanPattern: DiffractionPattern?
    var maxPattern: DiffractionPattern?
    var patternDisplayMode: PatternDisplayMode = .current {
        didSet {
            patternVersion &+= 1
            Task { await detectCurrentPattern() }
        }
    }

    /// v2.5 step 4a: calibration state lives in `CalibrationSession`. Every
    /// reader goes there directly; the forwarders went in 7c slice 5b.
    let calibrationSession = CalibrationSession()
    /// Seam 1: the Parallax and single-slice
    /// ptychography products and their run controls. Every reader goes
    /// there directly; there are no forwarding properties.
    let phaseContrast = PhaseContrastProduct()
    let ptychography = PtychographySettings()
    /// Full rotation-calibration result (objective curves) for the
    /// diagnostics plot in the inspector.
    var lastRotationResult: RotationCalibration.Result?
    var patternVersion = 0

    // DPC: cached CoM shift field so display-mode switches don't re-run the
    // GPU. Widened from `private` (seam 4, the archived notes):
    // `App/AppState+DPC.swift`'s `runDPC`/`applyDPCDisplay` read/write it
    // from a different file.
    @ObservationIgnored var comField: [Float]?

    // Disk detection state. `diskParams` and its pure size-aware defaulting
    // moved to `diskDetection` (seam 3, the archived notes); these
    // stay because they read AppState-only or another owner's state
    // (`descriptor`, `probeKernel`, `calibrationSession`, `resultPresentation.braggVectors`)
    // that cannot move with it. `currentDiskDiagnostics`/`resultPresentation.braggVectors`/
    // `completedDiskSummary` widen from `private(set)` and
    // `liveDetectionRequest` from `private` — all four are now set/mutated
    // from `App/AppState+DiskDetection.swift`, a different file.
    var probeKernel: ProbeKernel?
    var currentPeaks: [BraggPeak] = []
    /// The scan position `currentPattern` was read at, and the one the live detection last finished on (#330): the agent door's
    /// `pattern_ready`, so a script reads disks only once they belong to the position it selected.
    @ObservationIgnored var currentPatternScan: ScanPos?
    @ObservationIgnored var detectedPatternScan: ScanPos?
    var currentDiskDiagnostics: DiskDetectionPatternDiagnostics?
    var completedDiskSummary: DiskDetectionScanSummary?
    /// The same for disks restored from a session, until a detection runs.
    var restoredDiskSummary: DiskDetectionScanSummary?
    @ObservationIgnored var liveDetectionRequest: UInt64 = 0
    /// Seam 3: the disk-detection run controls'
    /// one owner. Every reader goes there directly; there are no forwarding
    /// properties.
    let diskDetection = DiskDetectionProduct()

    /// ACOM state, plan and map live in `ACOMSession` (v2.5 step 6a); the
    /// forwarders went in 7c 4b. The run functions moved to
    /// `App/AppState+ACOM.swift` in seam 2 and
    /// still read the session directly; the session's hooks below carry the
    /// effects that need the window.
    let acomSession = ACOMSession()

    /// Learned-vs-classical detector option and state; no forwarding
    /// properties — see `Session/LearnedDetection.swift`.
    let learnedDetection = LearnedDetectionSession()

    /// Hand-clicked disk-centre labels (C7 session 4) — see `Session/DiskCentreLabels.swift`.
    let diskCentreLabels = DiskCentreLabelStore()

    /// The on-device training flow's state (C4b): the trained-model store, the pending review — see `App/DetectorTrainingSession.swift`.
    let detectorTraining = DetectorTrainingSession()

    /// Presentation-only orientation of the real-space viewer (backlog #17b).
    /// The retained product, its scan indices, and the scientific bundle are
    /// unaffected; see `RealSpaceDisplayOrientation` for why quarter turns only
    /// and why this is never offered for the diffraction pane.
    var realSpaceDisplayOrientation: RealSpaceDisplayOrientation = .identity

    /// Display-only horizontal mirror, composed after the rotation.
    var realSpaceDisplayMirrored = false

    /// The comparison's "Same scale" (Results): A and B on one colour range. Here, not in the view, so the agent door sets it
    /// (#297) and it outlives the comparison view being rebuilt for each new product.
    var comparisonSameScale = false

    /// The image panes' zooms while they are on screen, lent by the panes (`AgentDoorView.swift`, #297).
    @ObservationIgnored let paneZooms = AgentPaneZooms()

    var aperture = Aperture()
    /// The session's sentence when its stored disks were not taken at open ("Stored disks not used — …"), nil otherwise.
    /// Kept so the disk requirement can say why; set at every open.
    var storedDisksNotUsedNote: String?

    // Active pane + real-space region (virtual diffraction).
    var activePane: ActivePane = .diffraction
    var realSpaceShape: RegionShape = .point
    var realSpaceRadius: Float = 6            // scan px half-extent / radius
    /// Seam 4: the DPC display choice's one
    /// owner, `dpc.dpcDisplay` (its `didSet` is now `dpc`'s own
    /// `onDisplayChange` hook, wired in `init()`). Every reader goes there
    /// directly; there are no forwarding properties.
    let dpc = DPCProduct()
    /// CBED and scientific products deliberately own separate color choices.
    /// A diverging strain map must never recolor the diffraction evidence.
    /// Draw fit-verification overlays (origin/ellipse, strain lattice,
    /// matched ACOM template) on the diffraction pane.
    var showFitOverlay = true
    var patternColormap: ColormapKind = .viridis {
        didSet { patternVersion &+= 1 }
    }
    var patternScaleUnit: PatternScaleUnit = .reciprocal
    var logScale = true {
        didSet { patternVersion &+= 1 }
    }
    /// Display contrast window for the diffraction pane. Kept independent of
    /// the real-space result window so adjusting a CBED never changes a map.
    var patternDisplayRangeLo: Float = 0
    var patternDisplayRangeHi: Float = 1
    var patternGamma: Float = 1
    /// Navigation/selection seam (S22c): workspace, task and pane visibility
    /// live on `navigation`; the recovery persist that the old `navigation.analysisMode`
    /// didSet performed is wired through `navigation.onModeChange` in `init`.
    let navigation = WorkspaceNavigation()
    /// Owner: `SpectroscopySession` (v5.0 WP2) — the spectrum image and the room's state; a window's second
    /// document, beside the 4D owners. The rest is in `AppState+Spectroscopy.swift`.
    let spectroscopy = SpectroscopySession()
    /// Owner: `EDXSession` (MacEMUI's ShellEDXModel) — the EDS room's spectrum image, picks, regions and fit, the room both apps share;
    /// its 4D links are `AppState+EDS.swift`.
    let edx = EDXSession(host: .mac4DSTEM)
    /// Owner: `EDXRoomState` (MacEMUI's ShellSpectroscopy) — the EDS room's spectrum window, export in flight and display choices.
    let edxRoom = EDXRoomState()
    /// Set by the window (`DatasetWindow`): opens a file in a NEW window — see `routesOpenToNewWindow`.
    @ObservationIgnored var openInNewWindow: ((_ url: URL, _ configure: Bool) -> Void)?

    /// v2.5 step 5b: owned by `OperationCenter`; forwarded for the readers.
    /// No default expression (unlike most of this file's stored properties):
    /// its keep-awake closures are wired from `preferences` in `init`, so it
    /// cannot be built before that resolves. See `OperationCenter`'s own
    /// header for why the seam lives on `isBusy`'s `didSet` rather than here.
    let operationCenter: OperationCenter
    var isBusy: Bool { operationCenter.isBusy }
    var statusText = "No file loaded" {
        didSet { activityLog.record(statusText) }
    }
    /// The alert's words, nil when none is up. A message set anywhere takes the general title; `present` names a better one after it.
    var errorMessage: String? {
        didSet { if errorMessage != nil { errorTitle = Self.generalErrorTitle } }
    }
    var errorTitle = AppState.generalErrorTitle
    static let generalErrorTitle = "Something went wrong"
    /// Owner: the open (`claimOpen`, mac4DSTEM#303). True from the moment an open is claimed, synchronously on the main actor, until
    /// it returns: the one-load guard. `datasetSession.isLoading` starts only after the open's first awaits, so two opens (a drop and
    /// ⌘O, a double Finder open, an agent's open_file) both passed a guard on it alone.
    private(set) var openInFlight = false
    /// Owner: the run guard (`AppState+RunGuard.swift`, #313). The question asked before closing the window, opening another file
    /// or quitting stops a running analysis or loses results; nil when none is asked.
    var pendingRunInterruption: RunInterruption?
    /// The words of that question and what they were about (#576).
    var askedInterruption: AskedInterruption?

    /// The look into a file that may hold spectra, before anything is asked (`askBeforeOpening`); the next open ends it.
    @ObservationIgnored var openLook: OpenLook?
    /// The results that took a run to get, for that question (#583): each full run reports its own when it lands.
    @ObservationIgnored let unsavedWork = UnsavedWork()
    /// Closes this window without asking again, set by the window (`WindowCloseGuard`); the run guard calls it once confirmed.
    @ObservationIgnored var closeWindowWithoutAsking: (() -> Void)?
    /// Shows this window in front, out of the Dock if it is minimized; set by the window's `WindowCloseGuard`.
    @ObservationIgnored var bringWindowForward: (() -> Void)?
    /// Why the last compute step failed (`presentComputeFailure`), until the next operation begins: the agent door's
    /// `operation.error` for a step that failed after it started (mac4DSTEM#266, #323). The person reads it in the status line.
    var lastComputeFailure: String?
    /// The last export the agent door started (#514): its file, whether it is still writing, and how it ended. get_window's
    /// `operation.last_export`, so a write that fails after the call answered is never read as success.
    var agentLastExport: AgentExportOutcome?
    /// The runs the agent door started (#330): each answer names its `run_id`; get_window's `operation.last_run` says when that
    /// run finished and how, so a script never guesses from `busy` alone.
    @ObservationIgnored var agentRunSerial = 0
    @ObservationIgnored var agentFinishedRunID: Int?
    var agentLastRun: AgentRunRecord?
    /// How many times `present` was called, and the last one's words: `errorMessage` alone does not tell the same error raised twice.
    @ObservationIgnored var presentedErrorCount = 0
    @ObservationIgnored var lastPresentedError: String?
    /// `presentedErrorCount` when an agent last selected a scan position: an error since then ends its wait for the pattern.
    @ObservationIgnored var agentErrorsAtSelection = 0
    /// True while `set_virtual_detector` writes its fields: it computes one image at the end, as a run a job can wait for (#573),
    /// not one per field.
    @ObservationIgnored var agentSetsVirtualDetector = false
    /// The shape that call set and computed; the window's change handler, which comes later, skips it once.
    @ObservationIgnored var agentRanShape: VirtualShapeMode?

    private(set) var openDatasetRequest = 0
    private(set) var preprocessingExportRequest = 0

    /// The primary "Open Dataset…" gesture (⌘O, the sidebar's default
    /// button). `requestOpenDatasetWithOptions` below is always explicit —
    /// its own separate menu item/button — so `preferences.openBehaviour`
    /// only decides what THIS shared action does; it can never make the
    /// explicit "Open with Options…" action skip the configurator.
    func requestOpenDataset() {
        configureOnOpen = preferences.openBehaviour == .options
        openDatasetRequest &+= 1
    }

    /// Open the picker, then stop at L5's configurator instead of loading.
    /// Separate from `requestOpenDataset` rather than a parameter on it, so the
    /// plain path cannot acquire the configurator by accident.
    func requestOpenDatasetWithOptions() {
        configureOnOpen = true
        openDatasetRequest &+= 1
    }
    func requestPreprocessingExport() { preprocessingExportRequest &+= 1 }

    // The result-value cache moved to `resultPresentation` with the result
    // controls. The diffraction cache stays here with the CBED state.
    @ObservationIgnored private var patternValueRangeCache:
        (version: Int, log: Bool, low: Double, high: Double)?

    /// Raw intensity endpoints currently assigned to the CBED colorbar. When
    /// log display is active, transform-space clipping is inverted back to
    /// intensity so the labels remain physically interpretable.
    var patternDisplayedValueRange: (low: Double, high: Double)? {
        guard let pattern = displayedPattern else { return nil }
        let low: Double
        let high: Double
        if let c = patternValueRangeCache, c.version == patternVersion,
           c.log == logScale {
            low = c.low
            high = c.high
        } else {
            var scanLow = Double.greatestFiniteMagnitude
            var scanHigh = -Double.greatestFiniteMagnitude
            for pixel in pattern.pixels where pixel.isFinite {
                let value = logScale ? log10(1 + Double(max(pixel, 0))) : Double(pixel)
                scanLow = min(scanLow, value)
                scanHigh = max(scanHigh, value)
            }
            guard scanLow <= scanHigh else { return nil }
            low = scanLow
            high = scanHigh
            patternValueRangeCache = (patternVersion, logScale, low, high)
        }
        let span = high - low
        let clippedLow = low + span * Double(patternDisplayRangeLo)
        let clippedHigh = low + span * Double(patternDisplayRangeHi)
        if logScale {
            return (pow(10, clippedLow) - 1, pow(10, clippedHigh) - 1)
        }
        return (clippedLow, clippedHigh)
    }

    // The result normalization caches moved to `resultPresentation`; the CBED
    // cache stays here with the diffraction-pattern state.
    @ObservationIgnored private var patternNormCache: (version: Int, log: Bool, pixels: [Float])?

    /// Display-normalized pixels of `displayedPattern`, cached per patternVersion.
    func normalizedPatternPixels() -> [Float] {
        guard let pattern = displayedPattern else { return [] }
        if let c = patternNormCache, c.version == patternVersion, c.log == logScale {
            return c.pixels
        }
        let pixels = pattern.normalized(useLog: logScale)
        patternNormCache = (patternVersion, logScale, pixels)
        return pixels
    }

    var hasDataset: Bool { descriptor?.is4D == true }

    /// Narrow handoff used by the export workflow without exposing the mutable
    /// reader slot to views. The returned value is an actor and remains safe to
    /// use from the detached preprocessing task.
    func currentDataSourceForExport() -> (any FourDDataSource)? { datasetSession.reader }

    /// One load at a time: the bundled HDF5 is not thread-safe (`OneLoadGuardTests`).
    func openFile(url: URL) {
        if routesOpenToNewWindow(url, configure: false) { return }   // a spectrum-only window (v5.0 WP2)
        // Every open path funnels here (menus, toolbar, welcome, sidebar, Recents, Finder); opening would cancel an
        // in-flight sidecar save unwritten (review 2026-10-02 c4).
        if isBusy, SessionSidecarLocator.isSaveInFlight(activeOperation) {
            statusText = Self.openWaitsForSave(url); return
        }
        if askBeforeOpening(url, configure: false) { return }   // a run or its results would go (#313, #583)
        guard claimOpen() else { return }
        Task { await openFileAsync(url: url, claimed: true) }
    }

    /// The one-load guard (mac4DSTEM#303): claims this window's open now, synchronously, or refuses with the sentence when an open
    /// is already claimed or loading. Every open claims here before its first await; the open releases the claim when it returns.
    func claimOpen() -> Bool {
        if refusesSecondOpen() { return false }
        openInFlight = true
        return true
    }

    /// The guard without the claim: true, with the sentence, while an open is claimed or loading.
    func refusesSecondOpen() -> Bool {
        guard openInFlight || datasetSession.isLoading else { return false }
        statusText = "Already opening a dataset — wait for that one to finish, or cancel it."
        return true
    }

    /// Releases the claim `claimOpen` took (the open returned, whatever its outcome).
    func releaseOpenClaim() { openInFlight = false }

    /// The load specification recorded by the session sidecar for the open
    /// dataset, if any. Compared against `loadedView.specification` so a
    /// restored result computed on a different view can be labelled as such.
    var sessionLoadSpecification: LoadSpecification?

    /// Which destination the next file-importer result goes to.
    var configureOnOpen = false

    /// Skip a session sidecar for exactly one reopen of this dataset identity.
    var ignoreSessionForDatasetID: String?

    /// The dataset the analysis settings belong to, nil until the first activation (`resetAnalysisSettingsIfNewDataset`).
    /// Not `descriptor`: a cancelled open clears that while the settings of the dataset before it are still set.
    @ObservationIgnored var analysisSettingsDataset: (filePath: String, datasetPath: String)?

    /// Fitted origin maps displaced by a manual aperture-center drag, with the
    /// fit's own lineage node (a manual record can take that node's place, so
    /// Restore records the fit again from it).
    @ObservationIgnored var supersededFittedOrigin:
        (maps: OriginMaps, provenance: OriginProvenance, run: SessionLineage.Node?)?
    var canRestoreFittedOrigin = false

    /// A whole-scan product computed earlier this session and still retained,
    /// so it can be brought back to the viewer without recomputing it.
    enum ComputedProduct: String, CaseIterable, Identifiable, Sendable {
        case strain, orientation
        var id: String { rawValue }
        var displayName: String {
            switch self {
            case .strain: "Strain map"
            case .orientation: "Orientation map"
            }
        }
    }

    /// Remembered per (scan shape, origin validity mask): the mask walk is
    /// O(scan), and the real-space pane reads the overlay on every zoom or
    /// hover tick (review 2026-10-07, F1).
    let originTrimCache = OriginTrimOverlayCache()

    /// The object table's outline for the scan pane, remembered per
    /// (classification run, selected ids); the outline is O(selected pixels)
    /// and was rebuilt on every body.
    @ObservationIgnored private let highlightOutlineCache =
        LastValueCache<HighlightOutlineKey, [PrecipitateHighlight.Edge]>()
    var highlightOutlineComputeCount: Int { highlightOutlineCache.computeCount }

    private struct HighlightOutlineKey: Equatable {
        var source: UUID?
        var ids: Set<Int>
    }

    func cachedPrecipitateHighlightOutline(for selection: PrecipitateTableSelection)
        -> [PrecipitateHighlight.Edge] {
        // The cheap gates first, exactly `precipitateHighlightOutline`'s: a
        // stale selection, another window's run or another picture is empty
        // and never reaches the cache.
        guard displayedProduct?.kind == "precipitate_objects",
              let source = precipitateClassification.sourceID, selection.sourceID == source,
              !selection.objectIDs.isEmpty else { return [] }
        return highlightOutlineCache.value(
            for: HighlightOutlineKey(source: source, ids: selection.objectIDs)
        ) { precipitateHighlightOutline(for: selection) }
    }
}
