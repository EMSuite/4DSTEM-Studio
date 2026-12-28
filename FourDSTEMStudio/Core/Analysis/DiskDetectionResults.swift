//
//  DiskDetectionResults.swift
//  What the disk detection finds: the peaks of a pattern and of a scan, and the counts that explain them.
//

import Foundation

/// One detected Bragg reflection, in detector pixels (x = column, y = row).
package nonisolated struct BraggPeak: Sendable {
    package var x: Float
    package var y: Float
    package var intensity: Float

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
    package nonisolated init(x: Float, y: Float, intensity: Float) {
        self.x = x
        self.y = y
        self.intensity = intensity
    }
}

/// Per-pattern selection funnel. These diagnostics explain a zero- or
/// low-peak preview without changing the py4DSTEM-compatible filter order.
package nonisolated struct DiskDetectionPatternDiagnostics: Sendable, Equatable {
    package let localMaximumCount: Int
    package let afterAbsoluteThresholdCount: Int
    package let afterRelativeThresholdCount: Int
    package let afterSpacingCount: Int
    package let acceptedCount: Int
    package let wasCountLimited: Bool
    package let relativeReferenceIntensity: Float?
    package let relativeReferenceWasAvailable: Bool
    package let correlationMaximum: Float
    /// Non-finite detector pixels replaced before correlation (D019) — so a
    /// pattern emptied by bad pixels is not mistaken for vacuum.
    package var nonFinitePixelCount = 0
    /// Set when the kit refused the pattern (`CuboBraggError`, for instance a refinement that was not finite): the empty peak list
    /// and zero funnel then mean "the detector failed here", not "nothing was found" (the D019 failure, an emptied pattern
    /// mistaken for vacuum).
    package var detectionFailure: String? = nil

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
    package nonisolated init(localMaximumCount: Int, afterAbsoluteThresholdCount: Int, afterRelativeThresholdCount: Int, afterSpacingCount: Int, acceptedCount: Int, wasCountLimited: Bool, relativeReferenceIntensity: Float?, relativeReferenceWasAvailable: Bool, correlationMaximum: Float) {
        self.localMaximumCount = localMaximumCount
        self.afterAbsoluteThresholdCount = afterAbsoluteThresholdCount
        self.afterRelativeThresholdCount = afterRelativeThresholdCount
        self.afterSpacingCount = afterSpacingCount
        self.acceptedCount = acceptedCount
        self.wasCountLimited = wasCountLimited
        self.relativeReferenceIntensity = relativeReferenceIntensity
        self.relativeReferenceWasAvailable = relativeReferenceWasAvailable
        self.correlationMaximum = correlationMaximum
    }
}

package nonisolated struct DiskDetectionPatternResult: Sendable {
    package let peaks: [BraggPeak]
    package let diagnostics: DiskDetectionPatternDiagnostics

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
    package nonisolated init(peaks: [BraggPeak], diagnostics: DiskDetectionPatternDiagnostics) {
        self.peaks = peaks
        self.diagnostics = diagnostics
    }
}

package nonisolated struct DiskDetectionScanSummary: Sendable, Equatable {
    package let positionCount: Int
    package let totalPeakCount: Int
    package let minimumPeakCount: Int
    package let medianPeakCount: Double
    package let maximumPeakCount: Int
    package let zeroPeakPositionCount: Int
    /// Positions whose returned count equals the configured ceiling. The
    /// aggregate vectors cannot distinguish an exact count from truncation;
    /// per-pattern diagnostics use `wasCountLimited` when that distinction is
    /// available.
    package let atMaximumPositionCount: Int
    /// The thresholds the run used, so a warning can name the one that is
    /// most likely holding peaks back instead of saying "thresholds".
    package let parameters: DiskDetectionParams?
    /// Positions where the detector failed (counted inside `zeroPeakPositionCount`, but not vacuum).
    package let failedPositionCount: Int

    package init(vectors: BraggVectors, maximumPeaks: Int, parameters: DiskDetectionParams? = nil) {
        self.parameters = parameters
        failedPositionCount = vectors.failedPatternCount
        let counts = vectors.peaks.map(\.count).sorted()
        positionCount = counts.count
        totalPeakCount = counts.reduce(0, +)
        minimumPeakCount = counts.first ?? 0
        maximumPeakCount = counts.last ?? 0
        zeroPeakPositionCount = counts.filter { $0 == 0 }.count
        atMaximumPositionCount = counts.filter { $0 >= maximumPeaks }.count
        if counts.isEmpty {
            medianPeakCount = 0
        } else if counts.count.isMultiple(of: 2) {
            medianPeakCount = Double(counts[counts.count / 2 - 1] + counts[counts.count / 2]) / 2
        } else {
            medianPeakCount = Double(counts[counts.count / 2])
        }
    }

    package var warnings: [String] {
        guard positionCount > 0 else { return ["No scan positions were evaluated."] }
        var result: [String] = []
        if failedPositionCount > 0 {
            result.append("Detection failed at \(failedPositionCount) of \(positionCount) scan positions (a peak refinement was not finite); those positions are empty because the detector failed, not because they hold no disks.")
        }
        if zeroPeakPositionCount * 2 > positionCount {
            result.append("More than half of scan positions contain no accepted peaks; inspect the kernel and intensity thresholds.")
        }
        if atMaximumPositionCount * 10 > positionCount {
            result.append("More than 10% of scan positions reached the maximum-peak limit; raise the limit and rerun to check for truncation.")
        }
        if medianPeakCount <= 1 {
            result.append(onePeakWarning)
        }
        return result
    }

    /// One accepted peak per pattern is what a too-strict relative threshold
    /// looks like: with `relativeToPeak` 0 every maximum is held to a fraction
    /// of the BRIGHTEST correlation peak, which is the central beam whenever
    /// it is in the pattern, and a specimen whose disks are weaker than that
    /// fraction keeps only the beam (WS₂: disks at ~0.2 % of the beam against
    /// the shipped 0.5 %, open item 2026-09-05). The text names the threshold
    /// and the reference so the reader reaches for the right knob; it does not
    /// claim to know which filter removed the peaks — the per-pattern funnel
    /// in the Bragg panel does that.
    private var onePeakWarning: String {
        let lead = "The median pattern contains at most one accepted peak."
        guard let p = parameters, p.minRelativeIntensity > 0 else {
            return lead + " Min peak spacing or the edge boundary may be too restrictive for lattice analysis."
        }
        let percent = String(format: "%.3g %%", Double(p.minRelativeIntensity) * 100)
        let reference: String
        if p.relativeToPeak == 0 {
            reference = "the brightest peak — the central beam when it is in the pattern — so every disk weaker than that fraction of the beam is rejected. Lower Min relative intensity, or set Relative to peak to 1 to measure against the brightest disk instead"
        } else {
            reference = "the \(ordinal(p.relativeToPeak + 1))-brightest peak; disks weaker than that fraction of it are rejected. Lower Min relative intensity"
        }
        return lead + " Min relative intensity \(percent) is measured against \(reference). Min peak spacing (\(String(format: "%.0f", p.minPeakSpacing)) px) and the edge boundary can also remove peaks."
    }

    private func ordinal(_ n: Int) -> String {
        switch n {
        case 2: return "second"
        case 3: return "third"
        default: return "\(n)th"
        }
    }
}

/// Detected peaks for every scan position, row-major [ry][rx].
package nonisolated struct BraggVectors: Sendable {
    package let scanWidth: Int
    package let scanHeight: Int
    package let peaks: [[BraggPeak]]              // count == scanWidth * scanHeight
    package let detectionProvenance: [String: String]
    /// Scan positions whose detection the kit refused (their entry in `peaks` is empty because the detector failed, not because the
    /// pattern holds no disks). Zero for vectors that were loaded or built elsewhere.
    package let failedPatternCount: Int

    package init(
        scanWidth: Int, scanHeight: Int, peaks: [[BraggPeak]],
        detectionProvenance: [String: String] = [:],
        failedPatternCount: Int = 0
    ) {
        self.scanWidth = scanWidth
        self.scanHeight = scanHeight
        self.peaks = peaks
        self.detectionProvenance = detectionProvenance
        self.failedPatternCount = failedPatternCount
    }

    package var totalPeakCount: Int { peaks.reduce(0) { $0 + $1.count } }

    /// Vectors for calibrated scientific analysis. Raw detector coordinates
    /// remain stored for overlays and py4DSTEM `_v_uncal` export. Per-position
    /// origins are first collapsed onto `referenceOrigin`, then py4DSTEM's
    /// ellipse matrix is applied in its native qx/qy axis convention.
    package nonisolated func calibrated(
        with calibration: Calibration,
        referenceOrigin: (x: Float, y: Float),
        positions: [Int]? = nil
    ) -> BraggVectors {
        let origins = calibration.origin
        let canUseMaps = origins?.width == scanWidth
            && origins?.height == scanHeight
            && origins?.fittedX.count == peaks.count
            && origins?.fittedY.count == peaks.count
        guard canUseMaps || calibration.hasEllipse else { return self }

        var transformed = peaks
        let selectedPositions = positions ?? Array(transformed.indices)
        for scan in selectedPositions where transformed.indices.contains(scan) {
            let localX = canUseMaps ? origins!.fittedX[scan] : referenceOrigin.x
            let localY = canUseMaps ? origins!.fittedY[scan] : referenceOrigin.y
            for peak in transformed[scan].indices {
                let raw = transformed[scan][peak]
                let offset = calibration.ellipseCorrectedOffset(
                    dx: raw.x - localX, dy: raw.y - localY
                )
                transformed[scan][peak].x = referenceOrigin.x + offset.x
                transformed[scan][peak].y = referenceOrigin.y + offset.y
            }
        }
        return BraggVectors(
            scanWidth: scanWidth, scanHeight: scanHeight, peaks: transformed,
            detectionProvenance: detectionProvenance,
            failedPatternCount: failedPatternCount   // an empty position stays a failed one after calibration (mac4DSTEM#302)
        )
    }

    /// Bragg vector map: intensity-weighted 2D histogram of all peak
    /// positions in detector space (bilinear deposition, py4DSTEM's
    /// add_to_2D_array_from_floats).
    package func map(qy: Int, qx: Int) -> FloatImage {
        var out = [Float](repeating: 0, count: qy * qx)
        for positionPeaks in peaks {
            for p in positionPeaks {
                let x0 = Int(p.x.rounded(.down)), y0 = Int(p.y.rounded(.down))
                let fx = p.x - Float(x0), fy = p.y - Float(y0)
                for (xi, yi, w) in [(x0, y0, (1 - fx) * (1 - fy)),
                                    (x0 + 1, y0, fx * (1 - fy)),
                                    (x0, y0 + 1, (1 - fx) * fy),
                                    (x0 + 1, y0 + 1, fx * fy)] {
                    if xi >= 0, xi < qx, yi >= 0, yi < qy {
                        out[yi * qx + xi] += w * p.intensity
                    }
                }
            }
        }
        return FloatImage(width: qx, height: qy, pixels: out)
    }
}
