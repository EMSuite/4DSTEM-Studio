//
//  DiskDetection.swift
//  Role: Bragg disk detection — the workhorse of 4DSTEM crystallography.
//        Port of py4DSTEM's find_Bragg_disks pipeline per pattern:
//
//   (1) hybrid cross-correlation with the probe kernel:
//         m  = FFT(pattern) · conj(FFT(kernel))
//         cc = |m|^p · exp(i·arg m)  =  m · |m|^(p−1)     (p = corrPower)
//         CC = max(Re(IFFT(cc)), 0)
//   (2) maxima of CC (optionally Gaussian-smoothed by sigmaCC), via strict
//       8-neighbor comparison (get_maxima_2D)
//   (3) the filter cascade: absolute / relative intensity, edge boundary,
//       min spacing (keep-brighter), max count
//   (4) subpixel refinement: parabolic ('poly'), or DFT-upsampled matrix-
//       multiply correlation ('multicorr', Guizar-Sicairos et al.) on the
//       UNsmoothed complex correlation — needed for strain-grade precision.
//
//  Coordinates: peaks are (x = detector column, y = row), app convention.
//  py4DSTEM's (qx, qy) has x as the row axis — translated here, nowhere else.
//
//  Steps (1)-(4) are CuboKit's (CuboBragg 0.6.0, Float32 `BraggPrecision.single`);
//  `DiskDetector` below maps the app's controls onto it. The full-scan pass is the kit's (`BraggDisks.detectAll`, CuboKit 0.7.0: bounded scan-row tiles, every core on a tile's patterns; `TiledDiskDetection.swift`). multicorr is
//  the default, as in py4DSTEM. Detect All over a scan, measured 2026-11-12: 3,072 patterns of 128 px in 0.3 s against
//  0.1 s with poly; 160,000 patterns of 66 px in 9.7 s against 5.4 s.
//

import Foundation
import CuboBragg
import CuboVirtual

// MARK: - DiskDetector

/// The app's detector: a facade over CuboKit's `CuboBragg.BraggDetector` (CuboKit 0.6.0), which owns the correlation,
/// the maxima, the filter cascade and both subpixel refinements. This type keeps the app's vocabulary (`DiskDetectionParams`,
/// x = column, Float peaks, `DiskDetectionPatternDiagnostics`) and the learned detector's two entries (`correlation`,
/// `refine`). The kit's detector is `Sendable` and keeps one scratch per concurrent caller, so one `DiskDetector` may serve
/// several threads; the full-scan pass is the kit's own and does not use this facade.
///
/// Precision: Float32 (`BraggPrecision.single`, as the former in-app detector computed) on a detector size vDSP's DFT
/// supports and at `corrPower` of 0.5 or more; otherwise the kit's Double path. Phase correlation (`corrPower` near 0) is
/// not held in Float32 (CuboKit `docs/bragg.md`, moves a peak by up to 11 px), and an unsupported size is refused by
/// `.single`. DEVIATION from the former detector: it ran Float32 everywhere; Double is more exact where it is used.
///
/// The kit refuses a peak whose parabola or matrix DFT is not finite (`CuboBraggError.nonFiniteRefinement`); the former
/// detector kept the integer position and the kit has no option to. Such a pattern yields no peaks and a zero funnel, and says
/// why: `DiskDetectionPatternDiagnostics.detectionFailure` is set, a full scan counts these in `BraggVectors.failedPatternCount`
/// and `DiskDetectionScanSummary` warns, so a failed pattern is never read as vacuum.
package nonisolated final class DiskDetector {

    private let detector: BraggDetector
    private let qx: Int, qy: Int          // detector dims

    /// The kit's kernel image for the app's probe kernel; nil when the kernel is not on the detector's own grid (the kit's
    /// detector needs it) or is refused. The full-scan pass and the facade both build it here.
    package static func kitKernel(_ kernel: ProbeKernel) -> CuboVirtual.DetectorImage? {
        guard kernel.px == kernel.qx, kernel.py == kernel.qy else { return nil }
        return try? CuboVirtual.DetectorImage(
            detectorRows: kernel.qy, detectorColumns: kernel.qx,
            values: kernel.kernel.map(Double.init), path: .cpu)
    }

    package init?(kernel: ProbeKernel) {
        guard let image = Self.kitKernel(kernel), let detector = try? BraggDetector(kernel: image) else { return nil }
        self.detector = detector
        self.qx = kernel.qx; self.qy = kernel.qy
    }

    /// The kit's options for these controls: the app's variants on (neighbour-median fill, multicorr peaks left in
    /// correlation order), every field from `params`. The same options serve the single-pattern facade below and the
    /// full-scan pass (`DiskDetection.detectAll(data:)`, `BraggDisks.detectAll`).
    package static func kitOptions(_ params: DiskDetectionParams, qy: Int, qx: Int) -> BraggDiskOptions {
        var o = BraggDiskOptions.mac4DSTEM
        o.correlationPower = Double(params.corrPower)
        o.patternSigma = Double(params.sigmaDP)
        o.correlationSigma = Double(params.sigmaCC)
        switch params.subpixel {
        case .pixel: o.subpixel = .pixel
        case .poly: o.subpixel = .parabolic
        // DEVIATION: the kit refuses an upsample factor of 2 or less for multicorr (py4DSTEM would produce NaN or an error there);
        // the former in-app detector skipped the refinement, so this facade runs the parabolic refinement instead, silently, and
        // the peaks are the 'Parabolic' ones. The parameter validation (`validationIssues`) refuses this combination before a scan
        // or a preview starts; only a direct caller reaches it. Pinned by DiskDetectorKitTests.
        case .multicorr: o.subpixel = params.upsampleFactor > 2 ? .multicorr : .parabolic
        }
        o.upsampleFactor = params.upsampleFactor
        o.minimumAbsoluteIntensity = Double(params.minAbsoluteIntensity)
        o.minimumRelativeIntensity = Double(params.minRelativeIntensity)
        o.relativeToPeak = params.relativeToPeak
        o.relativeReferenceMinimumRadius = Double(params.relativeReferenceMinimumRadiusPx)
        o.minimumPeakSpacing = Double(params.minPeakSpacing)
        o.edgeBoundary = params.edgeBoundary
        o.maximumPeaks = params.maxNumPeaks
        o.precision = BraggDetector.supportsSinglePrecision(detectorRows: qy, detectorColumns: qx) && params.corrPower >= 0.5
            ? .single : .double
        return o
    }

    private func options(_ params: DiskDetectionParams) -> BraggDiskOptions {
        Self.kitOptions(params, qy: qy, qx: qx)
    }

    // MARK: Detection (one pattern)

    /// Detect Bragg disks in one [qy * qx] pattern.
    package func detect(pattern: UnsafePointer<Float>, params: DiskDetectionParams) -> [BraggPeak] {
        detectWithDiagnostics(pattern: pattern, params: params).peaks
    }

    /// Detect one pattern and retain the complete acceptance funnel for UI
    /// diagnostics. The numerical path is identical to `detect`.
    package func detectWithDiagnostics(
        pattern: UnsafePointer<Float>, params: DiskDetectionParams
    ) -> DiskDetectionPatternResult {
        let buffer = UnsafeBufferPointer(start: pattern, count: qy * qx)
        let peaks: [CuboBragg.BraggPeak], funnel: BraggFunnel
        do {
            (peaks, funnel) = try detector.detectWithFunnel(buffer, options: options(params))
        } catch {
            var failed = DiskDetectionPatternDiagnostics(
                localMaximumCount: 0, afterAbsoluteThresholdCount: 0, afterRelativeThresholdCount: 0,
                afterSpacingCount: 0, acceptedCount: 0, wasCountLimited: false, relativeReferenceIntensity: nil,
                relativeReferenceWasAvailable: params.minRelativeIntensity == 0, correlationMaximum: 0)
            failed.detectionFailure = error.localizedDescription
            return DiskDetectionPatternResult(peaks: [], diagnostics: failed)
        }
        var diagnostics = DiskDetectionPatternDiagnostics(
            localMaximumCount: funnel.localMaximumCount,
            afterAbsoluteThresholdCount: funnel.afterAbsoluteCutCount,
            afterRelativeThresholdCount: funnel.afterRelativeCutCount,
            afterSpacingCount: funnel.afterSpacingCount,
            acceptedCount: funnel.acceptedCount,
            wasCountLimited: funnel.wasCountLimited,
            relativeReferenceIntensity: funnel.relativeReferenceIntensity.map { Float($0) },
            relativeReferenceWasAvailable: funnel.relativeReferenceWasAvailable,
            correlationMaximum: Float(funnel.correlationMaximum))
        diagnostics.nonFinitePixelCount = funnel.nonFinitePixelCount
        return DiskDetectionPatternResult(
            peaks: peaks.map { BraggPeak(x: Float($0.column), y: Float($0.row), intensity: Float($0.intensity)) },
            diagnostics: diagnostics)
    }

    /// Convenience for [Float] input (live single-pattern path).
    package func detect(pattern: [Float], params: DiskDetectionParams) -> [BraggPeak] {
        precondition(pattern.count == qy * qx)
        return pattern.withUnsafeBufferPointer { detect(pattern: $0.baseAddress!, params: params) }
    }

    package func detectWithDiagnostics(
        pattern: [Float], params: DiskDetectionParams
    ) -> DiskDetectionPatternResult {
        precondition(pattern.count == qy * qx)
        return pattern.withUnsafeBufferPointer {
            detectWithDiagnostics(pattern: $0.baseAddress!, params: params)
        }
    }

    // MARK: Learned candidates (v3-plan §3a step 4, 2026-09-07)

    /// The edge-rule margin of each side of a frame, in pixels (`refine`).
    package struct EdgeMargins: Sendable {
        package let left: Int, right: Int, top: Int, bottom: Int
        package init(left: Int, right: Int, top: Int, bottom: Int) { self.left = left; self.right = right; self.top = top; self.bottom = bottom }
    }

    /// A disk-centre proposal from the learned detector: a pixel and the net's score.
    package struct Candidate: Sendable {
        package let x: Int, y: Int, score: Float
        package init(x: Int, y: Int, score: Float) { self.x = x; self.y = y; self.score = score }
    }

    /// Stage 1 alone, on the [qy * qx] detector grid: the real cross-correlation
    /// (`max(Re(IFFT), 0)`, the learned detector's third input channel — it must
    /// equal `simulate.cross_correlation`) and its sigmaCC-smoothed copy (the
    /// surface the classical maxima are found and refined on).
    package func correlation(
        pattern: UnsafePointer<Float>, params: DiskDetectionParams
    ) -> (raw: [Float], smoothed: [Float]) {
        // The parameters are validated before any caller gets here, so the kit cannot refuse; if it ever does, the surfaces are
        // zero (an empty input channel), which `correlationChecked` reports instead.
        (try? correlationChecked(pattern: pattern, params: params))
            ?? ([Float](repeating: 0, count: qy * qx), [Float](repeating: 0, count: qy * qx))
    }

    /// `correlation`, but a kit error (an invalid option, a smoothing failure) is thrown, not turned into zero surfaces.
    package func correlationChecked(
        pattern: UnsafePointer<Float>, params: DiskDetectionParams
    ) throws -> (raw: [Float], smoothed: [Float]) {
        let o = options(params)
        let values = UnsafeBufferPointer(start: pattern, count: qy * qx).map(Double.init)
        let image = try CuboVirtual.DetectorImage(detectorRows: qy, detectorColumns: qx, values: values, path: .cpu)
        let raw = try detector.correlate(image, options: o).real
        let smoothed = o.correlationSigma > 0
            ? try CuboVirtual.GaussianFilter(sigma: o.correlationSigma).apply(raw, rows: qy, columns: qx, edge: .reflect)
            : raw
        return (raw.map { Float($0) }, smoothed.map { Float($0) })
    }

    /// Refine learned candidates the way the classical maxima are refined, on the
    /// [qy * qx] smoothed correlation from `correlation(pattern:params:)`: snap each
    /// candidate to the correlation's maximum within ±2 px (the net's peak is not the
    /// correlation's) and REQUIRE that pixel to be an 8-neighbour local maximum — a
    /// candidate the correlation does not confirm is rejected (Gate B 2026-09-07: without
    /// this, py4DSTEM's parabola evaluated on a flank fabricated positions up to 28 px off,
    /// and the Python reference agreed because it shared the defect); then the same
    /// parabolic sub-pixel step and bilinear intensity as the classical path (`polyRefine`),
    /// the edge boundary on the refined position, non-maximum suppression at
    /// `minPeakSpacing` by NET score, and the `maxNumPeaks` cap. No correlation-relative
    /// intensity cut: that is the cut that drops the faint disks the net is for. Mirrors
    /// `evaluate.refine` + `evaluate.accept` in archived tools/disk-detector/evaluate.py (the Python reference the
    /// Swift fixture test compares against; Python has no cap).
    ///
    /// DEVIATION from py4DSTEM `get_maxima_2D` (preprocess/utils.py), on purpose — the
    /// candidates come from the net, not from an exhaustive maxima search: (1) the maxima
    /// are the net's picks snapped to the correlation, not every correlation maximum;
    /// (2) the order is snap → parabola → edge rule → spacing → cap, where py4DSTEM applies
    /// the edge rule and the spacing on the integer maxima before the parabola; (3) the
    /// edge rule tests the REFINED position, py4DSTEM the integer pixel; (4) the spacing
    /// suppression ranks by the net's score, py4DSTEM by correlation intensity. Shared with
    /// py4DSTEM: the parabola is only evaluated at a local maximum (so |shift| ≤ 0.5 px),
    /// the `<` spacing test, the cap keeps the highest-ranked.
    ///
    /// `edgeMargins` (D004, 2026-09-29): the edge rule per side, for a window of a larger detector, whose
    /// sides on the detector's own edge keep `edgeBoundary` and whose sides on a neighbouring window take the
    /// margin `LearnedDiskDetector.edgeMargins` computes. `nil` (every caller but the windowed learned scan) is
    /// `edgeBoundary` on all four sides, the rule this function always had.
    package func refine(
        candidates: [Candidate], smoothedCorrelation ar: [Float], params: DiskDetectionParams,
        edgeMargins: EdgeMargins? = nil
    ) -> [BraggPeak] {
        precondition(ar.count == qy * qx)
        let eb = Float(params.edgeBoundary)
        let mLeft = edgeMargins.map { Float($0.left) } ?? eb, mRight = edgeMargins.map { Float($0.right) } ?? eb
        let mTop = edgeMargins.map { Float($0.top) } ?? eb, mBottom = edgeMargins.map { Float($0.bottom) } ?? eb
        var accepted: [(peak: BraggPeak, score: Float)] = []
        accepted.reserveCapacity(candidates.count)
        for cand in candidates {
            // snap: the maximum of the 5x5 window, clipped one pixel inside the grid
            let rs = max(cand.y - 2, 1), re = min(cand.y + 3, qy - 1)
            let cs = max(cand.x - 2, 1), ce = min(cand.x + 3, qx - 1)
            guard rs < re, cs < ce else { continue }
            var by = rs, bx = cs, best = -Float.greatestFiniteMagnitude
            for y in rs..<re { for x in cs..<ce where ar[y * qx + x] > best { best = ar[y * qx + x]; by = y; bx = x } }
            // py4DSTEM's precondition: the parabola is evaluated only AT a local maximum
            let c = by * qx + bx
            var isMaximum = true
            for dy in -1...1 where isMaximum {
                for dx in -1...1 where !(dx == 0 && dy == 0) {
                    if ar[c + dy * qx + dx] > best { isMaximum = false; break }
                }
            }
            guard isMaximum else { continue }
            let ix0 = ar[c], ix1 = ar[c + 1], ix1_ = ar[c - 1], iy1 = ar[c + qx], iy1_ = ar[c - qx]
            let dx = (ix1 - ix1_) / (4 * ix0 - 2 * ix1 - 2 * ix1_)
            let dy = (iy1 - iy1_) / (4 * ix0 - 2 * iy1 - 2 * iy1_)
            let x = Float(bx) + (dx.isFinite ? dx : 0), y = Float(by) + (dy.isFinite ? dy : 0)
            guard x >= mLeft, x < Float(qx) - mRight, y >= mTop, y < Float(qy) - mBottom else { continue }
            // bilinear intensity at the refined position (as polyRefine reports it)
            let x0 = Int(x.rounded(.down)), y0 = Int(y.rounded(.down))
            let x1 = min(x0 + 1, qx - 1), y1 = min(y0 + 1, qy - 1)
            let fx = x - Float(x0), fy = y - Float(y0)
            let intensity = (1 - fx) * (1 - fy) * ar[y0 * qx + x0] + fx * (1 - fy) * ar[y0 * qx + x1]
                + (1 - fx) * fy * ar[y1 * qx + x0] + fx * fy * ar[y1 * qx + x1]
            accepted.append((BraggPeak(x: x, y: y, intensity: intensity), cand.score))
        }
        accepted.sort { $0.score > $1.score }
        var kept: [(peak: BraggPeak, score: Float)] = []
        outer: for a in accepted {
            for k in kept {
                let dx = a.peak.x - k.peak.x, dy = a.peak.y - k.peak.y
                if (dx * dx + dy * dy).squareRoot() < params.minPeakSpacing { continue outer }
            }
            kept.append(a)
            if kept.count >= params.maxNumPeaks { break }
        }
        return kept.map(\.peak)
    }

}
