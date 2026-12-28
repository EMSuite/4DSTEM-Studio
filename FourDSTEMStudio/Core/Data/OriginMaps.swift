//
//  OriginMaps.swift
//  The beam position at every scan position, and its conversion from py4DSTEM's axes.
//

import Foundation

/// Per-scan-position position of the unscattered beam, in detector pixels.
package nonisolated struct OriginMaps: Sendable {
    package let width: Int
    package let height: Int

    /// Raw per-pattern measurement, when available. py4DSTEM files can carry
    /// fitted qx0/qy0 arrays without the corresponding measured arrays.
    package let measuredX: [Float]?
    package let measuredY: [Float]?

    /// Smooth fit of the measurement. Analyses use the fitted origin when available.
    package var fittedX: [Float]
    package var fittedY: [Float]

    /// Fraction of scan positions the robust fit EXCLUDED, or nil when the maps
    /// did not come from one — imported py4DSTEM maps and file/session origins
    /// carry no trimming history, and inventing 0 for them would claim a
    /// robustness nobody performed. // v2 S13
    ///
    /// The release owner's decision, 2026-08-28: a trimmed calibration is
    /// ADMITTED and this number is carried *on the product*, because accuracy
    /// of the fitted origin outranks coverage of the input measurements and the
    /// fraction is disclosure rather than an apology
    /// (archived `docs/q-calibration-design.md` §6a).
    package var excludedFraction: Float?

    /// RMS(measured − fitted) over the positions the robust fit KEPT.
    ///
    /// **Not interchangeable with `rmsResidual`**, which is over ALL positions.
    /// Trimming removes the largest residuals by construction, so this number
    /// is guaranteed to be the smaller one and comparing *it* to a full-scan
    /// threshold would be circular. Measured on `Particle_1…bin8`: 2.19 px here
    /// against 18.47 px full-scan for the same trimmed fit (S12 §1.2). The
    /// gate reads this one deliberately — see `originFitIsSane`. // v2 S13
    package var robustResidual: Float?

    /// Per-position validity of the fitted origin: `true` where the robust trim
    /// KEPT this scan position's measurement, `false` where it excluded it as an
    /// outlier (the fitted origin is then interpolated from the surface the kept
    /// positions define — every position still has a fitted value). This is
    /// exactly `OriginCalibration.TrimmedFit.kept`, so `excludedFraction` is
    /// `1 - trueCount / count` of it: the two are carried together and must not
    /// disagree.
    ///
    /// `nil` under the same contract as `excludedFraction` (v3.1, ADR 033): an
    /// imported py4DSTEM map, a file/session origin, or a re-referenced map has
    /// no trim history, and inventing an all-`true` mask would claim a
    /// robustness nobody performed. Disclosure only - no analysis gates on it;
    /// it turns the admit-with-fraction decision (2026-08-28,
    /// `q-calibration-design.md` §6a) from a scalar into the spatial map that
    /// origin-fit hole (c) needs. Not yet written to the sidecar - the wire
    /// format is the owner's (plan §8), so a restored session reads `nil`.
    package var originValidity: [Bool]?

    /// How far, at most, the background inside the origin window can have
    /// pulled each measured origin toward where its search started, in
    /// detector pixels (`OriginCalibration.windowPull`). The gate reads it:
    /// see `originFitIsSane`. `nil` when the maps did not come from this
    /// app's centre-of-mass run (an imported py4DSTEM map, a Friedel run, a
    /// session saved before the session file carried it): unknown, never
    /// refused.
    package var windowPullBoundPixels: Float?

    /// Whether a beam stop covers the direct beam, read on the mean pattern by
    /// a centre-of-mass run (`OriginCalibration.beamStop`). `true` refuses
    /// these maps: their origins are the centre of what surrounds the stop.
    /// `nil` when not read (an imported map, a Friedel run, a session file):
    /// unknown, never refused.
    package var beamStopCoversBeam: Bool?

    /// When a centre-of-mass run found a beam stop it also tried the Friedel
    /// origin (`OriginMethod.friedel`) on the same cube: this is that fit's
    /// RMS residual over every scan position, in detector pixels. `nil` when
    /// it was not tried or could not be measured. The refusal offers the
    /// Friedel method only when it is at most
    /// `Calibration.friedelFallbackResidualLimitPixels`.
    package var friedelFallbackResidualPixels: Float?

    /// How the per-position origins were measured (`OriginCalibration.tiledRun`'s
    /// `originMethod`). A Friedel run faces the same 1 px residual limit as the
    /// fallback (`Calibration.originFriedelResidualIsAcceptable`). `nil` when not
    /// known (an imported map, a session saved before 2026-10-31): judged by
    /// the probe-radius residual alone.
    package var measuredByFriedel: Bool?

    /// The scan positions the surface was fitted over when the user chose a region (py4DSTEM's `fit_origin(mask=)`, #452), row by row;
    /// nil for a fit over the whole scan. The measured origins outside it are known not to be the beam (a particle on vacuum), so they
    /// are not evidence about the fit: `rmsResidual` reads the region only.
    package var fitRegion: [Bool]?
    /// How many positions `fitRegion` holds; nil for a fit over the whole scan.
    package var fitRegionCount: Int? { fitRegion.map { $0.reduce(0) { $0 + ($1 ? 1 : 0) } } }

    /// RMS of measured minus fitted origins, over EVERY scan position the fit was asked to describe: the whole scan, or `fitRegion`.
    /// The positions the robust trim left out count too.
    package var rmsResidual: Float? {
        guard let measuredX, let measuredY,
              measuredX.count == fittedX.count,
              measuredY.count == fittedY.count,
              !measuredX.isEmpty else { return nil }
        let region = fitRegion.flatMap { $0.count == measuredX.count ? $0 : nil }

        var accumulator = 0.0, count = 0   // Double, as in `Calibration.meanOrigin`
        for index in measuredX.indices where region?[index] ?? true {
            let dx = Double(measuredX[index]) - Double(fittedX[index])
            let dy = Double(measuredY[index]) - Double(fittedY[index])
            accumulator += dx * dx + dy * dy
            count += 1
        }
        return count == 0 ? nil : Float((accumulator / Double(count)).squareRoot())
    }

    /// Fitted origins interleaved as [x0, y0, x1, y1, ...].
    package var interleavedFitted: [Float] {
        var output = [Float](repeating: 0, count: fittedX.count * 2)
        for index in 0..<fittedX.count {
            output[2 * index] = fittedX[index]
            output[2 * index + 1] = fittedY[index]
        }
        return output
    }

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
    package nonisolated init(width: Int, height: Int, measuredX: [Float]?, measuredY: [Float]?, fittedX: [Float], fittedY: [Float], excludedFraction: Float? = nil, robustResidual: Float? = nil, originValidity: [Bool]? = nil, windowPullBoundPixels: Float? = nil, beamStopCoversBeam: Bool? = nil, friedelFallbackResidualPixels: Float? = nil, measuredByFriedel: Bool? = nil, fitRegion: [Bool]? = nil) {
        self.fitRegion = fitRegion
        self.windowPullBoundPixels = windowPullBoundPixels
        self.measuredByFriedel = measuredByFriedel
        self.beamStopCoversBeam = beamStopCoversBeam
        self.friedelFallbackResidualPixels = friedelFallbackResidualPixels
        self.width = width
        self.height = height
        self.measuredX = measuredX
        self.measuredY = measuredY
        self.fittedX = fittedX
        self.fittedY = fittedY
        self.excludedFraction = excludedFraction
        self.robustResidual = robustResidual
        self.originValidity = originValidity
    }
}

extension PixelOriginMaps {
    /// Convert py4DSTEM origin arrays to the app frame at the activation
    /// boundary. Real-space array order is unchanged; detector components swap
    /// because py4DSTEM qx is the first/row axis (app y), while qy is app x.
    package nonisolated func appOriginMaps(width: Int, height: Int) -> OriginMaps? {
        guard shape == [height, width],
              fittedQX.count == width * height,
              fittedQY.count == width * height else { return nil }
        return OriginMaps(
            width: width, height: height,
            measuredX: measuredQY?.map(Float.init),
            measuredY: measuredQX?.map(Float.init),
            fittedX: fittedQY.map(Float.init),
            fittedY: fittedQX.map(Float.init),
            windowPullBoundPixels: windowPullBoundPixels.flatMap { $0.isFinite && $0 >= 0 ? Float($0) : nil },
            beamStopCoversBeam: beamStopCoversBeam,
            friedelFallbackResidualPixels: friedelFallbackResidualPixels.flatMap { $0.isFinite && $0 >= 0 ? Float($0) : nil },
            measuredByFriedel: measuredByFriedel,
            fitRegion: fitRegion.flatMap { $0.count == width * height ? $0 : nil }
        )
    }
}
