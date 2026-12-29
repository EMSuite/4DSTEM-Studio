//
//  ResultPresentation.swift
//  Role: the one owner of the retained scientific product, result-view
//        controls, and the presentation caches derived from them.
//
//  `DisplayedProduct` remains an immutable Core value. This type owns the
//  mutable session/window presentation around that value; AppState only
//  coordinates inputs that cross owners (for example the temporary ACOM
//  region-reference canvas).
//

import Foundation
#if canImport(DSTEMCore)
import DSTEMCore
#endif
import Observation
import ShellMetal

// `ColormapKind` is ShellMetal's (suite task 8, MacEMShell).

@Observable
@MainActor
package final class ResultPresentation {
    package nonisolated init() {}

    // The scientific value retained when navigation temporarily presents a
    // positioning reference. Mutations go through the methods below so the
    // version-bump order stays exact at every call site.
    package private(set) var product: DisplayedProduct?

    /// The colour map on screen: the one the product's kind opens in (`ResultLook`), or the one a person picked for that kind of value.
    package var resultColormap: ColormapKind = .gray {
        didSet { resultVersion &+= 1 }
    }
    /// How the product on screen is drawn; follows the product (`publish`, `replaceProduct`).
    package private(set) var look = ResultLook(family: .intensity)
    /// What a colour map is picked for. Values that repeat after a turn are a kind of their own: Twilight picked for an object's phase is
    /// no pick for the strains, which share its family.
    private struct ValueKind: Hashable {
        var family: ResultLook.Family
        var repeats = false
    }
    private var valueKind: ValueKind { ValueKind(family: look.family, repeats: look.turn != nil) }
    /// What a window draws images in: the setting (`AppPreferences.mapColormap`), or a person's pick in this window.
    @ObservationIgnored private var chosenColormaps: [ValueKind: ColormapKind] = [:]

    /// What a person set by hand, one entry for each kind of product: a strain's window or a gamma never lands on the next image.
    private struct Adjustment {
        enum Window {
            /// Every value, whatever the next result holds.
            case full
            /// From one value to another, in the result's own unit and not as parts of the scale: the same colours then stand for the same
            /// values on another colour map and in the next run.
            case values(low: Double, high: Double)
        }
        /// Nil while the window is the one the product opens with.
        var window: Window?
        var gamma: Float = 1
    }
    private var adjustments: [String: Adjustment] = [:]
    private var adjustment: Adjustment {
        get { adjustments[product?.kind ?? ""] ?? Adjustment() }
        set { adjustments[product?.kind ?? ""] = newValue }
    }

    /// The contrast window's two ends as parts of the colour map's scale (0 to 1): a person's own, or the one the product opens with. A
    /// person's can span more than the result holds; its ends then lie below 0 and above 1.
    package var displayRangeLo: Float { window.low }
    package var displayRangeHi: Float { window.high }
    /// 1 on a cyclic map: a gamma would take its two ends apart.
    package var resultGamma: Float {
        get { resultColormap.isCyclic ? 1 : adjustment.gamma }
        set { adjustment.gamma = newValue }
    }
    package var inspectQualityField = false
    package private(set) var resultVersion = 0

    // Shared products: disk detection feeds strain, ACOM and export; virtual
    // detector state feeds both the scan map and the ROI-summed CBED.
    package private(set) var braggPeakCount: Int?
    package private(set) var braggVectors: BraggVectors?
    /// True while `braggVectors` are disks restored from a session that
    /// recorded no recipe for them (schema 5): never current, and every save
    /// marks them so (`SessionSidecarFormat.disksWithoutRecipeAttribute`).
    /// Any other assignment of the vectors clears it.
    package private(set) var braggVectorsWithoutRecipe = false
    package var virtualShape: VirtualShapeMode = .annulus
    package private(set) var virtualDiffractionPattern: DiffractionPattern?

    /// The last virtual image a run landed, with what it was computed from. Imaging's own result: entering
    /// the room with another room's map on screen re-shows it as it landed (`presentProductForEnteredMode`),
    /// when it still describes the dataset, the live aperture and shape, and the scan sampling.
    package struct HeldVirtualImage {
        package let product: DisplayedProduct
        package let epoch: Int
        package let aperture: Aperture
        package let shape: VirtualShapeMode
        package init(product: DisplayedProduct, epoch: Int, aperture: Aperture, shape: VirtualShapeMode) {
            self.product = product
            self.epoch = epoch
            self.aperture = aperture
            self.shape = shape
        }
    }
    @ObservationIgnored package private(set) var heldVirtualImage: HeldVirtualImage?
    package func holdVirtualImage(_ held: HeldVirtualImage?) { heldVirtualImage = held }
    /// The run Imaging starts on entry when it holds no image that fits; nil when none was needed. Kept so a
    /// test can await it.
    @ObservationIgnored package var imagingEntryRun: Task<Void, Never>?

    // Coalescing tokens for the result/ROI presentation paths. At most one
    // pass is in flight; the pending bit requests one latest-state rerun.
    @ObservationIgnored package var vdInFlight = false
    @ObservationIgnored package var vdPending = false
    /// FC2 item 3: virtual-detector runs are numbered at start; a run may land only if no
    /// newer-started run has already landed.
    @ObservationIgnored private var vdStartedGeneration = 0
    @ObservationIgnored private var vdLandedGeneration = 0
    package func nextVDGeneration() -> Int { vdStartedGeneration += 1; return vdStartedGeneration }
    /// Strictly newer than the last landed run: a generation lands at most once (mac4DSTEM#303; `>=` let the same one land twice).
    package func claimVDLanding(_ generation: Int) -> Bool {
        guard generation > vdLandedGeneration else { return false }
        vdLandedGeneration = generation
        return true
    }
    @ObservationIgnored package var patternInFlight = false
    @ObservationIgnored package var patternPending = false
    @ObservationIgnored package var vdiffInFlight = false
    @ObservationIgnored package var vdiffPending = false

    // These are memoized derivations, not semantic state. They are deliberately
    // ignored by Observation and keyed on the same explicit invalidation token
    // as the texture upload. See the archived notes, seam 5 decision b.
    @ObservationIgnored private var resultValueRangeCache:
        (version: Int, regionReference: Bool, scale: ResultLook.Scale,
         low: Double, high: Double)?
    @ObservationIgnored private var resultNormCache:
        (version: Int, regionReference: Bool, scale: ResultLook.Scale,
         pixels: [Float], hasInvalid: Bool)?
    @ObservationIgnored private var openingWindowCache:
        (version: Int, colormap: ColormapKind, low: Float, high: Float)?
    // Read from the map once for each version (`takeLook` clears them for a caller that bumps later): the contrast handles, the bar and the
    // line above it ask at every step of a drag.
    @ObservationIgnored private var extremesCache: (version: Int, extremes: (low: Double, high: Double)?)?
    @ObservationIgnored private var sortedCache: (version: Int, values: [Float])?
    @ObservationIgnored private var regionWindowCache: (version: Int, width: Int, height: Int, low: Float, high: Float)?
    @ObservationIgnored private var qualityNormCache:
        (version: Int, name: String, pixels: [Float])?
    @ObservationIgnored private var qualityRangeCache: (version: Int, name: String, range: (low: Double, high: Double)?)?

    package var resultImage: FloatImage? {
        if case .scalar(let image)? = product?.payload { return image }
        return nil
    }

    package var resultRGBA: RGBAImage? {
        if case .rgba(let rgba)? = product?.payload { return rgba }
        return nil
    }

    /// Replace the retained product without changing the version. Several
    /// legacy call sites bump before or after this write; this preserves
    /// that ordering exactly. Unifying it is tracked as follow-up debt.
    package func replaceProduct(_ product: DisplayedProduct?) {
        self.product = product
        takeLook()
    }

    /// The common publication order: store the new product, then invalidate.
    package func publish(_ product: DisplayedProduct) {
        self.product = product
        takeLook()
        resultVersion &+= 1
    }

    /// The product's own colours, whatever was on screen before it: a strain map leaves no diverging map behind for the next image, and a
    /// map read from a session opens as the run that made it did. No display change of its own: the publication's bump covers it.
    private func takeLook() {
        (extremesCache, sortedCache, openingWindowCache, qualityRangeCache) = (nil, nil, nil, nil)
        guard let product else { return }
        look = product.look
        let opens = chosenColormaps[valueKind] ?? look.family.colormap
        // Twilight as the setting for images is not offered where the values do not repeat.
        withoutVersionChange { resultColormap = opens.isCyclic && look.turn == nil ? look.family.colormap : opens }
    }

    private func withoutVersionChange(_ change: () -> Void) {
        let priorVersion = resultVersion
        change()
        resultVersion = priorVersion
    }

    /// A person's pick in the pane: it holds for every result of the same kind of value in this window, until they pick another.
    package func chooseColormap(_ colormap: ColormapKind) {
        chosenColormaps[valueKind] = colormap
        resultColormap = colormap
    }

    /// The colour maps that fit the product on screen: one that closes on itself only where the values repeat after a turn.
    package var fittingColormaps: [ColormapKind] { look.turn == nil ? ColormapKind.nonCyclic : ColormapKind.allCases }

    package func bumpResultVersion() {
        resultVersion &+= 1
    }

    /// The setting a fresh window starts from (`AppState.init`, `Session/AppPreferences.swift`'s `mapColormap`): what its images are
    /// drawn in. It is set before any product exists, so it must not look like a display change to a version-gated cache; pinned by
    /// `ResultPresentationSeamTests.testAppStatePublicationUsesTheOwnerAndKeepsTheVersionContract`, which asserts
    /// `resultVersion == 1` after exactly one `publish`.
    package func seedInitialColormap(_ colormap: ColormapKind) {
        chosenColormaps[ValueKind(family: .intensity)] = colormap
        withoutVersionChange { resultColormap = colormap }
    }

    // MARK: The contrast window

    /// The window in use, as parts of the scale. A cyclic map always spans its whole turn: a window would take its two ends apart.
    private var window: (low: Float, high: Float) {
        if resultColormap.isCyclic { return (0, 1) }
        switch adjustment.window {
        case nil: return openingWindow
        case .full: return (0, 1)
        case .values(var low, var high):
            if resultColormap.isDiverging {
                // Set on a map from low to high: zero has the middle colour here all the same.
                let reach = max(abs(low), abs(high))
                (low, high) = (-reach, reach)
            }
            // Set for another detector's image, thousands of counts above this one: it would be one flat colour.
            guard let ends = scaleEnds, high > ends.low, low < ends.high else { return openingWindow }
            return ResultLook.parts(from: low, to: high, of: ends)
        }
    }

    /// Keeps the window a person sets on the result on screen.
    private func setWindow(_ parts: (low: Float, high: Float)) {
        guard parts != (0, 1) else { adjustment.window = .full; return }
        guard let ends = scaleEnds else { return }
        let span = ends.high - ends.low
        adjustment.window = .values(low: ends.low + span * Double(parts.low), high: ends.low + span * Double(parts.high))
    }

    /// The values the colour map's two ends stand for; nil for a result without a range of values.
    private var scaleEnds: (low: Double, high: Double)? {
        guard let ends = ResultLook.ends(resultExtremes, scale: look.scale(for: resultColormap)), ends.high > ends.low else { return nil }
        return ends
    }

    /// The window the product opens with. Quantiles of a bounded sample, taken once for each version and colour map.
    private var openingWindow: (low: Float, high: Float) {
        let version = resultVersion, colormap = resultColormap
        guard let image = resultImage else { return (0, 1) }
        if let cache = openingWindowCache, cache.version == version, cache.colormap == colormap { return (cache.low, cache.high) }
        let window = look.window(of: image, colormap: colormap)
        openingWindowCache = (version, colormap, window.low, window.high)
        return window
    }

    /// Whether the product on screen opens with a part of its range. Where it does not, Auto and Full Range are the same.
    package var opensWithAPart: Bool { openingWindow != (0, 1) }

    package var contrast: ResultContrast {
        let shown = window
        guard !resultColormap.isCyclic, adjustment.window != nil, shown != openingWindow else { return .automatic }
        return shown == (0, 1) ? .fullRange : .byHand
    }

    /// Auto goes back to the window the product opens with, Full Range shows every value. By hand is what moving a handle makes of it.
    package func setContrast(_ contrast: ResultContrast) {
        switch contrast {
        case .automatic: adjustment.window = nil
        case .fullRange: adjustment.window = .full
        case .byHand: break
        }
    }

    /// The button under the histogram: a window set by hand goes back to the one the result opens with, that one to every value.
    package func resetContrast() { setContrast(resetsToAutomatic ? .automatic : .fullRange) }
    package var resetsToAutomatic: Bool { contrast == .byHand && opensWithAPart }

    /// The window on the histogram's axis, which runs from the image's minimum to its maximum; a strain's scale runs from −max to max.
    /// On a diverging map one handle takes the other with it, so zero keeps the middle colour.
    package func handle(_ end: WritableKeyPath<(low: Float, high: Float), Float>) -> Float {
        guard let (axis, ends) = histogramAxis else { return window[keyPath: end] }
        let value = ends.low + (ends.high - ends.low) * Double(window[keyPath: end])
        return Float(min(max((value - axis.low) / (axis.high - axis.low), 0), 1))
    }

    package func moveHandle(_ end: WritableKeyPath<(low: Float, high: Float), Float>, to part: Float) {
        guard let (axis, ends) = histogramAxis else { return }
        let value = axis.low + (axis.high - axis.low) * Double(part)
        var moved = window
        moved[keyPath: end] = Float(min(max((value - ends.low) / (ends.high - ends.low), 0), 1))
        if resultColormap.isDiverging {
            // The handle's distance from zero, on both sides; never past the middle. A map with one bad fit far out opens with a narrow
            // window, and that one can be narrowed further too.
            let least = min(0.005, max((openingWindow.high - openingWindow.low) / 200, ResultLook.leastWindow / 2))
            let reach = max(abs(moved[keyPath: end] - 0.5), least)
            moved = (0.5 - reach, 0.5 + reach)
        }
        setWindow(moved)
    }

    private var histogramAxis: (axis: (low: Double, high: Double), ends: (low: Double, high: Double))? {
        guard let axis = resultExtremes, axis.high > axis.low, let ends = scaleEnds else { return nil }
        return (axis, ends)
    }

    /// The smallest and the largest value of the product on screen; nil for one without a finite value.
    package var resultExtremes: (low: Double, high: Double)? {
        let version = resultVersion
        guard let image = resultImage else { return nil }
        if let cache = extremesCache, cache.version == version { return cache.extremes }
        let extremes = ResultLook.extremes(of: image)
        extremesCache = (version, extremes)
        return extremes
    }

    /// The product's values in order, or a sample of a large map's.
    private var sortedValues: [Float] {
        let version = resultVersion
        guard let image = resultImage else { return [] }
        if let cache = sortedCache, cache.version == version { return cache.values }
        let values = ResultLook.sample(image)
        sortedCache = (version, values)
        return values
    }

    /// Every hand-set window and gamma goes: a new dataset.
    package func resetDisplay() {
        adjustments = [:]
        regionWindowCache = nil
    }

    /// The hand-set window and gamma of one kind of result go: a reconstruction whose next product has another range. A strain's stay.
    package func resetDisplay(of kind: String) { adjustments[kind] = nil }

    /// The region reference is an image of its own, not the product: it opens without its hot and dead pixels, as every image does.
    package func regionReferenceWindow(of image: FloatImage?, version: Int) -> (low: Float, high: Float) {
        guard let image else { return (0, 1) }
        if let cache = regionWindowCache, cache.version == version, cache.width == image.width, cache.height == image.height {
            return (cache.low, cache.high)
        }
        let window = ResultLook.of(kind: "acom_region_reference").window(of: image, colormap: .gray)
        regionWindowCache = (version, image.width, image.height, window.low, window.high)
        return window
    }

    /// The share of the points whose value lies outside the window, 0 to 1. For a quantity the bar says it: its ends then stand for
    /// every value beyond them.
    package var shareBeyondWindow: Double {
        let (low, high) = window
        guard (low, high) != (0, 1), let extremes = resultExtremes, let ends = scaleEnds else { return 0 }
        let span = ends.high - ends.low
        return ResultLook.shareBeyond(sortedValues, extremes: extremes, low: ends.low + span * Double(low), high: ends.low + span * Double(high))
    }

    /// The region reference is an image of its own, not the product `look` describes.
    private func scale(regionReference: Bool, colormap: ColormapKind) -> ResultLook.Scale {
        guard regionReference else { return look.scale(for: colormap) }
        return colormap.isDiverging ? .symmetric : .extremes
    }

    package func setBraggVectors(_ vectors: BraggVectors?, withoutRecipe: Bool = false) {
        braggVectors = vectors
        braggVectorsWithoutRecipe = vectors != nil && withoutRecipe
    }

    package func setBraggPeakCount(_ count: Int?) {
        braggPeakCount = count
    }

    package func setVirtualDiffractionPattern(_ pattern: DiffractionPattern?) {
        virtualDiffractionPattern = pattern
    }

    package func qualityField(for displayedProduct: DisplayedProduct?) -> ProductQualityField? {
        guard inspectQualityField else { return nil }
        return displayedProduct?.qualityFields.first
    }

    package func displayedValueRange(
        image: FloatImage?, version: Int, regionReference: Bool,
        colormap: ColormapKind, rangeLo: Float, rangeHi: Float
    ) -> (low: Double, high: Double)? {
        guard let image else { return nil }
        let scale = scale(regionReference: regionReference, colormap: colormap)
        let baseLow: Double
        let baseHigh: Double
        if let cache = resultValueRangeCache,
           cache.version == version,
           cache.regionReference == regionReference,
           cache.scale == scale {
            baseLow = cache.low
            baseHigh = cache.high
        } else {
            guard let ends = ResultLook.ends(ResultLook.extremes(of: image), scale: scale) else { return nil }
            (baseLow, baseHigh) = ends
            resultValueRangeCache = (
                version, regionReference, scale, baseLow, baseHigh
            )
        }
        let span = baseHigh - baseLow
        return (
            baseLow + span * Double(rangeLo),
            baseLow + span * Double(rangeHi)
        )
    }

    package func normalizedResultPixels(
        image: FloatImage?, version: Int, regionReference: Bool,
        colormap: ColormapKind
    ) -> [Float] {
        guard let image else { return [] }
        let scale = scale(regionReference: regionReference, colormap: colormap)
        if let cache = resultNormCache,
           cache.version == version,
           cache.regionReference == regionReference,
           cache.scale == scale {
            return cache.pixels
        }
        let pixels = ResultLook.normalized(image, scale: scale)
        resultNormCache = (
            version, regionReference, scale, pixels,
            pixels.contains { $0 < 0 }
        )
        return pixels
    }

    package func normalizedQualityPixels(
        field: ProductQualityField?, version: Int
    ) -> [Float] {
        guard let field else { return [] }
        if let cache = qualityNormCache,
           cache.version == version,
           cache.name == field.name {
            return cache.pixels
        }
        let pixels = field.image.normalized(symmetric: false)
        qualityNormCache = (version, field.name, pixels)
        return pixels
    }

    /// The quality field's smallest and largest value, for its bar. The pane asks at every step of a zoom.
    package func qualityValueRange(field: ProductQualityField?, version: Int) -> (low: Double, high: Double)? {
        guard let field else { return nil }
        if let cache = qualityRangeCache, cache.version == version, cache.name == field.name { return cache.range }
        let range = ResultLook.extremes(of: field.image)
        qualityRangeCache = (version, field.name, range)
        return range
    }

    package func displayedResultHasMaskedPixels(
        image: FloatImage?, version: Int, regionReference: Bool,
        colormap: ColormapKind
    ) -> Bool {
        guard image != nil else { return false }
        _ = normalizedResultPixels(
            image: image, version: version,
            regionReference: regionReference, colormap: colormap
        )
        return resultNormCache?.hasInvalid ?? false
    }
}
