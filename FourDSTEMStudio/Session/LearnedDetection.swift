//
//  LearnedDetection.swift
//  Role: this file's seam (the archived notes,
//        the archived notes §7) — the one owner
//        of the learned-vs-classical detector option, the learned pick
//        threshold, the probe image the learned path needs, the loaded
//        `LearnedDiskDetector`, and the two runs a disagreement map
//        compares. Held by AppState with no forwarding properties; views
//        read `learnedDetection.…`. Uses Core ML, not the Core AI runtime
//        an earlier branch used — no availability gate.
//
//  What deliberately does NOT live here: the disk-detection run itself
//  (`AppState.runDiskDetection`, which reads `detectorClass`/`threshold`/
//  `probeReference` and writes back through `record`), and the probe kernel
//  image generation (`AppState.generateProbeKernel` and its two siblings,
//  which populate `probeReference` alongside `AppState.probeKernel`).
//
//  The ACTIVE MODEL (C4b, ADR 048): one per app, owned here — the bundled
//  package unless `selectModel` names a fine-tuned one. This layer knows a
//  model only by its package URL, origin and parent hash (no training types);
//  the trained-model store lives in the app layer and is reached through
//  `modelLookup`, so a recorded hash can be found on this Mac before a replay
//  refuses.
//

import Foundation
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
#endif
import Observation

@Observable
@MainActor
package final class LearnedDetectionSession {

    // Explicit so the default initializer is `package` (synthesized ones are internal).
    package nonisolated init() {}

    /// Which detector runs a full-scan pass. Classical stays the default.
    package var detectorClass: DetectorClass = .classical

    /// The learned pick threshold on the heatmap (py4DSTEM-adjacent knob,
    /// not a physical unit).
    package var threshold: Float = LearnedDiskDetector.defaultThreshold

    /// The full-size probe image the learned path crops from — set whenever
    /// ANY probe kernel is generated (synthetic, measured, or file), so the
    /// learned option is ready the moment a kernel exists, without a second
    /// "prepare the learned detector" step for the probe alone.
    package struct ProbeReference: Sendable {
        package let pattern: DiffractionPattern
        package let centreX: Float
        package let centreY: Float
        package let radius: Float
        package let source: ProbeKernelSource

        package init(
            pattern: DiffractionPattern, centreX: Float, centreY: Float,
            radius: Float, source: ProbeKernelSource
        ) {
            self.pattern = pattern
            self.centreX = centreX
            self.centreY = centreY
            self.radius = radius
            self.source = source
        }
    }
    package var probeReference: ProbeReference?

    /// The two full-scan runs a disagreement map compares. Set by `record`
    /// after a successful `runDiskDetection`; cleared on dataset activation.
    package private(set) var lastClassical: BraggVectors?
    package private(set) var lastLearned: BraggVectors?

    /// True while the learned asset is loading (`prepare` below). Distinct
    /// from the disk-detection run's own cancellable-operation state:
    /// loading the asset happens BEFORE that operation begins.
    package private(set) var preparing = false
    /// The load in flight per package: a second `prepare` of the same package awaits it instead of loading again, and `preparing`
    /// stays true until the last one ends (mac4DSTEM#303: two callers each loaded, and the first one's end cleared the flag).
    @ObservationIgnored private var loadsInFlight: [URL: Task<LearnedDiskDetector, Error>] = [:]
    /// How a package is loaded (asset, its compiled copy): CoreML's load in the app; tests hand in a fake that counts and waits.
    @ObservationIgnored package var loadDetector: @Sendable (URL, URL?) async throws -> LearnedDiskDetector = { asset, compiled in
        try await LearnedDiskDetector.load(assetURL: asset, compiledURL: compiled)
    }

    /// Set once the asset has loaded successfully — the identity provenance
    /// wants (`learned_model_sha256`) and the Disk detection section's
    /// "Model" row.
    package private(set) var assetSHA256: String?

    /// Why the learned option cannot run here: no bundled asset, a load
    /// failure. Cleared on a successful `prepare`.
    package private(set) var unavailableReason: String?

    /// A model other than the bundled one: where its package is, where it came from and which
    /// model it was fine-tuned from. Sendable plain data — the store's record stays in the app layer.
    package struct ActiveModel: Equatable, Sendable {
        package static let originBundled = "bundled"
        package nonisolated static let originFineTuned = "fine-tuned"

        package var packageURL: URL
        /// A compiled copy of `packageURL` (the store's), loaded instead of recompiling; nil compiles.
        package var compiledURL: URL?
        package var origin: String
        /// The bundled package's tree hash for a fine-tuned model (D4: always the parent).
        package var parentSHA256: String?
        /// The model's own tree hash, when it is known before loading (a stored model's is).
        package var sha256: String?

        package init(packageURL: URL, compiledURL: URL? = nil, origin: String = ActiveModel.originFineTuned,
                     parentSHA256: String? = nil, sha256: String? = nil) {
            self.packageURL = packageURL; self.compiledURL = compiledURL; self.origin = origin
            self.parentSHA256 = parentSHA256; self.sha256 = sha256
        }
    }

    /// The model every detection runs, app-wide; nil is the bundled one.
    package private(set) var activeModel: ActiveModel?

    /// Finds a stored model by its tree hash (full, or a prefix of at least 8 digits) — set by the app
    /// layer, which owns the trained-model store. Nil in a session that has no store.
    @ObservationIgnored package var modelLookup: ((String) -> ActiveModel?)?

    /// Called whenever the active model changes (a picker choice, a training adoption, or a replay that
    /// switched to the model a recipe ran on), so the choice is persisted whichever way it was made.
    @ObservationIgnored package var onModelChange: ((ActiveModel?) -> Void)?

    /// Called by `clear()`: the app layer drops what belongs to the dataset (a pending fine-tuning review).
    @ObservationIgnored package var onDatasetCleared: (() -> Void)?

    /// The bundled package's tree hash, read once from its files (about 0.6 MB) and kept: the same number a
    /// load computes (`LearnedDiskDetector.sha256(ofAsset:)`), known without loading. Nil when this build has
    /// no bundled model or its files cannot be read.
    package static var bundledAssetSHA256: String? {
        if let cached = bundledAssetSHA256Cache { return cached }
        let sha = LearnedDiskDetector.bundledAssetURL().flatMap { try? LearnedDiskDetector.sha256(ofAsset: $0) }
        bundledAssetSHA256Cache = .some(sha)
        return sha
    }
    private static var bundledAssetSHA256Cache: String??

    /// "bundled" or "fine-tuned": what `learned_model_origin` records.
    package var modelOrigin: String { activeModel?.origin ?? ActiveModel.originBundled }

    /// The active model's package: the selected one, else the bundled asset (nil when this build has none).
    package var resolvedAssetURL: URL? { activeModel?.packageURL ?? LearnedDiskDetector.bundledAssetURL() }

    /// Makes `model` (nil: the bundled one) the active model. The loaded detector and its identity are
    /// dropped — the next `prepare` loads the new package — and the compared full-scan runs stay as recorded.
    package func selectModel(_ model: ActiveModel?) {
        guard model != activeModel else { return }
        activeModel = model
        detector = nil
        assetSHA256 = model?.sha256
        unavailableReason = nil
        onModelChange?(model)
    }

    /// The loaded detector, held once and reused — loading it is slow
    /// (~1.3 s, measured) and must never happen inside a run's own
    /// cancellable operation.
    @ObservationIgnored private var detector: LearnedDiskDetector?

    /// Record a completed full-scan result under the class that produced it.
    package func record(_ vectors: BraggVectors, as detectorClass: DetectorClass) {
        switch detectorClass {
        case .classical: lastClassical = vectors
        case .learned: lastLearned = vectors
        }
    }

    /// Dataset activation: the two compared runs and the probe reference die
    /// with the dataset (the probe reference mirrors `AppState.probeKernel`'s
    /// own lifecycle — a stale probe from a different detector grid is not
    /// just outdated, it is the wrong shape). The loaded detector survives: it
    /// is app-wide. The option and the threshold are `resetSettingsForNewDataset`'s.
    package func clear() {
        lastClassical = nil
        lastLearned = nil
        probeReference = nil
        onDatasetCleared?()
    }

    /// Another dataset opened (#538): the detector option and its threshold back to their defaults. Restored disks set both
    /// from their session, so kept they would run the previous session's detector here. The active model stays (app-wide).
    package func resetSettingsForNewDataset() {
        detectorClass = .classical
        threshold = LearnedDiskDetector.defaultThreshold
    }

    /// Both runs are on the same (freshly cleared) dataset because `clear()`
    /// resets both together — a disagreement map never compares runs from
    /// two different datasets.
    package var canCompare: Bool { lastClassical != nil && lastLearned != nil }

    /// Draws a unit disk at `centre` on a `qy` × `qx` field: 1 inside the
    /// radius, 0 outside. The full-size probe IMAGE the learned path needs
    /// when the kernel generator has no measured pattern to draw one from
    /// (the synthetic generator) — moved here so `AppState` gets one line.
    package static func syntheticProbe(
        qy: Int, qx: Int, centre: (x: Float, y: Float), radius: Float
    ) -> DiffractionPattern {
        var pixels = [Float](repeating: 0, count: qy * qx)
        for y in 0..<qy {
            let dy = Float(y) - centre.y
            for x in 0..<qx {
                let dx = Float(x) - centre.x
                pixels[y * qx + x] = (dx * dx + dy * dy <= radius * radius) ? 1 : 0
            }
        }
        return DiffractionPattern(qy: qy, qx: qx, pixels: pixels)
    }

    /// Load the learned asset once and cache it; later calls return the
    /// cached instance. Slow the first time — never called inside the
    /// disk-detection run's own cancellable operation, which is why
    /// `prepareForRun` runs it BEFORE `AppState.runDiskDetection` calls
    /// `beginCancellableOperation`.
    package func prepare(assetURL: URL) async throws -> LearnedDiskDetector {
        if let cached = detector, cached.assetURL == assetURL { return cached }
        if let inFlight = loadsInFlight[assetURL] { return try await inFlight.value }
        // Provenance and the compiled copy belong to the model being loaded: read now, before the load's task starts (the
        // active model may change before it does, or while it loads).
        let origin = modelOrigin, parent = activeModel?.parentSHA256
        let precompiled = activeModel?.packageURL == assetURL ? activeModel?.compiledURL : nil
        let load = Task { try await self.load(assetURL: assetURL, origin: origin, parent: parent, precompiled: precompiled) }
        loadsInFlight[assetURL] = load
        preparing = true
        defer {
            loadsInFlight[assetURL] = nil
            preparing = !loadsInFlight.isEmpty
        }
        return try await load.value
    }

    /// One load of the package at `assetURL` (`prepare` makes it single-flight).
    private func load(assetURL: URL, origin: String, parent: String?, precompiled: URL?) async throws -> LearnedDiskDetector {
        do {
            // A stored model's compiled copy is used when it loads; otherwise (a copy from another OS, say) compile.
            let loaded: LearnedDiskDetector
            if let precompiled, let fast = try? await loadDetector(assetURL, precompiled) {
                loaded = fast
            } else {
                loaded = try await loadDetector(assetURL, nil)
            }
            loaded.origin = origin
            loaded.parentSHA256 = parent
            // CR4: a load whose package is no longer the active one (a model picked and replaced while it
            // loaded) is handed to its caller but never becomes the session's detector or identity.
            guard resolvedAssetURL == assetURL else { return loaded }
            detector = loaded
            assetSHA256 = loaded.assetSHA256
            unavailableReason = nil
            return loaded
        } catch {
            unavailableReason = sessionErrorDetail(error)
            throw error
        }
    }

    /// `Result`'s `Failure` must conform to `Error`, which a bare `String`
    /// does not — this is `prepareForRun`'s outcome, shaped the same way
    /// (`.success(LearnedDiskDetector)` / `.failure(String reason)`) so call
    /// sites read identically to a `Result` without wrapping the reason.
    package enum PrepareOutcome {
        case success(LearnedDiskDetector)
        case failure(String)
    }

    /// The guards `runDiskDetection` needs before it may run the learned
    /// class: a probe reference (from a generated kernel), a bundled asset,
    /// and a successful load. Returns the failure reason on any miss, rather
    /// than substituting classical.
    package func prepareForRun() async -> PrepareOutcome {
        guard probeReference != nil else {
            return .failure("Generate a probe kernel first — the learned detector needs the probe image")
        }
        guard let assetURL = resolvedAssetURL else {
            return .failure("The learned detector's model is not in this build")
        }
        do {
            return .success(try await prepare(assetURL: assetURL))
        } catch {
            return .failure("The learned detector could not be prepared: \(sessionErrorDetail(error))")
        }
    }

    /// The learned candidates for the currently displayed pattern, or nil
    /// when the caller should fall back to the classical rings: detector
    /// class is not `.learned`, no probe reference yet, or the asset is not
    /// preparable here.
    package func livePeaks(pattern: DiffractionPattern, params: DiskDetectionParams) async -> [BraggPeak]? {
        guard detectorClass == .learned, let ref = probeReference,
              let assetURL = resolvedAssetURL,
              let learned = try? await prepare(assetURL: assetURL) else { return nil }
        let currentThreshold = threshold
        // `detect` is `@concurrent`: off the main actor by its own declaration.
        return await learned.detect(
            pattern: pattern, probe: ref.pattern,
            probeCentre: (x: ref.centreX, y: ref.centreY), probeRadius: ref.radius,
            kernelSource: ref.source, params: params, threshold: currentThreshold
        )
    }

    /// The provenance `runDiskDetection` merges into its recorded replay
    /// step: `detector_class` always, plus the learned identity when this
    /// run used it.
    /// `used` is the threshold the run USED (captured before it started): the live
    /// `threshold` may have been edited during a long Detect All (review row 27). Nil
    /// (a non-run caller: the current settings) reads the live value.
    /// `model` (CR4): the detector the run actually used; its own hash, origin and parent are recorded,
    /// not whatever the session holds when the step is written.
    package func replayParameters(for detectorClass: DetectorClass, threshold used: Float? = nil,
                                  model: LearnedDiskDetector? = nil) -> [String: String] {
        var params = ["detector_class": detectorClass.provenanceID]
        if detectorClass == .learned {
            params["learned_threshold"] = String(used ?? threshold)
            // Before any model has loaded, the bundled one's identity is read from its files (as a stored model's
            // comes from its record), so a signature asked then does not read learned disks stale on an empty hash.
            params["learned_model_sha256"] = model?.assetSHA256 ?? assetSHA256
                ?? (activeModel == nil ? Self.bundledAssetSHA256 : nil) ?? ""
            // Only a fine-tuned model adds keys: with the bundled model the
            // signature stays byte-identical to the one every session before
            // 2026-09-30 recorded, so those disks do not turn stale.
            let origin = model?.origin ?? modelOrigin
            if origin != ActiveModel.originBundled {
                params["learned_model_origin"] = origin
                if let parent = model != nil ? model?.parentSHA256 : activeModel?.parentSHA256 { params["learned_model_parent_sha256"] = parent }
            }
        }
        return params
    }

    /// Apply a recorded disk-detection step's detector class (and, for
    /// `.learned`, its threshold), then confirm this build's model matches
    /// the one it ran against. Returns the refusal reason, or nil to
    /// proceed — the probe reference is not required here: it is created
    /// when `runDiskDetection` auto-generates the kernel, which happens
    /// after this check.
    package func replayRefusal(for recorded: ReplayStepPlan.DiskDetectorReplay) async -> String? {
        guard recorded.detectorClass == .learned else { detectorClass = .classical; return nil }
        // The class and threshold are applied only once the replay may proceed:
        // a refused learned step must not leave the picker switched to Neural
        // net at the recorded threshold (Gate B reviewed).
        guard LearnedDiskDetector.bundledAssetURL() != nil else {
            return "the neural-net model is not in this build — choose Classical under Detector in Disk detection, then run detection by hand"
        }
        // The recorded model is the active one, the bundled one, or a stored fine-tuned one (found by its
        // hash). A switch to it is undone if the replay is then refused, like the class and threshold.
        let previous = activeModel
        do {
            _ = try await prepare(assetURL: resolvedAssetURL!)
        } catch {
            return unavailableReason ?? sessionErrorDetail(error)
        }
        if assetSHA256 != recorded.learnedModelSHA256 {
            let want = recorded.learnedModelSHA256 ?? ""
            let bundledMatches = activeModel != nil && LearnedDiskDetector.bundledAssetURL().flatMap {
                try? LearnedDiskDetector.sha256(ofAsset: $0)
            } == want
            let stored = want.isEmpty ? nil : modelLookup?(want)
            guard bundledMatches || stored != nil else {
                let have = String((assetSHA256 ?? "").prefix(8))
                return "it detected disks with the neural net at model \(String(want.prefix(8)))…, which is not on this Mac (the active model is \(have)…) — run detection by hand"
            }
            selectModel(bundledMatches ? nil : stored)
            do {
                _ = try await prepare(assetURL: resolvedAssetURL!)
            } catch {
                let reason = unavailableReason ?? sessionErrorDetail(error)
                selectModel(previous)
                return reason
            }
            guard assetSHA256 == recorded.learnedModelSHA256 else {
                selectModel(previous)
                return "the stored model no longer matches the recorded hash \(String(want.prefix(8)))… — run detection by hand"
            }
        }
        detectorClass = .learned
        if let recordedThreshold = recorded.learnedThreshold { threshold = recordedThreshold }
        return nil
    }
}
