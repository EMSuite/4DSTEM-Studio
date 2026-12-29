//
//  Calibration.swift
//  The calibration of one dataset: origin, probe, ellipse, rotation and pixel sizes, and how an analysis uses them.
//

import Foundation
import DiffractoGeometry   // EllipseTransform: the ellipse correction is the kit's (2026-10-15)

package nonisolated struct Calibration: Sendable {
    /// Provenance of the origin currently represented by the aperture center.
    package var originProvenance: OriginProvenance = .geometricDefault

    /// Radius of the central bright-field disk in detector pixels.
    package var probeRadius: Float?

    /// The beam centre a file or a restored session recorded as a mean, with no
    /// per-position maps beside it. **v2 S13.** Before this existed the value
    /// was written into `aperture.centerX/Y` and nowhere else, so it was lost
    /// the moment the user moved the aperture, and every analysis fell through
    /// to the detector's geometric middle while the inspector went on showing
    /// the file's origin (S11, 2026-08-28). Stored as two scalars rather than a
    /// tuple so `Calibration` stays `Equatable`-friendly for callers that need
    /// it; read it through `recordedMeanOrigin`.
    package var recordedOriginX: Float?
    package var recordedOriginY: Float?

    package nonisolated var recordedMeanOrigin: (x: Float, y: Float)? {
        guard let recordedOriginX, let recordedOriginY,
              recordedOriginX.isFinite, recordedOriginY.isFinite else { return nil }
        return (recordedOriginX, recordedOriginY)
    }

    /// Center and spread of the unscattered beam across the scan.
    package var origin: OriginMaps?

    package var qPixelSize: Double?
    package var qPixelUnits: String?

    /// The diffraction scale bar's calibration: the Q sampling and its unit
    /// only when BOTH are known, otherwise detector pixels. A missing unit is
    /// never guessed as "1/nm" (v2.5 step 3, negative control 3).
    package var diffractionScaleBar: (perPixel: Double, unitLabel: String) {
        if let q = qPixelSize, q > 0, let u = qPixelUnits, !u.isEmpty { return (q, u) }
        return (1, "px")
    }
    package var rPixelSize: Double?
    package var rPixelUnits: String?

    /// Relative rotation between scan and detector axes.
    package var rotationRad: Float?
    package var transposeQR: Bool?

    /// Elliptical distortion in py4DSTEM's native (qx=row, qy=column) frame.
    package var ellipseA: Double?
    package var ellipseB: Double?
    package var ellipseTheta: Double?

    /// Whether the fitted origin is trustworthy enough to derive a
    /// *quantitative* number from Bragg vectors re-centred on it.
    ///
    /// **This is the single owner of that decision** (backlog #46) — the
    /// Prepare readiness row, `AppState.calibrateQFromCrystal()`, and
    /// archived `tools/training-dataset-campaign` all read it. The badge the user sees,
    /// the calibration the app is willing to perform, and the parity records
    /// therefore cannot disagree; the defect was exactly that disagreement,
    /// with the Origin row saying *"exceeds probe radius; recalibrate before
    /// quantitative use"* while the Q row, derived from that same origin, said
    /// *"Measured in app"*. Any new caller belongs here too, not in a fourth
    /// hand-rolled `residual > probeRadius`.
    ///
    /// **Known limit.** This threshold answers "is the origin fit sane?", which
    /// adversarial review on 2026-08-06 showed is a *looser* question than "may
    /// I measure a reciprocal scale in this frame?".
    /// `KnownCrystalQCalibration.estimate` discards peaks inside
    /// `minimumRadiusPixels` (default 2, never overridden), so a residual above
    /// roughly 2 px already lets the direct beam masquerade as the innermost
    /// reflection — well below a typical probe radius. Everything in
    /// `(2 px, probeRadius]` still passes here. Tightening it belongs with the
    /// estimator, not with this predicate; see the open item.
    ///
    /// A fitted descan field whose RMS error is larger than the direct beam
    /// disk is not a quantitative origin calibration: `BraggVectors.calibrated`
    /// re-centres every pattern on the fitted origin, so a residual that size
    /// displaces the reference by an appreciable fraction of the lattice
    /// period. File/session maps without raw measured arrays carry no residual
    /// to judge and are not second-guessed here — they keep their explicit
    /// provenance-based readiness.
    /// **v2 S13 renamed this from `originFitIsQuantitative` and split the
    /// question in two.** The old single predicate answered "is the origin fit
    /// sane?" and was consulted for "may I measure a reciprocal scale in this
    /// frame?", which the 2026-08-06 adversarial review had already shown is
    /// the stricter question. This is the LOOSER half: it drives the readiness
    /// badge and anything that only needs a centred frame (Bragg map display,
    /// DPC, virtual detectors). The strict half is
    /// `originSupportsReciprocalMetrology`.
    ///
    /// **It reads the FULL-SCAN residual.** v2 S13 shipped it reading the
    /// robust (kept-set) residual instead, on S12's argument that a full-scan
    /// RMS describes contamination rather than displacement — and Gate B
    /// refuted the swap on the same day, by construction and by measurement:
    ///
    /// > 32×32 scan, true origin 100, probe radius 10.624, a 12×12 corner block
    /// > thrown +40 px. The trim removes 12.6%, the surviving fit is displaced
    /// > **15.03 px at the clean positions**, and `keptResidual` reads 9.94 —
    /// > **passing**. The full-scan RMS reads 15.64 and **blocks**.
    ///
    /// RMS over the set that *defined* the fit measures that set's internal
    /// consistency; it cannot see bias, and a partially-excluded clustered
    /// contamination is exactly a biased fit with a coherent remainder. S13's
    /// own E2 section says this about the bootstrap and then shipped the
    /// precision statistic as the gate.
    ///
    /// **The robust residual is still computed and still disclosed** — it is
    /// the honest description of the trimmed fit's quality on the positions it
    /// used — it is simply not what decides. Which statistic *should* gate is
    /// an open design question and neither of the two is right: the full-scan
    /// number is inflated by contamination the fit correctly ignored. See
    /// `docs/open-items.md`.
    ///
    /// A second reason the swap had to come out: `robustResidual` is dropped by
    /// `CalibrationReReference` and by every save/reopen path, so the verdict
    /// flipped PASS → BLOCK on a **pure detector crop**, where every residual is
    /// bit-identical.
    /// Below this the excluded fraction is not shown, because the trim's own
    /// false-positive rate on clean data is not zero. **Measured, not picked**
    /// (Gate B, 2026-08-28): a 3σ cut on Rayleigh-distributed radial residuals
    /// excludes 0.33%–1.08% of positions across σ = 0.1–2.0 px with no outliers
    /// planted at all. 2% sits above that whole range. The first version used
    /// 0.5%, which is *inside* it, so a perfectly clean scan was told "1%
    /// excluded as outliers".
    package static let excludedFractionDisclosureFloor: Float = 0.02

    /// The most the window pull (`OriginMaps.windowPullBoundPixels`) may be
    /// for the fit to be trusted, in detector pixels.
    ///
    /// **Why a second statistic.** The residual test below measures scatter
    /// about the fit, never its bias, and the radius it is compared with grows
    /// with the noise. Measured 2026-10-31 on the Poisson cubes of
    /// `NoisyOriginTests` (4 px probe), with the search started at the brightest
    /// square: at 3 counts per pixel the fit was 2.69 px off with an RMS residual
    /// of 1.20 px against an 8.26 px radius, and the residual test trusted it. The bias is the background inside the origin
    /// window: each centre-of-mass pass moves the centre only the beam's share
    /// of the way to the beam, so a pattern whose window is mostly background
    /// stays near where its search started. The pull bound reads 6.5 px there,
    /// 1.84 px at 5 counts, 0.07 px at 10 counts and below 0.001 px on the demo
    /// cubes. Since #608 the search starts near the beam and the fits are 0.4,
    /// 0.16 and 0.03 px off: the bound over-states the bias, so a refused
    /// fit may be better than 1 px but cannot be shown to be. That is the
    /// chosen side: the gate exists to keep a wrong origin out of a measurement.
    package static let originWindowPullLimitPixels: Float = 1

    /// The origin fit's bias test: false when the window pull is known and
    /// exceeds `originWindowPullLimitPixels`. Unknown (nil) passes, as an
    /// imported map with no measured arrays passes the residual test.
    package var originWindowPullIsAcceptable: Bool {
        guard let bound = origin?.windowPullBoundPixels, bound.isFinite else { return true }
        return bound <= Self.originWindowPullLimitPixels
    }

    /// The origin fit's scatter test: the full-scan RMS residual at most the
    /// probe radius (unknown passes).
    package var originResidualIsAcceptable: Bool {
        guard let residual = origin?.rmsResidual, let probeRadius else { return true }
        return residual.isFinite && residual <= probeRadius
    }

    /// The beam-stop test: false when a centre-of-mass run found a stop over
    /// the direct beam (`OriginMaps.beamStopCoversBeam`). Under a stop there
    /// is no beam to take the centre of mass of; the refine lands on the
    /// centre of the bright rim, which the stop's arm pulls away from the arm,
    /// the same way at every position, so the residual stays small, and the
    /// window pull reads the rim as beam. Unknown passes.
    package var originBeamStopIsAcceptable: Bool {
        origin?.beamStopCoversBeam != true
    }

    /// The reach test of a surface fitted over a region of the scan (#452): its standard error at the worst scan position at most
    /// `originRegionReachLimit`, since the origin there is as wrong by that much. True for a fit over the whole scan. It cannot see that
    /// the origin moves in another way outside the region than the chosen surface does: the words beside the number say so.
    package var originRegionReachIsAcceptable: Bool {
        guard let error = origin?.regionFit?.largestError, let limit = originRegionReachLimit else { return true }
        return error.isFinite && error <= limit
    }

    /// The scatter test's own limit for the same run: the probe radius, or a Friedel run's 1 px where that is less. nil: not known.
    package var originRegionReachLimit: Float? {
        guard origin?.measuredByFriedel == true else { return probeRadius }
        return min(probeRadius ?? .infinity, Self.friedelFallbackResidualLimitPixels)
    }

    /// The most the Friedel fallback's RMS residual may be for the refusal to
    /// offer the Friedel method, in detector pixels, and the most a Friedel
    /// run's own RMS residual may be for its origin to be trusted
    /// (`originFriedelResidualIsAcceptable`). Above about 2 px of
    /// origin error the direct beam can pass for the innermost reflection
    /// (`KnownCrystalQCalibration`'s 2 px floor), and the residual is the
    /// per-position scatter, so the limit sits at half that. Pixels of the
    /// frame the analysis runs in, as the window pull: a binned view's disks
    /// and its 2 px floor are binned pixels too, so a 1.5 px fit refused at
    /// bin 1 reads 0.75 px at bin 2 and passes there.
    package static let friedelFallbackResidualLimitPixels: Float = 1

    /// Above this RMS residual (detector pixels) a centre-of-mass origin run points to Origin from Bragg Peaks (#324). The
    /// app's centre of mass is py4DSTEM's `get_origin` (CuboKit `OriginMeasurement`: the CoM within 1.2 r of the filtered
    /// argmax), so a scattered fit is not a port error: on Paul's GMS cubes it read 1.4 to 21.6 px where the origin from the
    /// Bragg peaks read 0.17 to 0.64, and only the two worst crossed the probe radius, the one limit that said anything.
    /// The same 1 px as the Friedel limit and for the same reason (above about 2 px the beam can pass for the innermost
    /// reflection, half that as a scatter); a hint, never a refusal: the probe-radius test still decides `originFitIsSane`.
    package static let centreOfMassScatterHintPixels: Float = 1

    /// A Friedel run (`OriginMaps.measuredByFriedel`) is judged by the same
    /// 1 px limit the refusal applies to the fallback, not only by the probe
    /// radius: under a beam stop the probe radius is the radius of what is
    /// left round the stop (often several pixels), so a Friedel fit scattered
    /// 3 px passed the residual test and an origin offered by name could
    /// not have been. Unknown method, or no measured arrays, passes.
    package var originFriedelResidualIsAcceptable: Bool {
        guard origin?.measuredByFriedel == true, let residual = origin?.rmsResidual else { return true }
        return residual.isFinite && residual <= Self.friedelFallbackResidualLimitPixels
    }

    /// Whether the Friedel fallback a centre-of-mass run tried under a beam
    /// stop fits the scan well enough to offer (unknown is not offered).
    package var friedelFallbackIsTrusted: Bool {
        guard let residual = origin?.friedelFallbackResidualPixels, residual.isFinite else { return false }
        return residual <= Self.friedelFallbackResidualLimitPixels
    }

    /// All five tests: the residual (scatter, `originResidualIsAcceptable`),
    /// since 2026-10-31 the window pull (bias, `originWindowPullIsAcceptable`),
    /// the beam stop (`originBeamStopIsAcceptable`), for a Friedel run the 1 px
    /// residual limit (`originFriedelResidualIsAcceptable`) and, for a fit over
    /// a region, how far it reaches (`originRegionReachIsAcceptable`).
    package var originFitIsSane: Bool {
        originResidualIsAcceptable && originWindowPullIsAcceptable && originBeamStopIsAcceptable
            && originFriedelResidualIsAcceptable && originRegionReachIsAcceptable
    }

    /// The residual `originFitIsSane` actually judged, so a caller quoting a
    /// number quotes the same one the verdict came from. Kept as a named
    /// property rather than inlined: it is the guarantee that the panel, the
    /// readiness row and the refusal cannot drift onto different numbers, which
    /// they had done before (`AppState` quoted `rmsResidual` while the panel
    /// quoted the robust one).
    package var judgedOriginResidual: Float? { origin?.rmsResidual }

    /// Whether a *reciprocal* measurement may be derived in this frame — the
    /// strict question, consulted by Q calibration only.
    ///
    /// Deliberately **not** a tighter threshold on the same number (#29 warns
    /// against exactly that, and on a contaminated scan the number being
    /// thresholded is itself contaminated, so no threshold on it is
    /// meaningful). It requires two things this type can answer, and the
    /// estimator supplies a third at run time
    /// (`KnownCrystalQCalibration`'s plausibility checks):
    ///
    /// 1. `originFitIsSane`;
    /// 2. the origin is a **measured beam centre** and not a stand-in. S11's
    ///    worst confirmed finding, 2026-08-28: `.fileMean`/`.sessionMean` left
    ///    `calibration.origin` nil, `meanOrigin` was therefore nil, and the
    ///    consumers substituted the detector's geometric middle — in Q
    ///    calibration, strain, ACOM and the Bragg map at once, stamped
    ///    `.measuredInApp`. Measured magnitude of that substitution:
    ///    **1.14 px on `sim_Au` and 7.07 px on `downsample_Si_SiGe_exp`**
    ///    (S13 E1). No estimator check can cover it — the 1.14 px case is below
    ///    the estimator's 2 px floor and the 7.07 px case is above the band
    ///    where its radius check acts — so this is closed structurally, here,
    ///    rather than watched for.
    package func originSupportsReciprocalMetrology(detectorQX: Int, detectorQY: Int) -> Bool {
        guard originFitIsSane else { return false }
        return referenceOrigin(detectorQX: detectorQX, detectorQY: detectorQY).kind.isMeasuredBeamCentre
    }

    // MARK: - Which origin does an analysis re-centre on? (v2 S13)

    /// Where the reference origin came from. Carried beside the value so a
    /// caller can refuse on the *kind* instead of re-deriving the fallback and
    /// getting a different answer, which is what S11 found four call sites
    /// doing three different ways.
    package nonisolated enum ReferenceOriginKind: String, Sendable, Equatable {
        /// Mean of the per-position fitted origin maps.
        case fittedMaps
        /// The beam centre a file or a restored session recorded, with no
        /// per-position maps beside it (py4DSTEM's `qx0_mean`/`qy0_mean` — the
        /// ordinary shape of a calibration bundle, not a corner case).
        case recordedMean
        /// A centre the person set on purpose in Prepare (Use Detector Centre as Origin, or typed x and y; #348). It is NOT a
        /// measurement of where the beam is: quantitative steps refuse it as they refused the aperture centre it replaces.
        case manualCentre
        /// Nothing is known: the detector's geometric middle.
        case geometricMiddle

        /// Whether this origin is a *measurement* of the beam centre. Only
        /// these two may carry a reciprocal measurement.
        package var isMeasuredBeamCentre: Bool { self == .fittedMaps || self == .recordedMean }
    }

    package nonisolated struct ReferenceOrigin: Sendable, Equatable {
        package var x: Float
        package var y: Float
        package var kind: ReferenceOriginKind
        /// `nonisolated` deliberately: this is pure value arithmetic and it is
        /// read inside `Task.detached` at the Q-calibration call site. Without
        /// it the app target's `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`
        /// makes it main-actor-isolated and the access is a Swift 6 error.
        package nonisolated var point: (x: Float, y: Float) { (x, y) }

        // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
        package nonisolated init(x: Float, y: Float, kind: ReferenceOriginKind) {
            self.x = x
            self.y = y
            self.kind = kind
        }
    }

    /// **The one derivation of "which origin do I re-centre on?"** — v2 S13,
    /// replacing the four S11 catalogued on 2026-08-28
    /// (`calibratedBraggVectors` fell through to the geometric middle;
    /// `computeCoMField` and `generateMeasuredProbeKernel` fell through to the
    /// aperture centre; `calibrateEllipse` used the aperture unconditionally).
    /// A new caller belongs here, not in a fifth hand-rolled `?? (qx/2, qy/2)`.
    ///
    /// Order: fitted maps → the recorded mean (or the manual centre set in Prepare, kind `.manualCentre`) → the geometric middle.
    /// The virtual detector is not in it (#348): placing a detector never moves the origin, as in py4DSTEM and pyxem.
    package nonisolated func referenceOrigin(detectorQX: Int, detectorQY: Int) -> ReferenceOrigin {
        if let mean = meanOrigin {
            return ReferenceOrigin(x: mean.x, y: mean.y, kind: .fittedMaps)
        }
        // A manual centre (#348) lives in the recorded slot with provenance `.manual`: it round-trips through the session as a
        // recorded mean, and here it keeps its own kind so quantitative steps can refuse it.
        if let recorded = recordedMeanOrigin {
            return ReferenceOrigin(x: recorded.x, y: recorded.y, kind: originProvenance == .manual ? .manualCentre : .recordedMean)
        }
        return ReferenceOrigin(x: Float(detectorQX) / 2, y: Float(detectorQY) / 2,
                               kind: .geometricMiddle)
    }

    /// Why a quantitative measurement derived from this origin must be
    /// refused, with the app's own remedy — or `nil` when there is nothing to
    /// refuse. Lives beside `originFitIsSane` so the refusal a caller
    /// shows and the readiness badge Prepare renders are the same judgement
    /// quoting the same two numbers.
    ///
    /// The remedy names **Origin fit** deliberately. The residual is
    /// RMS(measured − fitted) from `OriginCalibration.tiledRun`, which measures
    /// per-position origins by masked centre-of-mass and then fits them with
    /// `OriginFitFunction`; it never consults the disk-detection probe kernel.
    /// So "build a measured probe kernel" — the obvious-sounding advice, and
    /// what an earlier draft of this string said — cannot move this number by
    /// a single pixel. Changing the fit function can.
    /// The judgement alone — the two numbers and what they mean — with no
    /// remedy attached. Surfaces append their OWN remedy, because remedies
    /// are surface-specific: "enter the scale manually" un-blocks a Q
    /// measurement (manual entry bypasses the estimator entirely) but cannot
    /// move this residual, so appending it to the iDPC refusal printed a
    /// remedy that provably does nothing there (Gate B, 2026-08-25). // v2 S7
    package var originFitJudgement: String? {
        if !originBeamStopIsAcceptable {
            return "A beam stop covers the direct beam: the centre-of-mass origin is the centre of what surrounds "
                + "the stop, not of the beam — Bragg vectors are re-centred on this origin, so a value measured "
                + "from them could be wrong."
        }
        if !originWindowPullIsAcceptable, let bound = origin?.windowPullBoundPixels {
            return String(
                format: "The origin window holds too little of the direct beam: background could have pulled each "
                    + "measured origin by up to %.3g px, more than the %.3g px allowed — Bragg vectors are "
                    + "re-centred on this origin, so a value measured from them could be wrong.",
                Double(bound), Double(Self.originWindowPullLimitPixels))
        }
        if originResidualIsAcceptable, !originFriedelResidualIsAcceptable, let residual = judgedOriginResidual {
            return String(
                format: "Friedel origin fit RMS %.3g px exceeds the %.3g px allowed for the Friedel method — Bragg "
                    + "vectors are re-centred on this origin, so a value measured from them could be wrong.",
                Double(residual), Double(Self.friedelFallbackResidualLimitPixels))
        }
        if originResidualIsAcceptable, !originRegionReachIsAcceptable, let fit = origin?.regionFit {
            return String(
                format: "The origin was fitted over %d positions and extended over the scan, where its standard error reaches %.3g px, "
                    + "more than the %.4g px allowed — Bragg vectors are re-centred on this origin, so a value measured from "
                    + "them could be wrong.", fit.positions, Double(fit.largestError), Double(originRegionReachLimit ?? .nan))
        }
        guard !originResidualIsAcceptable, let residual = judgedOriginResidual else { return nil }
        let excluded = origin?.excludedFraction
        let scope = (excluded ?? 0) > Self.excludedFractionDisclosureFloor
            ? String(format: " over all scan positions\(origin?.regionFit == nil ? "" : " of the ROI"), %.0f%% of them left out of the fit as outliers,",
                     Double(excluded ?? 0) * 100)
            : ""
        return String(
            format: "Origin fit RMS %.4g px%@ exceeds the %.4g px probe radius — Bragg vectors are "
                + "re-centred on this origin, so a value measured from them would be wrong.",
            Double(residual), scope as NSString, Double(probeRadius ?? .nan)
        )
    }

    /// The judgement plus the remedy that can actually clear it.
    ///
    /// **v2 S13 rewrote the remedy, and the reason is measured.** It used to
    /// read *"Try another Origin fit (Constant / Plane / Parabola) and re-run
    /// Calibrate Origin, or enter the scale manually."* On **both** training
    /// datasets where that text is shown, all three fit functions miss the gate
    /// — `downsample_Si_SiGe_exp` 13.133 / 11.655 / 11.302 px against a 5.026 px
    /// gate, `Particle_1…bin8` 18.720 / 18.295 / 18.138 against 10.624 — a 3–14%
    /// span sitting 1.7–2.2× above the threshold. The sentence spent most of its
    /// words on the one remedy that provably cannot succeed and buried the one
    /// that works (S12 §1.1). Manual entry bypasses the estimator entirely and
    /// its field is rendered in both branches of the readiness row, which is why
    /// `AppState.swift` records that refusing here is never a dead end.
    ///
    /// It also now says WHICH failure this is, because the app can finally tell
    /// them apart: broad measurement failure (no tail to trim — trimming keeps
    /// ~100% and moves nothing) versus outlier contamination (a heavy tail the
    /// trim removed, and the residual is still too large).
    package var originFitRefusal: String? {
        guard let judgement = originFitJudgement else { return nil }
        if !originBeamStopIsAcceptable {
            return judgement + " " + beamStopRemedy()
        }
        if !originWindowPullIsAcceptable {
            // A biased measurement, not outliers: trimming and the fit function cannot move it. On the noisy cubes the
            // cause is the window's size: it is sized from the maximum pattern, which noise widens (15 px for a 4 px
            // probe at 3 counts per pixel), so the window is mostly background.
            return judgement
                + " Changing the Origin fit function cannot help: every function fits the same pulled origins."
                + " Enter the reciprocal pixel size manually to proceed — that bypasses this fit."
        }
        if originResidualIsAcceptable, !originFriedelResidualIsAcceptable {
            return judgement + " " + Self.friedelRunRemedy(manualQ: true)
        }
        if originResidualIsAcceptable, !originRegionReachIsAcceptable {
            // Not "a simpler Origin fit": a constant fitted to a corner has a small standard error and is off by the whole descan.
            return judgement + " Make the ROI larger, or enter the reciprocal pixel size manually to proceed."
        }
        // The diagnosis says only what was OBSERVED. The first version drew an
        // inference from an excluded fraction of zero — "the origin measurement
        // is failing across the whole scan rather than at a few positions" —
        // and Gate B refuted it two ways on 2026-08-28. Trimming also excludes
        // nothing when the failures are **spatially clustered** (a contiguous
        // quarter of the scan thrown 40 px: 100.0% kept, fit 20.6 px off) and
        // when contamination reaches the estimator's **50% breakdown point**
        // (0.0% excluded, fit 30.4 px off). In both cases the sentence was the
        // exact opposite of the truth, and it steered the user away from the
        // remedy that would have worked. It also fired for maps that carry no
        // trim history at all — imported py4DSTEM origins — because `?? 0`
        // coalesced "never trimmed" into "trimmed and excluded nothing".
        let diagnosis: String
        switch origin?.excludedFraction {
        case .some(let excluded) where excluded > Self.excludedFractionDisclosureFloor:
            diagnosis = " The robust fit excluded \(Int((excluded * 100).rounded()))% of positions"
                + " as outliers and the rest still do not agree."
        case .some:
            diagnosis = " Trimming outliers changed nothing. That can mean the measurement is"
                + " failing across the whole scan, or that the bad positions are clustered"
                + " together or are more than half of them, which this trim cannot separate —"
                + " look at the origin map before assuming which."
        case .none:
            diagnosis = ""
        }
        return judgement + diagnosis
            + " Enter the reciprocal pixel size manually to proceed — that bypasses this fit."
            + " Changing the Origin fit function (Constant / Plane / Parabola) is unlikely to"
            + " help: the three differ by only a few percent of a residual this far above the"
            + " probe radius."
    }

    /// What can clear a beam-stop refusal: the fit function and a re-run cannot, they fit the same rim centres. The
    /// Friedel method is offered only when the run's own try of it fitted the scan (`friedelFallbackIsTrusted`);
    /// otherwise a manual origin, and a manual Q where the surface measures Q (`manualQ`; iDPC passes false, a scale
    /// cannot bring its origin back).
    package func beamStopRemedy(manualQ: Bool = true) -> String {
        let manual = "Drag the aperture centre onto the beam centre (a manual origin)"
            + (manualQ ? ", or enter the reciprocal pixel size manually" : "")
            + "; changing the Origin fit function or re-running Calibrate Origin gives the same origins."
        if friedelFallbackIsTrusted, let residual = origin?.friedelFallbackResidualPixels {
            return String(format: "The Friedel origin, which reads the centre from the symmetry of the pattern around "
                + "the stop, fits this scan to %.2g px RMS: set Origin method to Friedel (beamstop-tolerant) and "
                + "re-run Calibrate Origin.", Double(residual))
        }
        if let residual = origin?.friedelFallbackResidualPixels, residual.isFinite {
            return String(format: "The Friedel origin does not fit this scan either (%.3g px RMS, more than the "
                + "%.3g px allowed). ", Double(residual), Double(Self.friedelFallbackResidualLimitPixels)) + manual
        }
        return manual
    }

    /// What can clear a Friedel run refused by the 1 px limit: the centre of mass where no beam stop covers the beam
    /// (a centre-of-mass run reads the stop itself and is refused under one), or a manual origin; a manual Q where the
    /// surface measures Q (`manualQ`; iDPC passes false).
    package static func friedelRunRemedy(manualQ: Bool) -> String {
        "Where no beam stop covers the direct beam, set Origin method to Centre of mass and re-run Calibrate Origin; "
            + "otherwise drag the aperture centre onto the beam centre (a manual origin)"
            + (manualQ ? ", or enter the reciprocal pixel size manually." : ".")
    }

    package var hasFittedOrigin: Bool { origin != nil }
    /// Fitted, recorded in the file or a session, or set by hand: anything but the detector's middle.
    package var hasOrigin: Bool { origin != nil || recordedMeanOrigin != nil }
    package var hasRotation: Bool { rotationRad != nil }
    /// The one ellipse predicate (review row 29): finite, both semi-axes positive. Feeds the
    /// correction, the readiness row and the importers' adoption. `a >= b` is NOT required here:
    /// py4DSTEM's `_transform` uses e = b/a with no ordering, so an a < b file ellipse is exactly
    /// corrected; only manual entry enforces the order (`applyManualEllipse`).
    package nonisolated var hasEllipse: Bool {
        Self.acceptedEllipse(a: ellipseA, b: ellipseB, theta: ellipseTheta) != nil
    }

    /// The ellipse triple when it is one, nil otherwise — the importers adopt through this, so a
    /// file with b <= 0 or a <= 0 is refused whole (it would otherwise correct every Bragg vector
    /// by e = b/a <= 0 while the Ellipse row read "not set").
    package nonisolated static func acceptedEllipse(
        a: Double?, b: Double?, theta: Double?
    ) -> (a: Double, b: Double, theta: Double)? {
        EllipseTransform.accepted(a: a, b: b, theta: theta)
    }

    /// Mean fitted origin, suitable as a default detector center.
    ///
    /// **The finiteness check is load-bearing, added by Gate B, 2026-08-28.**
    /// Without it a NaN fitted map — which a single NaN in `measuredX` produces,
    /// because `fit2D` accumulates it into the normal equations and every
    /// fitted value becomes NaN — returned `(nan, nan)` as kind `.fittedMaps`,
    /// which `isMeasuredBeamCentre` calls a measured beam centre. With no
    /// `measuredX/Y` beside it there is also no residual to judge, so
    /// `originFitIsSane` returns true vacuously and the whole gate chain
    /// admits it: a Q scale computed from a NaN origin, stamped
    /// `.measuredInApp`. `recordedMeanOrigin` had validated its scalars all
    /// along; this path did not, 250 lines apart in one file.
    package nonisolated var meanOrigin: (x: Float, y: Float)? {
        guard let origin, !origin.fittedX.isEmpty,
              origin.fittedY.count == origin.fittedX.count else { return nil }
        // Summed in Double: a running Float32 sum over 512 × 512 positions is off by 0.07 px (#575).
        let count = Double(origin.fittedX.count)
        let x = Float(origin.fittedX.reduce(0.0) { $0 + Double($1) } / count)
        let y = Float(origin.fittedY.reduce(0.0) { $0 + Double($1) } / count)
        guard x.isFinite, y.isFinite else { return nil }
        return (x, y)
    }

    /// py4DSTEM `_transform` ellipse matrix in the native (qx=row, qy=column)
    /// frame — DiffractoKit's `EllipseTransform` (the former local construction,
    /// moved verbatim), shared by the forward and inverse offset corrections so
    /// the two paths cannot drift. nil unless `hasEllipse`.
    private nonisolated func ellipseTransform() -> EllipseTransform? {
        EllipseTransform(a: ellipseA, b: ellipseB, theta: ellipseTheta)
    }

    /// Apply py4DSTEM `BraggVectors.cal._transform(..., ellipse=True)` to a
    /// detector offset. The axis swap is explicit: py4DSTEM [qx,qy] is this
    /// app's [dy,dx], and theta stays in that native py4DSTEM frame.
    package nonisolated func ellipseCorrectedOffset(dx: Float, dy: Float) -> (x: Float, y: Float) {
        guard let t = ellipseTransform() else { return (dx, dy) }
        return t.correctedOffset(dx: dx, dy: dy)
    }

    /// Exact inverse of `ellipseCorrectedOffset`: maps a calibrated detector
    /// offset back to the raw (distorted) detector frame. Used by fit-overlay
    /// rendering, which must place calibrated-space predictions onto the raw
    /// pattern. Identity when no ellipse is set, matching the forward path.
    package nonisolated func ellipseUncorrectedOffset(dx: Float, dy: Float) -> (x: Float, y: Float) {
        guard let t = ellipseTransform() else { return (dx, dy) }
        return t.uncorrectedOffset(dx: dx, dy: dy)
    }

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
    package nonisolated init(originProvenance: OriginProvenance = .geometricDefault, probeRadius: Float? = nil, recordedOriginX: Float? = nil, recordedOriginY: Float? = nil, origin: OriginMaps? = nil, qPixelSize: Double? = nil, qPixelUnits: String? = nil, rPixelSize: Double? = nil, rPixelUnits: String? = nil, rotationRad: Float? = nil, transposeQR: Bool? = nil, ellipseA: Double? = nil, ellipseB: Double? = nil, ellipseTheta: Double? = nil) {
        self.originProvenance = originProvenance
        self.probeRadius = probeRadius
        self.recordedOriginX = recordedOriginX
        self.recordedOriginY = recordedOriginY
        self.origin = origin
        self.qPixelSize = qPixelSize
        self.qPixelUnits = qPixelUnits
        self.rPixelSize = rPixelSize
        self.rPixelUnits = rPixelUnits
        self.rotationRad = rotationRad
        self.transposeQR = transposeQR
        self.ellipseA = ellipseA
        self.ellipseB = ellipseB
        self.ellipseTheta = ellipseTheta
    }
}
