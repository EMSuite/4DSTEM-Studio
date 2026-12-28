//
//  AppState+DiskDetection.swift
//  Role: the disk-detection orchestration — probe-kernel generation, the
//        live overlay, the full-scan run, the Bragg vector map, the
//        classical/neural-net disagreement map, and the one calibrated-
//        Bragg-vectors derivation strain/ACOM/the Bragg map all share.
//        Placement only (seam 3, the archived notes); no
//        logic differs from AppState's own.
//
//  `diskParams` lives on `Session/DiskDetectionProduct.swift`, read here as
//  `diskDetection.diskParams`. Everything else this file touches
//  (`probeKernel`, `currentPeaks`, `currentDiskDiagnostics`,
//  `resultPresentation.braggVectors`, `resultPresentation.braggPeakCount`,
//  `completedDiskSummary`, `liveDetectionRequest`) stays on AppState under
//  its pre-seam name; three of those widen from `private(set)` to `var`, and
//  `liveDetectionRequest`/`Self.makeReader` widen from `private` to
//  `internal`, so this extension can set them (4 widenings for this seam).
//  `liveDetectionInFlight`/`liveDetectionPending` live on `diskDetection`
//  instead — an extension cannot declare stored properties.
//

import ShellLayout
import Foundation
import ShellMetal
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    // MARK: - Disk detection

    /// Test seam (review lane E, c2): awaited by each probe-kernel generator after its last await and before
    /// its epoch check, so a test can open "another dataset" (advance the epoch) mid-build. Nil in production.
    static var probeKernelBeforeLanding: (@MainActor () async -> Void)?

    /// Runs origin calibration if the radius is unknown; nil on failure.
    /// Shared by the two generators below that need a calibrated radius.
    private func ensureProbeRadius() async -> Float? {
        guard calibrationSession.calibration.probeRadius == nil else { return calibrationSession.calibration.probeRadius }
        // An origin that is there stays, set by hand (#364, as #348: a calibration changes only when asked) or from the file or a
        // session (#610). Calibrate Origin would fit and replace it, so the radius is measured alone, as py4DSTEM's
        // `get_probe_size` on the mean pattern.
        if calibrationSession.calibration.hasOrigin {
            if meanPattern == nil {
                await computeDPStatistics()
                if statusText == Self.statisticsCancelledStatus { return nil }
            }
            guard let mean = meanPattern,
                  OriginCalibration.comparableBrightDiskCount(dp: mean.pixels, qy: mean.qy, qx: mean.qx) <= 1,
                  let size = OriginCalibration.probeSize(dp: mean.pixels, qy: mean.qy, qx: mean.qx),
                  size.r.isFinite, size.r > 0 else {
                statusText = "Build Kernel needs a probe radius. Type one in Prepare, or run Calibrate Origin "
                    + "(it replaces the origin you have)."
                return nil
            }
            calibrationSession.calibration.probeRadius = size.r
            calibrationSession.provenance.probe = .measuredInApp
            refreshDiskDefaultsForMeasuredProbe()
            return size.r
        }
        await calibrateOrigin()
        return calibrationSession.calibration.probeRadius
    }

    /// The user's click on the ring-shaped-probe hint (`ProbeRingHint`): the
    /// probe radius becomes `radius`, recorded as a manual value like any
    /// other, and a synthetic kernel already built is rebuilt at it. The
    /// learned path takes its radius from that kernel's reference. Nothing
    /// calls this but the click; no default moves.
    func useProbeRadius(_ radius: Float) async {
        guard applyProbeRadius(radius) == nil else { return }
        if probeKernel?.source == .synthetic { await generateProbeKernel() }
    }

    /// `useProbeRadius`'s instant part: the radius and the disk settings that follow it, without the kernel rebuild; the
    /// refusal in words (also shown), or nil once taken. The agent door answers with what it changed (#515).
    @discardableResult
    func applyProbeRadius(_ radius: Float) -> String? {
        guard radius.isFinite, radius > 0 else { return "The probe radius is a positive number of pixels." }
        if let descriptor, let refusal = Self.probeRadiusRefusal(radius: radius, qy: descriptor.qy, qx: descriptor.qx) {
            presentComputeFailure(SimpleError(refusal))
            return refusal
        }
        calibrationSession.calibration.probeRadius = radius
        calibrationSession.provenance.probe = .manual
        refreshDiskDefaultsForMeasuredProbe()
        return nil
    }

    /// Why a probe radius is not taken, or nil. A Bragg disk wider than half the pattern leaves no room for a second one:
    /// a radius above a quarter of the detector's smaller side is a slip (22,84 typed over 2,84 on a 128 px detector built
    /// a kernel without a word), not a probe.
    nonisolated static func probeRadiusRefusal(radius: Float, qy: Int, qx: Int, locale: Locale = .autoupdatingCurrent) -> String? {
        let side = min(qy, qx)
        guard side > 0, radius > Float(side) / 4 else { return nil }
        let typed = CalibrationUnitConversion.displayNumber(Double(radius), digits: 4, locale: locale)
        let limit = CalibrationUnitConversion.displayNumber(Double(side) / 4, digits: 4, locale: locale)
        return "A probe radius of \(typed) px is not taken: on a \(side) px detector a disk is at most \(limit) px in radius (a quarter of the pattern)."
    }

    /// An instant step (no operation, no spinner) names itself as the Run tab's "Last run" (owner card S5, 2026-10-02).
    func recordInstantRun(_ name: String, since began: ContinuousClock.Instant) {
        let d = began.duration(to: .now).components
        operationCenter.recordInstant(name: name, elapsed: Double(d.seconds) + Double(d.attoseconds) * 1e-18)
    }

    static let originCancelledStatus = "Origin calibration cancelled"
    static let statisticsCancelledStatus = "DP statistics cancelled"
    static let vacuumCancelledStatus = "Vacuum probe kernel cancelled; nothing changed"

    /// Says why no kernel was built and gives it as the outcome.
    private func kernelFailure(_ reason: String) -> AnalysisRunOutcome {
        presentComputeFailure(SimpleError(reason))
        return .failed(reason)
    }

    /// `ensureProbeRadius` gave no radius. mac4DSTEM#203: with several disks as bright as the beam none can be measured, and the
    /// origin run's note is replaced by the next analysis' status, so it is said again where the user is now.
    private func probeRadiusMissing(epoch: Int) -> AnalysisRunOutcome {
        guard epoch == datasetSession.epoch else { return .cancelled }
        if statusText == Self.originCancelledStatus || statusText == Self.statisticsCancelledStatus { return .cancelled }
        if let mean = meanPattern {
            let count = OriginCalibration.comparableBrightDiskCount(dp: mean.pixels, qy: mean.qy, qx: mean.qx)
            if count > 1 {
                statusText = OriginCalibration.severalBrightDisksNote(count: count)
                return .failed(statusText)
            }
        }
        return .failed("The probe radius could not be measured. Type it in Prepare or Bragg Disks.")
    }

    /// Build the synthetic probe kernel from the calibrated probe radius,
    /// running origin calibration first if needed. The outcome says why there is none (#573): an agent's job must not go on
    /// with the kernel before it.
    @discardableResult
    func generateProbeKernel() async -> AnalysisRunOutcome {
        guard let descriptor else { return .failed("No dataset is loaded") }
        // Lane E (c2): taken with the descriptor; the await below can outlive this dataset.
        let epoch = datasetSession.epoch
        guard let radius = await ensureProbeRadius() else { return probeRadiusMissing(epoch: epoch) }
        await Self.probeKernelBeforeLanding?()
        guard epoch == datasetSession.epoch else { return .cancelled }
        let began = ContinuousClock.now

        // A typed radius only: a measured one (a convergent beam's large disk) is the data's, whatever its size.
        if calibrationSession.provenance.probe == .manual,
           let refusal = Self.probeRadiusRefusal(radius: radius, qy: descriptor.qy, qx: descriptor.qx) {
            presentComputeFailure(SimpleError(refusal))
            return .failed(refusal)
        }
        guard let kernel = ProbeKernel.synthetic(radius: radius, qy: descriptor.qy, qx: descriptor.qx) else {
            return kernelFailure("Could not build a probe kernel (radius \(radius) px).")
        }
        probeKernel = kernel
        // The learned path needs the full probe IMAGE; draw one (no measured pattern here).
        let origin = beamPositionGuess(descriptor: descriptor)
        learnedDetection.probeReference = .init(
            pattern: LearnedDetectionSession.syntheticProbe(qy: descriptor.qy, qx: descriptor.qx, centre: (x: origin.x, y: origin.y), radius: radius),
            centreX: origin.x, centreY: origin.y, radius: radius, source: .synthetic)
        recordInstantRun("Probe kernel", since: began)
        statusText = "Probe kernel ✓  r = \(Num.fixed(Double(radius), 1)) px, "
            + "trench \(Num.fixed(Double(kernel.trenchRadii.inner), 0))–\(Num.fixed(Double(kernel.trenchRadii.outer), 0)) px"
        await detectCurrentPattern()
        return .published
    }

    /// Build a measured kernel from the CBED currently displayed. With a
    /// rectangle/circle real-space ROI this is its summed vacuum pattern;
    /// normalization makes sum versus mean immaterial.
    @discardableResult
    func generateMeasuredProbeKernel(mode: ProbeKernelMode = .sigmoidTrench) async -> AnalysisRunOutcome {
        guard let d = descriptor, let pattern = displayedPattern else { return .failed("No pattern is on screen") }
        let epoch = datasetSession.epoch   // lane E (c2): with the descriptor and pattern
        guard let radius = await ensureProbeRadius() else { return probeRadiusMissing(epoch: epoch) }
        await Self.probeKernelBeforeLanding?()
        guard epoch == datasetSession.epoch else { return .cancelled }
        let began = ContinuousClock.now
        let origin = beamPositionGuess(descriptor: d)
        guard let kernel = ProbeKernel.measured(
            pattern: pattern, originX: origin.x, originY: origin.y, radius: radius, mode: mode
        ) else {
            return kernelFailure("The current CBED/ROI did not contain a usable measured probe.")
        }
        probeKernel = kernel
        learnedDetection.probeReference = .init(pattern: pattern, centreX: origin.x, centreY: origin.y, radius: radius, source: .measured)
        recordInstantRun("Probe kernel", since: began)
        statusText = "Measured probe kernel ✓  r = \(Num.fixed(Double(radius), 1)) px from current CBED/ROI, "
            + mode.rawValue.lowercased()
        await detectCurrentPattern()
        return .published
    }

    /// Build the kernel from a probe image the FILE carries (py4DSTEM's
    /// `probe` / `probe_template`), the way the bullseye tutorial does. The
    /// probe's own centre and radius come from the probe-size estimator on
    /// that image, as `get_probe_kernel_flat` does with `origin=None`. The
    /// first candidate on the detector grid is used; the status names it.
    @discardableResult
    func generateFileProbeKernel(mode: ProbeKernelMode = .flat) async -> AnalysisRunOutcome {
        guard let descriptor, let reader = datasetSession.reader else { return .failed("No dataset is loaded") }
        let epoch = datasetSession.epoch   // lane E (c2): with the descriptor and reader
        let candidates: [ProbeCandidate]
        let began = ContinuousClock.now
        do {
            candidates = try await reader.probeCandidates(detectorQY: descriptor.qy, detectorQX: descriptor.qx)
        } catch {
            presentComputeFailure(error)
            return .failed(Self.errorDetail(error))
        }
        guard let candidate = candidates.first else {
            return kernelFailure("This file carries no probe image on the \(descriptor.qx) × \(descriptor.qy) detector grid — use a vacuum CBED / ROI instead.")
        }
        let pattern: DiffractionPattern
        do {
            pattern = DiffractionPattern(qy: candidate.qy, qx: candidate.qx, pixels: try await reader.readProbe(candidate))
        } catch {
            presentComputeFailure(error)
            return .failed(Self.errorDetail(error))
        }
        guard let size = OriginCalibration.probeSize(dp: pattern.pixels, qy: pattern.qy, qx: pattern.qx) else {
            return kernelFailure("The probe image at \(candidate.path) has no measurable disk.")
        }
        guard let kernel = ProbeKernel.measured(
            pattern: pattern, originX: size.x0, originY: size.y0, radius: size.r,
            mode: mode, source: .fileProbe, probePath: candidate.path
        ) else {
            return kernelFailure("The probe image at \(candidate.path) did not yield a usable kernel.")
        }
        await Self.probeKernelBeforeLanding?()
        guard epoch == datasetSession.epoch else { return .cancelled }   // built from another dataset's file
        probeKernel = kernel
        learnedDetection.probeReference = .init(pattern: pattern, centreX: size.x0, centreY: size.y0, radius: size.r, source: .fileProbe)
        recordInstantRun("Probe kernel", since: began)
        let others = candidates.count > 1 ? " (\(candidates.count - 1) more in the file)" : ""
        statusText = "File probe kernel ✓  r = \(Num.fixed(Double(size.r), 1)) px, "
            + "\(mode.rawValue.lowercased()), from \(candidate.path)\(others)"
        await detectCurrentPattern()
        return .published
    }

    /// Build the kernel from a SEPARATE vacuum scan file — the fix for a sample
    /// with no vacuum region in frame (the MgO disk-radius finding). The vacuum
    /// scan's mean pattern is the probe; `OriginCalibration.vacuumProbeKernel`
    /// refuses if its detector differs from the loaded dataset's.
    func generateVacuumProbeKernel(fromScan url: URL, mode: ProbeKernelMode = .flat) async {
        guard let descriptor else { return }
        // Lane E (c2): the vacuum read is long; a kernel checked against THIS descriptor must never land on the next dataset.
        let epoch = datasetSession.epoch
        let cancellation = beginCancellableOperation("Vacuum probe kernel", status: "Reading \(url.lastPathComponent)…")
        defer { finishCancellableOperation(cancellation) }
        let progress: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { @MainActor [weak self] in
                self?.updateCancellableOperation(cancellation, progress: fraction, status: "Reading the vacuum scan…")
            }
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            try await CompanionFolderAccess.grantFolderIfNeeded(for: url)   // companions of other names need the folder (#120)
            let reader = try await Self.makeReader(for: url)
            let vacuumDescriptor = try await reader.discoverPrimaryDataset()
            let vacuumData = FourDArray(reader: reader, descriptor: vacuumDescriptor)
            let result = try await OriginCalibration.vacuumProbeKernel(
                vacuum: vacuumData, vacuumDescriptor: vacuumDescriptor,
                targetDescriptor: descriptor, mode: mode, probePath: url.lastPathComponent,
                cancellation: cancellation, progress: progress
            )
            await Self.probeKernelBeforeLanding?()
            guard epoch == datasetSession.epoch else { return }
            guard !cancellation.isCancelled else {
                statusText = Self.vacuumCancelledStatus
                return
            }
            probeKernel = result.kernel
            let pattern = DiffractionPattern(qy: vacuumDescriptor.qy, qx: vacuumDescriptor.qx,
                                             pixels: result.meanDP)
            learnedDetection.probeReference = .init(
                pattern: pattern, centreX: result.centreX, centreY: result.centreY,
                radius: result.radius, source: .vacuumScan)
            statusText = "Vacuum probe kernel ✓  r = \(Num.fixed(Double(result.radius), 1)) px "
                + "from \(url.lastPathComponent), \(mode.rawValue.lowercased())"
            await detectCurrentPattern()
        } catch {
            guard epoch == datasetSession.epoch else { return }
            if cancellation.isCancelled { statusText = Self.vacuumCancelledStatus } else { presentComputeFailure(error) }
        }
    }

    /// Live overlay: detect disks in the currently displayed pattern only.
    /// Same coalescing contract as the live virtual-detector drag: at most one
    /// detection in flight; parameter changes during a slider drag mark work
    /// pending instead of piling up detached detections that only get
    /// discarded by the request counter after running to completion. The two
    /// flags live on `diskDetection` (an extension cannot hold stored state).
    func detectCurrentPattern() async {
        if diskDetection.liveDetectionInFlight {
            diskDetection.liveDetectionPending = true
            return
        }
        diskDetection.liveDetectionInFlight = true
        let scan = currentPatternScan
        await performLiveDetection()
        diskDetection.liveDetectionInFlight = false
        if diskDetection.liveDetectionPending {
            diskDetection.liveDetectionPending = false
            detectedPatternScan = nil   // not ready until the re-run lands (#330)
            Task { await detectCurrentPattern() }
        } else {
            detectedPatternScan = scan
        }
    }

    /// One live-detection pass over the latest displayed pattern/parameters.
    private func performLiveDetection() async {
        liveDetectionRequest &+= 1
        let request = liveDetectionRequest
        guard navigation.analysisMode == .disks, let kernel = probeKernel,
              let pattern = displayedPattern else {
            if !currentPeaks.isEmpty { currentPeaks = [] }
            currentDiskDiagnostics = nil
            return
        }
        // Lane E (c2): a kernel built for another detector grid never reaches DiskDetector, whose
        // `precondition(pattern.count == qy * qx)` would trap — no peaks instead.
        guard kernel.qx == pattern.qx, kernel.qy == pattern.qy else {
            currentPeaks = []
            currentDiskDiagnostics = nil
            return
        }
        let params = diskDetection.diskParams
        let context = DiskDetectionContext(
            qy: pattern.qy, qx: pattern.qx, probeRadius: kernel.probeRadius
        )
        guard !params.validationIssues(in: context).contains(where: {
            $0.severity == .error
        }) else {
            currentPeaks = []
            currentDiskDiagnostics = nil
            return
        }
        let epoch = datasetSession.epoch
        // Detector-picker overlay: the net's own candidates are the rings (no classical funnel).
        if let peaks = await learnedDetection.livePeaks(pattern: pattern, params: params) {
            guard epoch == datasetSession.epoch, request == liveDetectionRequest,
                  navigation.analysisMode == .disks else { return }
            currentPeaks = peaks; currentDiskDiagnostics = nil
            return
        }
        let result = await Task.detached(priority: .userInitiated) {
            () -> DiskDetectionPatternResult? in
            guard let detector = DiskDetector(kernel: kernel) else { return nil }
            return detector.detectWithDiagnostics(
                pattern: pattern.pixels, params: params
            )
        }.value
        guard epoch == datasetSession.epoch,
              request == liveDetectionRequest,
              navigation.analysisMode == .disks else { return }
        currentPeaks = result?.peaks ?? []
        currentDiskDiagnostics = result?.diagnostics
    }

    /// Full-scan detection → BraggVectors + Bragg vector map.
    /// Returns the typed run verdict — see `runVirtualDetector`'s note.
    @discardableResult
    func runDiskDetection(replaying: Bool = false) async -> AnalysisRunOutcome {
        guard let fourD = datasetSession.fourD, let descriptor else { return .failed("No dataset is loaded") }
        let signpost = Signposts.begin("disks.all"); defer { Signposts.end(signpost) }
        // CR4: the epoch is taken BEFORE any await, with the cube and descriptor above; every await below
        // re-checks it, so a dataset opened meanwhile cannot be detected as the old cube or published as the new.
        let epoch = datasetSession.epoch
        let built = probeKernel == nil ? await generateProbeKernel() : .published
        guard epoch == datasetSession.epoch else { return .failed("The dataset changed during the run") }
        guard let kernel = probeKernel else {
            return built == .published ? .failed("No probe kernel could be generated") : built
        }
        // Lane E (c2): the same trap as the live overlay, for the whole scan.
        guard kernel.qx == descriptor.qx, kernel.qy == descriptor.qy else {
            let reason = "The probe kernel was built for a \(kernel.qx) × \(kernel.qy) detector, not this dataset's \(descriptor.qx) × \(descriptor.qy) — rebuild it"
            presentComputeFailure(SimpleError(reason))
            return .failed(reason)
        }

        let params = diskDetection.diskParams
        let context = DiskDetectionContext(
            qy: descriptor.qy, qx: descriptor.qx, probeRadius: kernel.probeRadius
        )
        let errors = params.validationIssues(in: context).filter {
            $0.severity == .error
        }
        guard errors.isEmpty else {
            let reason = "Disk-detection settings are invalid: "
                + errors.map(\.message).joined(separator: " ")
            presentComputeFailure(SimpleError(reason))
            return .failed(reason)
        }

        // Prepare the learned asset (first use only) before the cancellable operation begins.
        let detectorClass = learnedDetection.detectorClass
        let statusPrefix = detectorClass == .learned ? "Detecting Bragg disks (neural net)…" : "Detecting Bragg disks…"
        var preparedLearned: LearnedDiskDetector?
        if detectorClass == .learned {
            statusText = "Preparing the neural-net detector…"
            switch await learnedDetection.prepareForRun() {
            case .failure(let reason): presentComputeFailure(SimpleError(reason)); return .failed(reason)
            case .success(let loaded): preparedLearned = loaded
            }
            guard epoch == datasetSession.epoch else { return .failed("The dataset changed during the run") }
        }

        let cancellation = beginCancellableOperation(
            "Disk detection", status: statusPrefix, totalUnits: descriptor.rx * descriptor.ry
        )
        defer { finishCancellableOperation(cancellation) }

        let d = descriptor
        // `detectAll` throws a `FullScanError` naming what failed and where;
        // nil means cancelled and nothing else. The previous contract
        // returned nil for everything, and the guard below then attributed a
        // NAS tile-read failure to "its FFT plan" — the throwing contract
        // exists to prevent that misattribution.
        // The threshold the run uses, captured here (main actor, before the detach) and
        // recorded below: a value typed during Detect All must not become the run's (row 27).
        let learnedThreshold = learnedDetection.threshold
        let vectors: BraggVectors?
        do {
            // Gate D P1: run the full-scan detection OFF the main actor. Both `detectAll`s are `@concurrent`
            // (no caller detaches any more). Without that, a nonisolated async callee ran on the caller's
            // executor, and its `concurrentPerform` then conscripted the
            // MAIN thread as a dispatch_apply worker for each tile's entire
            // CPU-FFT workload — measured live during a frozen run:
            // 2518/2519 main-thread samples inside FFT2D.transform, AX ping
            // 7 s, progress unpaintable, Cancel dead (2026-09-01). Running off the main actor keeps the
            // worker pool saturated while the runloop stays free; the progress closure already hops to the
            // main actor explicitly, so it is unchanged. Priority is the caller's (a plain await inherits it;
            // the UI-started task is already user-initiated), where the detach pinned `.userInitiated`.
            let data = fourD
            // Read on the main actor, before the hop off it.
            let learnedRef = learnedDetection.probeReference
            let progress: @Sendable (Double) -> Void = { [weak self] fraction in
                Task { @MainActor [weak self] in
                    guard let self,
                          self.isCurrentOperation(cancellation),
                          !cancellation.isCancelled else { return }
                    self.progress = fraction
                    self.showReadout(statusPrefix)   // the bar draws the fraction
                }
            }
            switch detectorClass {
            case .classical:
                vectors = try await DiskDetection.detectAll(
                    data: data, descriptor: d, kernel: kernel,
                    params: params, cancellation: cancellation,
                    progress: progress
                )
            case .learned:
                guard let learned = preparedLearned, let ref = learnedRef else {
                    throw SimpleError("The learned detector is not ready — this is a defect; please report it.") }
                vectors = try await learned.detectAll(
                    data: data, descriptor: d, probe: ref.pattern,
                    probeCentre: (x: ref.centreX, y: ref.centreY), probeRadius: ref.radius,
                    kernelSource: ref.source, params: params, threshold: learnedThreshold,
                    cancellation: cancellation, progress: progress
                )
            }
        } catch {
            guard datasetSession.epoch == epoch else { return .failed("The dataset changed during the run") }
            if cancellation.isCancelled {
                statusText = resultPresentation.braggVectors == nil
                    ? "Disk detection cancelled — no peaks were published"
                    : "Disk detection cancelled; the previous full-scan peaks are still shown"
                return .cancelled
            }
            presentComputeFailure(error)
            return .failed(error.localizedDescription)
        }
        guard epoch == datasetSession.epoch else { return .failed("The dataset changed during the run") }
        if cancellation.isCancelled {
                // `DiskDetection.detectAll` returns nil on cancellation — never
                // a partial `BraggVectors` — so nothing here is a half-finished
                // result. What stays on screen is the PREVIOUS completed run,
                // and saying so is the difference between this and the silent
                // "it showed a Bragg vector map regardless" the release owner
            // reported (backlog #34). Every other cancellable step in this
            // file already names what it retained; this one did not.
            statusText = resultPresentation.braggVectors == nil
                ? "Disk detection cancelled — no peaks were published"
                : "Disk detection cancelled; the previous full-scan peaks are still shown"
            return .cancelled
        }
        guard let vectors else {
            // With the throwing contract, nil-and-not-cancelled cannot
            // happen; if it ever does, say that rather than invent a cause.
            let reason = "Disk detection returned no result and no reason — this is a defect; please report it."
            presentComputeFailure(SimpleError(reason))
            return .failed(reason)
        }
        resultPresentation.setBraggVectors(vectors)
        unsavedWork.landed(.disks)
        learnedDetection.record(vectors, as: detectorClass)
        // The canonical example of why the record exists separately from
        // per-result controls — detection's own product (BraggVectors) is
        // often never saved as a result, but strain's is, and replaying
        // strain without these parameters is impossible.
        // Re-detection INVALIDATES downstream steps: a strain or ACOM step
        // recorded against the old peaks would otherwise survive next to the
        // new detection — a recipe that replays neither the saved maps nor a
        // coherent pipeline (Gate B-lite F4). Re-running them re-records them.
        var replayParameters = params.replayParameters(kernel: kernel)
        replayParameters.merge(learnedDetection.replayParameters(for: detectorClass, threshold: learnedThreshold, model: preparedLearned)) { _, new in new }
        // (Lineage, ADR 047: the same supersession is `SessionLineage.downstreamKinds`,
        // which decides the projection; this list is the call site's own statement of it.)
        recordReplayStep(kind: "disk_detection", parameters: replayParameters,
                          invalidating: ["strain", "acom"], replaying: replaying)
        completedDiskSummary = DiskDetectionScanSummary(
            vectors: vectors, maximumPeaks: params.maxNumPeaks, parameters: params
        )
        resultPresentation.setBraggPeakCount(vectors.totalPeakCount)
        // Landed while another room is current (room switching stays open during a run): the vectors are held
        // and Bragg Disks re-shows the map on return (presentProductForEnteredMode) — never under another room.
        // An older Bragg map still showing (rooms without an entry rule keep it) would be the one re-shown: drop it.
        if navigation.analysisMode == .disks {
            showBraggMap(vectors, descriptor: d)
        } else {
            if let kind = resultPresentation.product?.kind, AnalysisMode.owning(productKind: kind) == .disks {
                resultPresentation.replaceProduct(nil)
                resultPresentation.bumpResultVersion()
            }
            Task { await ensureScanNavigator() }
        }
        if vectors.totalPeakCount == 0 {
            // An empty result is a dead end unless it points at the
            // evidence: the live acceptance funnel and scan summary in
            // the Bragg panel show which filter removed everything.
            statusText = "Disk detection accepted no peaks — check the acceptance funnel and warnings in the Bragg panel, then relax the intensity or spacing thresholds"
        } else if detectorClass == .learned {
            statusText = "Disks ✓  \(CalibrationUnitConversion.displayCount(vectors.totalPeakCount)) peaks (neural net, \(params.subpixel.rawValue) subpixel)"
        } else {
            statusText = "Disks ✓  \(CalibrationUnitConversion.displayCount(vectors.totalPeakCount)) peaks (\(params.subpixel.rawValue) subpixel)"
        }
        return .published
    }

    /// Show the Bragg vector map (log-scaled — the central beam dominates the
    /// raw histogram) in the result pane.
    func showBraggMap(_ vectors: BraggVectors, descriptor d: DatasetDescriptor) {
        let calibrated = calibratedBraggVectors(vectors, descriptor: d).vectors
        let bvm = calibrated.map(qy: d.qy, qx: d.qx)
        resultPresentation.resultColormap = .viridis
        // Its own label, frame, sampling and keys whatever room is current (review lane E, c1): a map landing
        // after a room switch or from a replay is a detector-frame, Q-sampled map, never the current room's.
        let own = braggMapPersistenceMetadata
        publishProduct(
            kind: "bragg_vector_map", displayName: "Bragg vector map", valueUnits: "log_intensity",
            payload: .scalar(FloatImage(width: bvm.width, height: bvm.height,
                                        pixels: Self.braggMapDisplayPixels(bvm.pixels))),
            domain: .detector,
            sampling: ProductSampling(row: own.row, column: own.column, units: own.units),
            extraProvenance: own.provenance, ownProvenanceOnly: true)
        Task { await ensureScanNavigator() }
    }

    /// The Bragg vector map's display values: `log10(1 + I / m)`, with `m` the median of the positive bins, so the map does
    /// not depend on the intensity scale. A plain `log10(1 + I)` flattened every disk to 0 when intensities are far below 1
    /// (a simulated WS2 cube: beam 5.7e-4, disks ~1e-7), leaving only the direct beam visible (#448).
    nonisolated static func braggMapDisplayPixels(_ pixels: [Float]) -> [Float] {
        let positive = pixels.filter { $0 > 0 }.sorted()
        guard !positive.isEmpty else { return pixels.map { _ in 0 } }
        let median = positive[positive.count / 2]
        return pixels.map { log10(1 + max($0, 0) / median) }
    }

    /// Publish where the last neural-net and the last classical full-scan run
    /// on this dataset disagree, peak against peak, as a scan map.
    /// Runs nothing and records no recipe step: both inputs are completed
    /// results held by `learnedDetection`, which clears them on dataset
    /// activation, so the pair is always one dataset's; a replay reproduces
    /// it by re-running both.
    @discardableResult
    func runDiskDisagreement() -> AnalysisRunOutcome {
        guard let classical = learnedDetection.lastClassical,
              let learned = learnedDetection.lastLearned else {
            return .failed("Run Detect All Disks with each detector on this dataset first")
        }
        guard let (image, summary) = DiskDisagreement.positionMatchedMap(
            classical: classical, learned: learned
        ) else {
            return .failed("The classical and neural-net runs do not share a scan shape")
        }
        resultPresentation.resultColormap = .viridis
        // The mode's own metadata describes the current Bragg vectors; the
        // product overrides what differs (domain, source, both classes, the
        // compared learned run's identity, the statistics) — and its sampling:
        // a scan map takes the real-space pixel size, not the mode's reciprocal
        // one (D017), as the virtual image and the ACOM region reference do.
        let r = calibrationSession.calibration
        publishProduct(
            kind: "disk_disagreement", displayName: "Detector disagreement (unmatched peaks)",
            valueUnits: "peaks", payload: .scalar(image), domain: .scan,
            sampling: ProductSampling(row: r.rPixelSize, column: r.rPixelSize, units: r.rPixelUnits),
            extraProvenance: summary.provenance(learnedRun: learned.detectionProvenance))
        statusText = summary.statusLine
        return .published
    }

    /// Raw peaks remain the source of truth; analysis calibration is derived
    /// on demand so imported or newly fitted origin/ellipse values immediately
    /// affect Bragg maps, strain, and ACOM without re-running detection.
    func calibratedBraggVectors(          // internal for AppState+PhaseMapping
        _ vectors: BraggVectors,
        descriptor d: DatasetDescriptor,
        positions: [Int]? = nil
    ) -> (vectors: BraggVectors, origin: Calibration.ReferenceOrigin) {
        // ONE derivation, `Calibration.referenceOrigin`: this used to read
        // `calibration.meanOrigin ?? (qx/2, qy/2)` directly, and `meanOrigin`
        // is nil in exactly the `.fileMean`/`.sessionMean` states — so Q
        // calibration, strain, ACOM and the Bragg map silently fell back to
        // the detector's geometric middle while the inspector kept showing
        // the file's recorded origin. Three sibling call sites now ask this
        // same function instead of falling back to the aperture, and the
        // KIND travels with the value so a caller that must not accept a
        // stand-in can refuse on it.
        let origin = calibrationSession.calibration.referenceOrigin(
            detectorQX: d.qx, detectorQY: d.qy
        )
        return (
            vectors.calibrated(
                with: calibrationSession.calibration, referenceOrigin: origin.point, positions: positions
            ),
            origin
        )
    }
}
