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
    package private(set) var product: DisplayedProduct? {
        didSet { productNumber &+= 1 }
    }

    /// Counts the pictures shown, so a save can name the one it wrote. A picture's own words do not name it: an image dragged with the
    /// aperture carries the same ones from frame to frame.
    package private(set) var productNumber = 0
    /// The number of the picture the last save put into the session file.
    package var savedProductNumber: Int?
    /// Whether the picture on screen is one of the file's: read from it, or written to it and not replaced since.
    package var showsSavedPicture: Bool {
        product?.origin == .restoredFromSidecar || savedProductNumber == productNumber
    }

    package var resultColormap: ColormapKind = .viridis {
        didSet { resultVersion &+= 1 }
    }
    package var displayRangeLo: Float = 0
    package var displayRangeHi: Float = 1
    package var resultGamma: Float = 1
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
    /// Counted up whenever the window's disks are others: which map was made from the ones it holds now (#576).
    @ObservationIgnored package private(set) var braggVectorsRevision = 0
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
        (version: Int, regionReference: Bool, symmetric: Bool,
         low: Double, high: Double)?
    @ObservationIgnored private var resultNormCache:
        (version: Int, regionReference: Bool, symmetric: Bool,
         pixels: [Float], hasInvalid: Bool)?
    @ObservationIgnored private var qualityNormCache:
        (version: Int, name: String, pixels: [Float])?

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
    }

    /// The common publication order: store the new product, then invalidate.
    package func publish(_ product: DisplayedProduct) {
        self.product = product
        resultVersion &+= 1
    }

    package func bumpResultVersion() {
        resultVersion &+= 1
    }

    /// A fresh window's starting colormap (`AppState.init`,
    /// `Session/AppPreferences.swift`'s `mapColormap`) is set before any
    /// product exists, so it must not look like a display change to a
    /// version-gated cache. `resultColormap`'s own `didSet` bumps
    /// `resultVersion` on every assignment (it has to, for a real change
    /// mid-session); this restores whatever version was already current so
    /// the one-time seed is invisible to it. Pinned by
    /// `ResultPresentationSeamTests.testAppStatePublicationUsesTheOwnerAndKeepsTheVersionContract`,
    /// which asserts `resultVersion == 1` after exactly one `publish`.
    package func seedInitialColormap(_ colormap: ColormapKind) {
        let priorVersion = resultVersion
        resultColormap = colormap
        resultVersion = priorVersion
    }

    package func setBraggVectors(_ vectors: BraggVectors?, withoutRecipe: Bool = false) {
        braggVectors = vectors
        braggVectorsRevision += 1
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
        let symmetric = colormap.isDiverging
        let baseLow: Double
        let baseHigh: Double
        if let cache = resultValueRangeCache,
           cache.version == version,
           cache.regionReference == regionReference,
           cache.symmetric == symmetric {
            baseLow = cache.low
            baseHigh = cache.high
        } else {
            let (rawLow, rawHigh) = image.minMax
            guard rawLow.isFinite, rawHigh.isFinite else { return nil }
            if symmetric {
                let magnitude = Double(max(abs(rawLow), abs(rawHigh)))
                baseLow = -magnitude
                baseHigh = magnitude
            } else {
                baseLow = Double(rawLow)
                baseHigh = Double(rawHigh)
            }
            resultValueRangeCache = (
                version, regionReference, symmetric, baseLow, baseHigh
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
        let symmetric = colormap.isDiverging
        if let cache = resultNormCache,
           cache.version == version,
           cache.regionReference == regionReference,
           cache.symmetric == symmetric {
            return cache.pixels
        }
        let pixels = image.normalized(symmetric: symmetric)
        resultNormCache = (
            version, regionReference, symmetric, pixels,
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
