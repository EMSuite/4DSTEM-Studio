//
//  PendingLoad.swift
//  Role: A dataset that has been opened far enough to look at, but not yet
//        committed to a load — the state L5's configurator edits.
//
//  This is the stage's `AppState` seam (the archived notes §7): the
//  state this stage adds lives in its own `@Observable` type that `AppState`
//  holds, no forwarding properties. Same precedent as `App/DatasetResidency.swift`
//  and `App/LoadedView.swift`: the single-DP pane, the display caches and the
//  direct-beam guard all live here, and a facade would gain nothing.
//
//  THE MOMENT THIS EXISTS FOR: the size arithmetic is only worth showing
//  while the decision is still cheap. Once a 50 GB cube has been read there
//  is nothing to decide. So the reader is opened, the descriptor discovered
//  and a strided preview built — all cheap — and then the app STOPS and
//  asks, instead of committing to the expensive pass.
//
//  ENTRY IS OPT-IN (owner decision). "Open Dataset…" loads the whole file
//  exactly as it always has; this path is reached only from "Open with
//  options…". The alternative — configuring on every open — puts a step in
//  front of every open including the many where the whole file is what you
//  want, and a defect in it would block all opens rather than one path.
//

import ShellLayout
import FormatoCore
import Foundation
import Metal
import Observation
import ShellMetal
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

@Observable
final class PendingLoad: Identifiable {

    static func makePreview(
        data: FourDArray, descriptor: DatasetDescriptor,
        cancellation: AnalysisCancellationToken?,
        progress: @Sendable @escaping (Double) -> Void
    ) async -> Result<DatasetPreview, Error> {
        do {
            return .success(try await DatasetPreviewBuilder.make(
                data: data, descriptor: descriptor,
                cancellation: cancellation, progress: progress
            ))
        } catch { return .failure(error) }
    }

    /// One display-ready image: normalized pixels plus the version
    /// `MetalImageView` keys its texture upload on. Computed ONCE when the
    /// data lands — never in a view body (#31's class of defect) — so a crop
    /// drag tick costs no per-frame normalization or hashing.
    struct DisplayImage {
        let pixels: [Float]
        let width: Int
        let height: Int
        let version: Int

        init(pixels: [Float], width: Int, height: Int) {
            self.pixels = pixels
            self.width = width
            self.height = height
            self.version = MetalImageView.contentVersion(
                of: pixels, width: width, height: height
            )
        }
    }

    /// Stable for the life of this pending open, so presenting it as a sheet
    /// does not re-create the sheet on every keystroke in the configurator.
    let id = UUID()

    /// The unsaved results that may go when this file is loaded: the ones that were there when its sheet was agreed to. Load asks about
    /// any other (#606).
    @ObservationIgnored var answered = UnsavedWork.Stamp.none

    /// The dataset as stored, at full extent.
    let source: DatasetDescriptor
    /// Held open so committing does not have to re-open and re-discover.
    let reader: any FourDDataSource
    /// One array over the source for every pre-load read — the preview build
    /// and the single-DP fetches share its pattern cache, so clicking a
    /// position the preview already sampled costs nothing (a per-fetch array
    /// started cold and re-read the disk every click).
    let data: FourDArray
    /// The security-scoped URL this came from, handed back on commit or release.
    let url: URL
    /// Whether `startAccessingSecurityScopedResource` succeeded, so the release
    /// path knows whether it owes a stop.
    let accessedSecurityScope: Bool

    /// The strided sample the user is looking at while deciding. Nil while it
    /// is still being built — the configurator shows the arithmetic either way,
    /// because the numbers do not depend on the picture.
    var preview: DatasetPreview? {
        didSet { previewDidLand() }
    }

    /// What the user has configured. Starts at full extent, which is the
    /// identity: pressing Load without touching anything is the same load
    /// "Open Dataset…" would have done.
    var configuration: LoadConfiguration

    /// "Keep in memory" for THIS open only (owner 2026-10-01: default off on
    /// every open, never remembered). Owner of the flag is this pending load;
    /// `commitPendingLoad` reads it once and hands it to `activate`.
    var keepInMemory: Bool {
        get { keepInMemoryChoice ?? keepsInMemoryByDefault }
        set { keepInMemoryChoice = newValue }
    }

    /// The person's own setting of the switch, or nil while they have not touched it: the switch then follows
    /// `keepsInMemoryByDefault` as the selection changes (#314).
    var keepInMemoryChoice: Bool?

    /// Whether this selection is kept in memory by default (#314): its held size fits
    /// `KeepInMemoryDecision.defaultShareOfRAM`, counting what other windows already hold.
    var keepsInMemoryByDefault: Bool {
        guard let bytes = loadedByteCount, keepInMemoryDecision != .refused else { return false }
        return KeepInMemoryDecision.keepsByDefault(cubeBytes: bytes, heldElsewhere: heldElsewhere,
                                                   physicalMemory: ProcessInfo.processInfo.physicalMemory)
    }

    /// Bytes other windows hold resident, read once when the configurator opens (`AppState.openFileForConfiguration`).
    var heldElsewhere = 0

    /// Non-nil when this pending open is the "Preprocess Raw Data…" sheet's
    /// (X3): the same previews and crop, written to a new file instead of
    /// loaded. Owner of that sheet's own choices (stride, hot pixels,
    /// destination, write progress) — nothing of it lives in `AppState`.
    var preprocess: PreprocessDraft?

    /// What the toggle may do for the selection as configured now.
    var keepInMemoryDecision: KeepInMemoryDecision {
        guard let bytes = loadedByteCount else { return .refused }
        return KeepInMemoryDecision.decide(
            cubeBytes: bytes,
            limitBytes: UInt64(MetalEngine.shared.device.recommendedMaxWorkingSetSize),
            maxBufferBytes: UInt64(MetalEngine.shared.device.maxBufferLength),
            physicalMemory: ProcessInfo.processInfo.physicalMemory
        )
    }

    /// Which ceiling refused the switch, from the same machine numbers as
    /// `keepInMemoryDecision` (nil when it is not refused, or the size is unknown).
    var keepInMemoryRefusalBound: KeepInMemoryDecision.Bound? {
        guard let bytes = loadedByteCount else { return nil }
        return KeepInMemoryDecision.refusingBound(
            cubeBytes: bytes,
            limitBytes: UInt64(MetalEngine.shared.device.recommendedMaxWorkingSetSize),
            maxBufferBytes: UInt64(MetalEngine.shared.device.maxBufferLength)
        )
    }

    /// The switch as it takes effect: a selection the sheet refuses never
    /// requests residency, whatever the stored flag says (a crop that grew
    /// back over the limit after the switch was set).
    var effectiveKeepInMemory: Bool { keepInMemory && keepInMemoryDecision != .refused }

    /// Bytes the file occupies on disk, or nil if it could not be read.
    ///
    /// Worth showing next to the f32 cube size because the two differ by the
    /// dtype: a uint16 file costs **twice** its own size once loaded, and that
    /// is exactly the surprise this screen exists to remove.
    let fileByteCount: Int?

    init(
        source: DatasetDescriptor,
        reader: any FourDDataSource,
        url: URL,
        accessedSecurityScope: Bool,
        fileByteCount: Int?
    ) {
        self.source = source
        self.reader = reader
        self.data = FourDArray(reader: reader, descriptor: source)
        self.url = url
        self.accessedSecurityScope = accessedSecurityScope
        self.fileByteCount = fileByteCount
        self.configuration = LoadConfiguration(source: source)
    }

    /// The open dataset's CURRENT VIEW as a source (X3, owner 2026-10-01):
    /// `source` is the view's descriptor and `data` the view-aware array the
    /// session already holds, so every crop the sheet makes is in view
    /// coordinates — the frame the export writer and the session calibration
    /// are in. Nothing here opens a file or a security scope.
    init(currentView data: FourDArray, reader: any FourDDataSource, url: URL) {
        self.source = data.view.descriptor
        self.reader = reader
        self.data = data
        self.url = url
        self.accessedSecurityScope = false
        self.fileByteCount = nil
        self.configuration = LoadConfiguration(source: data.view.descriptor)
    }

    // MARK: - Display caches

    /// The three panes' pixels, normalized at SET time. `realSpace` and
    /// `maxDP` are recomputed only if `preview` is ever reassigned;
    /// `singleDP` recomputes per fetched pattern.
    private(set) var realSpaceDisplay: DisplayImage?
    private(set) var maxDPDisplay: DisplayImage?
    private(set) var singleDPDisplay: DisplayImage?

    /// A preview is optional, but a failed build is different from one that
    /// was not attempted. Keep the reason beside the pending load so the
    /// configurator can explain why its panes are absent.
    var previewFailure: String?

    private func previewDidLand() {
        guard let preview else {
            realSpaceDisplay = nil
            maxDPDisplay = nil
            beamPosition = nil
            return
        }
        realSpaceDisplay = DisplayImage(
            pixels: preview.realSpace.normalized(),
            width: preview.realSpace.width, height: preview.realSpace.height
        )
        // Log for the same reason as everywhere a max-DP is drawn:
        // linear-normalized it is the central beam and nothing else.
        maxDPDisplay = DisplayImage(
            pixels: preview.maxDP.normalized(useLog: true),
            width: preview.maxDP.qx, height: preview.maxDP.qy
        )
        beamPosition = Self.beamProxyPosition(of: preview.meanDP)
    }

    // MARK: - The single-DP pane (owner request)

    /// One REAL diffraction pattern, at a scan position the user picked by
    /// clicking the real-space preview. The mean/max panes answer "where is
    /// the signal overall"; this one answers "what does one actual pattern
    /// look like", which is what choosing a detector crop against needs.
    /// Nil until the first fetch lands.
    private(set) var singleDP: DiffractionPattern? {
        didSet {
            singleDPDisplay = singleDP.map {
                DisplayImage(pixels: $0.normalized(useLog: true),
                             width: $0.qx, height: $0.qy)
            }
        }
    }

    /// Source scan coordinates of `singleDP` — the position the caption names.
    /// Set at fetch *request* time so a click gives immediate feedback; the
    /// pattern follows when the read completes.
    private(set) var singleDPPosition: (ry: Int, rx: Int)?

    /// The single-position pane is fetched on demand. A read failure must
    /// replace its spinner with an explanation; cancellation remains quiet.
    private(set) var singleDPFailure: String?

    private var singleDPFetch: Task<Void, Never>?

    /// Fetch the pattern at a source scan position (clamped into the scan).
    /// A newer click cancels the older fetch, so a stale pattern can never
    /// land after a newer one — and superseded reads stop issuing work.
    func fetchSingleDP(ry: Int, rx: Int) {
        let y = max(0, min(source.ry - 1, ry))
        let x = max(0, min(source.rx - 1, rx))
        singleDPPosition = (y, x)
        singleDP = nil
        singleDPFailure = nil
        singleDPFetch?.cancel()
        let array = data
        singleDPFetch = Task {
            guard !Task.isCancelled else { return }
            do {
                let pattern = try await array.pattern(ry: y, rx: x)
                guard !Task.isCancelled else { return }
                self.singleDP = pattern
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.singleDPFailure = AppState.errorDetail(error)
            }
        }
    }

    /// Stop any in-flight fetch. The discard path calls this so a dropped
    /// `PendingLoad` does not keep reading a file whose security scope is
    /// about to be released.
    func cancelSingleDPFetch() {
        singleDPFetch?.cancel()
    }

    /// First fill of the single-DP pane: the brightest *sampled* scan position
    /// when a preview exists (a pattern with signal beats a corner of vacuum),
    /// the scan centre otherwise.
    func fetchDefaultSingleDP() {
        guard singleDPPosition == nil else { return }
        if let preview,
           let brightest = Self.brightestPosition(
               of: preview.realSpace.pixels,
               width: preview.realSpace.width, height: preview.realSpace.height
           ) {
            let position = preview.sourcePosition(
                forSampledX: brightest.x, sampledY: brightest.y
            )
            fetchSingleDP(ry: position.ry, rx: position.rx)
        } else {
            fetchSingleDP(ry: source.ry / 2, rx: source.rx / 2)
        }
    }

    /// Index of the largest finite pixel, as (x, y). Nil when the image is
    /// empty or nothing is finite. Pure, so the tests can pin it.
    nonisolated static func brightestPosition(
        of pixels: [Float], width: Int, height: Int
    ) -> (x: Int, y: Int)? {
        guard width > 0, height > 0, pixels.count == width * height else { return nil }
        var bestIndex = -1
        var bestValue = -Float.greatestFiniteMagnitude
        for (index, value) in pixels.enumerated() where value.isFinite {
            if value > bestValue {
                bestValue = value
                bestIndex = index
            }
        }
        guard bestIndex >= 0 else { return nil }
        return (bestIndex % width, bestIndex / width)
    }

    // MARK: - Configure-time direct-beam guard

    /// Where the direct beam is, as evidenced by the sampled preview — the
    /// brightest pixel of the MEAN pattern, computed once when the preview
    /// lands. The direct beam dominates a mean over scan positions, while the
    /// max pattern can be won locally by one saturated Bragg disk.
    /// Nil when there is no usable evidence — no preview, or a FLAT mean
    /// (vacuum / flat-field data), where "the brightest pixel" is an artifact
    /// of tie-breaking, not a beam. Known limit, stated rather than hidden:
    /// a beam-stopped or hot-pixel acquisition can put the mean's brightest
    /// pixel somewhere other than the beam, and the guard below would then
    /// refuse a legitimate crop — the refusal message names its evidence so
    /// that case is arguable, and whether it needs an override is a queued
    /// owner question (docs/open-items.md).
    private(set) var beamPosition: (x: Int, y: Int)?

    nonisolated static func beamProxyPosition(
        of pattern: DiffractionPattern
    ) -> (x: Int, y: Int)? {
        guard pattern.qx > 0, pattern.qy > 0,
              pattern.pixels.count == pattern.qx * pattern.qy else { return nil }
        var bestIndex = -1
        var bestValue = -Float.greatestFiniteMagnitude
        var leastValue = Float.greatestFiniteMagnitude
        for (index, value) in pattern.pixels.enumerated() where value.isFinite {
            if value > bestValue {
                bestValue = value
                bestIndex = index
            }
            if value < leastValue {
                leastValue = value
            }
        }
        // Flat or empty ⇒ no evidence ⇒ no position (and so no refusal).
        guard bestIndex >= 0, bestValue > leastValue else { return nil }
        return (bestIndex % pattern.qx, bestIndex / pattern.qx)
    }

    /// Refusal of a detector selection that excludes the direct beam, decided
    /// BEFORE the load. `CalibrationReReference.apply` refuses this crop well —
    /// but only when there is an existing calibration to re-reference, so on a
    /// first open nothing fired: the load succeeded silently and the
    /// geometric-default centre landed wherever the box happened to be.
    ///
    /// Checked against the view's `readDetectorCrop` — the rectangle a reader
    /// ACTUALLY reads, crop trimmed to a whole number of bins — never
    /// `configuration.detectorCrop` (`LoadSpecification`'s own rule). The
    /// difference bites twice: a beam in the bin-trimmed remainder of a crop,
    /// and a bin on the full detector whose edge trim drops the beam with no
    /// crop set at all.
    var directBeamRefusal: String? {
        Self.directBeamRefusal(beam: beamPosition,
                               readDetectorCrop: view?.readDetectorCrop)
    }

    /// Pure so the tests can pin it. `crop` must be the READ rectangle.
    nonisolated static func directBeamRefusal(
        beam: (x: Int, y: Int)?, readDetectorCrop crop: AxisCrop?
    ) -> String? {
        guard let beam, let crop else { return nil }
        let inside = beam.x >= crop.xOffset && beam.x < crop.xOffset + crop.width
            && beam.y >= crop.yOffset && beam.y < crop.yOffset + crop.height
        guard !inside else { return nil }
        return "This detector selection excludes the direct beam: the brightest "
            + "region of the sampled preview is at detector column \(beam.x), "
            + "row \(beam.y), outside the region actually read — "
            + "rows \(crop.yOffset)–\(crop.yOffset + crop.height - 1), "
            + "columns \(crop.xOffset)–\(crop.xOffset + crop.width - 1), "
            + "after any bin trim. "
            + "Widen or move the crop — without the beam the loaded view has no valid origin."
    }

    // MARK: - What the configuration would cost

    /// The view that would be loaded, or nil when the configuration is not
    /// loadable (a bin factor that leaves no pixels, say). The Load button binds
    /// to this being non-nil, so the configurator cannot offer a load the reader
    /// would refuse.
    var view: LoadView? { configuration.view }

    /// Bytes the selection holds in memory with Keep in memory on: the stored
    /// size when the reader hands out the view at its stored bit depth, else
    /// Float32 (a binned view, an 8-byte type; #260).
    var loadedByteCount: Int? { view.map { reader.residentByteCount(for: $0) } }

    /// The element type Keep in memory holds the selection at, or nil when it is not loadable.
    var loadedElementType: FormatoDataType? { view.map { reader.residentElementType(for: $0) } }

    /// `loadedElementType`'s name ("uint16", "float32"), for the size row.
    var loadedElementTypeName: String { loadedElementType?.rawValue ?? FormatoDataType.float32.rawValue }

    /// Whether the selection is binned, so held as Float32 whatever the file
    /// stores (a computed view; #260).
    var loadedAsComputedFloat32: Bool { (view?.specification.detectorBin ?? 1) > 1 }
    var fullExtentByteCount: Int { configuration.fullExtentByteCount }

    /// The whole cube as it would be held in memory: at the stored bit depth when the reader hands it out (#260), so it
    /// sits beside `loadedByteCount` in the same unit.
    var fullExtentHeldByteCount: Int { reader.residentByteCount(for: LoadView(fullExtentOf: source)) }

    /// `fullExtentHeldByteCount`'s element type name ("uint16", "float32").
    var fullExtentHeldTypeName: String { reader.residentElementType(for: LoadView(fullExtentOf: source)).rawValue }

    /// "42% of the full cube's pixels", or nil at full extent where there is nothing to
    /// compare against.
    var reductionSummary: String? {
        guard let fraction = configuration.fractionOfFullExtent, fraction < 1 else { return nil }
        // Of the pixels, not of the bytes: a binned selection is held as float32 while the whole cube is held at its stored
        // bit depth, so the two byte counts beside it do not divide to this (#260).
        return String(format: "%.0f%% of the full cube's pixels", fraction * 100)
    }

    /// The loaded shape, as the reader would see it.
    var loadedShapeString: String? { view?.descriptor.shapeString }

    /// Detector rows and columns the bin factor would trim from the far edge.
    /// Stated before the load, not after: it is a change to what gets read.
    var discardedEdge: (rows: Int, columns: Int)? {
        guard let view, view.discardedDetectorRows > 0 || view.discardedDetectorColumns > 0
        else { return nil }
        return (view.discardedDetectorRows, view.discardedDetectorColumns)
    }

    /// Why the current configuration cannot be loaded, in the user's terms.
    var refusalReason: String? {
        guard view == nil else { return nil }
        do {
            _ = try LoadView(source: source, specification: configuration.specification)
            return nil
        } catch let error as LoadSpecificationError {
            return error.errorDescription
        } catch {
            return AppState.errorDetail(error)
        }
    }
}

/// Whether a cube may be held in memory (owner 2026-10-01). Pure over bytes and
/// the machine's numbers, so the sheet, the commit and the tests agree. It
/// lives here, not in `ResidencyAdmission`, whose `measuredWorkingSetFraction`
/// stays nil by decision.
enum KeepInMemoryDecision: Equatable {
    case fits
    /// Allowed; above ~half of physical RAM, so other apps may be squeezed.
    case warn
    /// Above the GPU working-set limit (or one Metal buffer): Load still
    /// streams, the switch is disabled.
    case refused

    static let warnFractionOfRAM = 0.5

    /// The share of physical memory a cube may take to be kept in memory by default (#314), counting the cubes other
    /// windows already hold. A quarter: the analyses' own working sets take up to about an eighth more
    /// (`FourDArray.scanTileRows`, three tiles of a 24th), and the rest is the system's and other apps'. So a default
    /// open never takes more than about 40% of the Mac. A fixed share of the machine, not a byte count tuned to a
    /// dataset: a cube that fits on 64 GB streams on 8 GB, by one rule. The switch overrides it either way.
    static let defaultShareOfRAM = 0.25

    /// Whether `cubeBytes`, beside `heldElsewhere` already resident, fits `defaultShareOfRAM` of `physicalMemory`.
    static func keepsByDefault(cubeBytes: Int, heldElsewhere: Int, physicalMemory: UInt64) -> Bool {
        guard cubeBytes > 0 else { return false }
        return Double(cubeBytes) + Double(max(0, heldElsewhere)) <= defaultShareOfRAM * Double(physicalMemory)
    }

    /// The inspector's sentence for an open that followed the rule (#314).
    static func defaultReason(cubeBytes: Int, heldElsewhere: Int, physicalMemory: UInt64) -> String {
        // The number is the limit, not the Mac's memory: "a quarter of this Mac's memory (17.18 GB)" read as a Mac of 17 GB (#592).
        let limit = "the limit of \(displayByteString(Int(defaultShareOfRAM * Double(physicalMemory)))) (a quarter of this Mac's memory)"
        let size = displayByteString(cubeBytes)
            + (heldElsewhere > 0 ? ", with \(displayByteString(heldElsewhere)) held by other windows," : "")
        return keepsByDefault(cubeBytes: cubeBytes, heldElsewhere: heldElsewhere, physicalMemory: physicalMemory)
            ? "Kept in memory: \(size) is within \(limit)."
            : "Streaming: \(size) is above \(limit). Turn on Keep in memory in Open with Options to hold it anyway."
    }

    /// `decide` with this Mac's GPU and memory limits, for callers outside the Metal-allowed files (`AppState+Open`).
    static func decideOnThisMac(cubeBytes: Int) -> KeepInMemoryDecision {
        decide(cubeBytes: cubeBytes, limitBytes: UInt64(MetalEngine.shared.device.recommendedMaxWorkingSetSize),
               maxBufferBytes: UInt64(MetalEngine.shared.device.maxBufferLength),
               physicalMemory: ProcessInfo.processInfo.physicalMemory)
    }

    static func decide(
        cubeBytes: Int, limitBytes: UInt64, maxBufferBytes: UInt64, physicalMemory: UInt64
    ) -> KeepInMemoryDecision {
        if refusingBound(cubeBytes: cubeBytes, limitBytes: limitBytes,
                         maxBufferBytes: maxBufferBytes) != nil { return .refused }
        if Double(max(0, cubeBytes)) > warnFractionOfRAM * Double(physicalMemory) { return .warn }
        return .fits
    }

    /// The ceiling a refusal is against, with its value, so the caption names
    /// the number the user must crop or bin under — not the working set when
    /// the single-buffer limit is the smaller one (pre-release review d4:
    /// 41.7 GB vs 55.7 GB on an M5 Pro).
    enum Bound: Equatable {
        case workingSet(UInt64)
        case singleBuffer(UInt64)
    }

    /// The smaller of the two ceilings when the cube is above it, else nil.
    /// `decide` refuses exactly when this is non-nil. A tie names the working set.
    static func refusingBound(
        cubeBytes: Int, limitBytes: UInt64, maxBufferBytes: UInt64
    ) -> Bound? {
        let bytes = UInt64(max(0, cubeBytes))
        guard bytes > min(limitBytes, maxBufferBytes) else { return nil }
        return maxBufferBytes < limitBytes ? .singleBuffer(maxBufferBytes) : .workingSet(limitBytes)
    }

    /// The switch's caption when refused. `nil` bound: the selection's size is
    /// not known (an invalid crop), so no limit is claimed.
    static func refusalCaption(cubeBytes: Int, bound: Bound?) -> String {
        switch bound {
        case .workingSet(let limit):
            "\(displayByteString(cubeBytes)) is above the GPU working-set limit (\(displayByteString(Int(limit)))); Load streams. Crop or bin to enable."
        case .singleBuffer(let limit):
            "\(displayByteString(cubeBytes)) is above the largest single GPU buffer (\(displayByteString(Int(limit)))); Load streams. Crop or bin to enable."
        case nil:
            "Size unknown; Load streams."
        }
    }
}
