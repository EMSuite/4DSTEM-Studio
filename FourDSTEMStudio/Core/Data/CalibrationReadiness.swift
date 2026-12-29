//
//  CalibrationReadiness.swift
//  Which calibration steps are done, and which an analysis still needs.
//

import Foundation
import DiffractoGeometry   // ElectronWavelength

package enum CalibrationReadinessKind: String, CaseIterable, Identifiable, Sendable {
    case originProbe = "Origin & probe"
    case ellipse = "Ellipse distortion"
    case rotation = "R–Q rotation"
    case qScale = "Q pixel scale"
    case rScale = "R pixel scale"

    package var id: String { rawValue }

    /// User-facing consequence of establishing this calibration field. Kept
    /// beside the readiness model so Prepare and export present the same
    /// scientific contract instead of maintaining two drifting explanations.
    package var unlockSummary: String {
        switch self {
        case .originProbe:
            return "Unlocks descan-corrected DPC, Bragg vectors, strain, and reconstruction."
        case .ellipse:
            return "Corrects detector distortion in Bragg, strain, and orientation coordinates."
        case .rotation:
            return "Unlocks scan-frame DPC/iDPC and calibrated reconstruction geometry."
        case .qScale:
            return "Unlocks reciprocal units, physical orientation matching, and quantitative phase."
        case .rScale:
            return "Unlocks real-space axes, scale bars, and quantitative reconstruction sampling."
        }
    }
}

package enum CalibrationReadinessStatus: Equatable, Sendable {
    case ready(CalibrationValueProvenance)
    case missing
    /// Measured, but not to a standard that supports quantitative work.
    ///
    /// Distinct from `.missing` because the two are not the same fact, and the
    /// row contradicted itself saying so: with a fit residual above the probe
    /// radius the Origin & probe row printed **"Missing"** directly above its
    /// own detail line reading *"Origin: Measured in app · Probe: 5.03 px ·
    /// Fit RMS 11.66 px (exceeds probe radius…)"*. Reported from the real app
    /// on 2026-08-06. The value exists; it is the *quality* that fails, and
    /// "Missing" sends the user to re-measure something they already have
    /// rather than to change how it is fitted.
    ///
    /// This is the #46 defect class — a label contradicting the data beside
    /// it — so it gets the same treatment: say the true thing.
    case unusable

    /// `.unusable` is **not** ready, exactly like `.missing`. Every gate, the
    /// `missingItems` list, and the task prerequisite checklist therefore
    /// behave as they did before this case existed: it changes the *word*,
    /// never the judgement.
    package var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    package var displayName: String {
        switch self {
        // One vocabulary on every surface (v2.5 step 4b): Not set / From file /
        // Measured / Manual / From session / Mixed, and Not quantitative for a
        // measurement that failed its own gate.
        case .ready(let provenance): return provenance.stateLabel
        case .missing: return "Not set"
        case .unusable: return "Not quantitative"
        }
    }
}

package struct CalibrationReadinessItem: Identifiable, Equatable, Sendable {
    package let kind: CalibrationReadinessKind
    package let status: CalibrationReadinessStatus
    package let detail: String
    /// What the row's own check flagged about a value it holds (#511: "centre of mass scattered"), nil when nothing. The detail
    /// says it in words; the door reads it as a field, so an agent never takes a flagged value for a measured one.
    package let flag: String?
    /// For a `.ready(.mixed)` row, which source each part came from ("origin Measured, probe Manual"), so "Mixed" says what is
    /// mixed (#511); nil otherwise.
    package let mixedSources: String?

    package var id: CalibrationReadinessKind { kind }

    /// The state in words: the status's name, and for a mixed row what is mixed ("Mixed: origin Measured, probe Manual").
    package var stateText: String {
        if case .ready(.mixed) = status, let mixedSources { return "Mixed: " + mixedSources }
        return status.displayName
    }

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
    package nonisolated init(kind: CalibrationReadinessKind, status: CalibrationReadinessStatus, detail: String,
                             flag: String? = nil, mixedSources: String? = nil) {
        self.kind = kind
        self.status = status
        self.detail = detail
        self.flag = flag
        self.mixedSources = mixedSources
    }
}

package struct CalibrationReadinessReport: Equatable, Sendable {
    package let items: [CalibrationReadinessItem]

    package var missingItems: [CalibrationReadinessItem] {
        items.filter { !$0.status.isReady }
    }

    package var isReady: Bool { missingItems.isEmpty }

    /// The origin in force is the centre of mass fitted in this app, and that fit is flagged: it scattered over
    /// `Calibration.centreOfMassScatterHintPixels` where the run suggested the Bragg-peak origin (a spot pattern, #324, #511).
    /// py4DSTEM's `get_origin` scatters the same way there (it takes the centre of mass about the brightest disk, which on a spot
    /// pattern is often not the beam). Such an origin reads "Flagged", never "Measured", on the row, the overlay key and the door.
    package static func originIsFlagged(calibration: Calibration, provenance: CalibrationProvenance) -> Bool {
        if calibration.originBeamStopIsAcceptable, provenance.restoredOriginConcern(for: calibration) == .scattered { return true }
        guard calibration.originProvenance == .fitted, provenance.suggestsOriginFromBraggPeaks,
              calibration.originBeamStopIsAcceptable, let residual = calibration.judgedOriginResidual else { return false }
        return residual > Calibration.centreOfMassScatterHintPixels
    }

    /// The probe radius the optics imply (#511), in detector pixels: the convergence semi-angle α over the wavelength λ is the
    /// bright-field disk's radius in reciprocal space (α/λ, small angles), divided by the Q pixel size. nil unless α, the voltage
    /// and a physical Q scale are all known; a Q scale in mrad needs only α (the wavelength cancels).
    package static func expectedProbeRadiusPixels(
        convergenceSemiAngleMrad: Double?, voltageKV: Double?, calibration: Calibration
    ) -> Double? {
        // The kit's relativistic wavelength (DPC's own), named here so the Data layer needs nothing from Analysis: the
        // standalone harnesses compile this file without DPC.swift.
        guard let alpha = convergenceSemiAngleMrad, alpha.isFinite, alpha > 0,
              let voltageKV, voltageKV.isFinite, voltageKV > 0 else { return nil }
        let wavelength = ElectronWavelength.angstroms(volts: voltageKV * 1_000)
        guard let q = calibration.qPixelSize, let qInvA = CalibrationUnitConversion.reciprocalInvAngstromPerPixel(
                  value: Double(q), units: calibration.qPixelUnits, wavelengthAngstrom: wavelength) else { return nil }
        let radius = alpha / 1_000 / wavelength / qInvA
        return radius.isFinite && radius > 0 ? radius : nil
    }

    /// A typed probe radius departs from the optics' by more than this fraction (#511): a typo or a wrong Q scale, flagged. Single-slice
    /// ptychography names a measured one by the same measure (`AppState.ptychographyExpectedRadiusOffer`, #587).
    package static let typedProbeRadiusTolerance = 0.2

    /// The beam's radius at half maximum, offered where the radius in force is more than 20 % off it and more than one pixel
    /// (#611): beams of 2 to 4 px differ by up to 0.5 px between the two measures, below what the pixels resolve. nil for a typed
    /// radius, which is the person's choice (a session does not say that one was typed, so there it is judged again), and where the
    /// origin's own fit does not hold (a scatter wider than the beam, a beam stop): the profile is then not the beam's.
    package static func probeRadiusOffer(calibration: Calibration, provenance: CalibrationProvenance) -> Float? {
        guard provenance.probe != .manual, calibration.originFitIsSane,
              let half = provenance.probeHalfMaximum, half.isFinite, half > 0,
              let radius = calibration.probeRadius, radius.isFinite, radius > 0,
              abs(radius - half) > 1, abs(Double(radius) / Double(half) - 1) > typedProbeRadiusTolerance else { return nil }
        return half
    }

    package static func make(
        calibration: Calibration,
        provenance: CalibrationProvenance,
        convergenceSemiAngleMrad: Double? = nil,
        voltageKV: Double? = nil,
        locale: Locale = .autoupdatingCurrent
    ) -> CalibrationReadinessReport {
        let originSource = calibration.originProvenance.readinessProvenance
        let validProbe = calibration.probeRadius.map {
            $0.isFinite && $0 > 0
        } ?? false
        let originResidual = calibration.judgedOriginResidual
        let originFitAcceptable = calibration.originFitIsSane
        let originAndProbeReady = originSource != nil && validProbe && originFitAcceptable
        let originProbeSource: CalibrationValueProvenance
        if let originSource, let probeSource = provenance.probe,
           originSource == probeSource {
            originProbeSource = originSource
        } else {
            originProbeSource = .mixed
        }
        // One number path for the whole row (the reader's locale, as the Q and R scales below), and the words that belong together
        // joined with no-break spaces so the row never wraps inside "Imported from file" or "Fit RMS".
        func keepTogether(_ text: String) -> String { text.replacingOccurrences(of: " ", with: "\u{00A0}") }
        let probeDetail = validProbe
            ? "\(CalibrationUnitConversion.displayNumber(Double(calibration.probeRadius!), digits: 3, locale: locale))\u{00A0}px "
                + "(\(keepTogether(provenance.probe?.rawValue ?? "Unknown source")))"
            : (provenance.probeNotMeasuredNote.map { "Not set (\($0))" } ?? "Not set")
        let originFlagged = originIsFlagged(calibration: calibration, provenance: provenance)
        var originDetail = "Origin: \(originFlagged ? "Flagged" : (originSource?.stateLabel ?? "Not set")) · Probe: \(probeDetail)"
        if let originResidual {
            originDetail += " · Fit\u{00A0}RMS\u{00A0}\(CalibrationUnitConversion.displayNumber(Double(originResidual), digits: 4, locale: locale))\u{00A0}px"
            // The excluded fraction reaches the reader who sees the NUMBER,
            // which is the reader who would otherwise over-trust it — the
            // owner's §6a decision, 2026-08-28. Shown whether the fit passed or
            // failed. The RMS is over ALL positions (`judgedOriginResidual`), the excluded ones too, and the row says so (#575).
            // A fit over the ROI says how many positions it stands on, always (#452).
            let region = calibration.origin?.regionFit
            let positions = region.map { "the ROI's \($0.positions) positions" } ?? "all positions"
            if let excluded = calibration.origin?.excludedFraction,
               excluded > Calibration.excludedFractionDisclosureFloor {
                originDetail += " over " + positions
                    + String(format: " (%.0f%% of them left out of the fit as outliers)", Double(excluded) * 100)
            } else if region != nil {
                originDetail += " over " + positions
            }
            if !calibration.originResidualIsAcceptable {
                originDetail += " (exceeds probe radius; recalibrate before quantitative use)"
            }
            if let region {
                originDetail += " · Standard error up to\u{00A0}"
                    + "\(CalibrationUnitConversion.displayNumber(Double(region.largestError), digits: 3, locale: locale))\u{00A0}px"
                    + (calibration.originRegionReachIsAcceptable
                        ? " over the scan, if the chosen Origin fit holds outside the ROI"
                        : " far from the ROI (over the \(CalibrationUnitConversion.displayNumber(Double(calibration.originRegionReachLimit ?? .nan), digits: 3, locale: locale))\u{00A0}px limit; make the ROI larger)")
            }
        }
        if !calibration.originWindowPullIsAcceptable, let bound = calibration.origin?.windowPullBoundPixels {
            originDetail += " · Window\u{00A0}pull up to "
                + "\(CalibrationUnitConversion.displayNumber(Double(bound), digits: 3, locale: locale))\u{00A0}px"
                + " (the window is mostly background; not for quantitative use)"
        }
        if !calibration.originBeamStopIsAcceptable {
            originDetail += " · Beam\u{00A0}stop over the direct beam"
                + (calibration.friedelFallbackIsTrusted
                    ? " (use Origin method Friedel)" : " (set the origin by hand; not for quantitative use)")
        }
        if calibration.originResidualIsAcceptable, !calibration.originFriedelResidualIsAcceptable {
            originDetail += " · Friedel fit over the 1\u{00A0}px limit (not for quantitative use)"
        }
        // Under a beam stop the Bragg-peak origin has no direct beam to find; the stop's own remedy above is the one hint (#454).
        // The hint judges the last fit, so it goes with it when the origin is set by hand (#584).
        if provenance.suggestsOriginFromBraggPeaks, calibration.originBeamStopIsAcceptable, calibration.originProvenance != .manual {
            // Two reasons set it (`AppState.calibrateOrigin`): a spot pattern, or a centre of mass scattered over 1 px (#324).
            // A scattered fit alone does not tell a spot pattern from atomic-resolution data, where there are no Bragg disks
            // and the scatter is the signal, so that hint names the case it serves (#459).
            let scattered = (originResidual ?? 0) > Calibration.centreOfMassScatterHintPixels
            originDetail += scattered
                ? " · Centre of mass scattered: on a spot pattern use Origin from Bragg Peaks (it detects the disks first)"
                : " · Spot pattern: use Origin from Bragg Peaks (it detects the disks first)"
        }
        // The radius the optics imply, where α, the voltage and the Q scale are known (#511); a typed radius more than 20 % off
        // it is flagged (a measured one is the data's own, and says so by its source).
        var probeFlag: String?
        if let expected = expectedProbeRadiusPixels(convergenceSemiAngleMrad: convergenceSemiAngleMrad, voltageKV: voltageKV,
                                                    calibration: calibration) {
            let expectedText = CalibrationUnitConversion.displayNumber(expected, digits: 3, locale: locale)
            originDetail += " · Expected\u{00A0}probe ≈\u{00A0}\(expectedText)\u{00A0}px from the convergence angle, voltage and Q scale"
            if provenance.probe == .manual, validProbe, let typed = calibration.probeRadius {
                let departure = abs(Double(typed) / expected - 1)
                if departure > typedProbeRadiusTolerance {
                    let percent = String(format: "%.0f", departure * 100)
                    originDetail += " (the typed radius is \(percent)\u{00A0}% off: check it and the Q scale)"
                    probeFlag = "typed probe radius \(percent) % off the \(expectedText) px the optics imply"
                }
            }
        }

        // The beam's own profile disagrees with the radius in force (#611): the row names both, and its button takes the other one.
        if let half = probeRadiusOffer(calibration: calibration, provenance: provenance), let radius = calibration.probeRadius {
            let halfText = CalibrationUnitConversion.displayNumber(Double(half), digits: 3, locale: locale)
            originDetail += " · At half maximum the beam's radius is \(halfText)\u{00A0}px: check which one fits the beam ("
                + (radius > half ? "strong disks or a bright background around it can make the probe radius too large)"
                    : "uneven brightness in it can make the probe radius too small)")
            let radiusText = CalibrationUnitConversion.displayNumber(Double(radius), digits: 3, locale: locale)
            probeFlag = "probe radius \(radiusText) px, but \(halfText) px at half maximum"
        }

        let flags = [originFlagged ? "centre of mass scattered; use Origin from Bragg Peaks" : nil, probeFlag].compactMap { $0 }
        let originFlag: String? = flags.isEmpty ? nil : flags.joined(separator: "; ")

        let validEllipse = calibration.hasEllipse
        let ellipseDetail: String
        if validEllipse, let a = calibration.ellipseA, let b = calibration.ellipseB,
           let theta = calibration.ellipseTheta {
            ellipseDetail = CalibrationUnitConversion.ellipseSummary(
                a: a, b: b, thetaDegrees: theta * 180 / .pi)
        } else {
            ellipseDetail = "No detector-distortion correction"
        }

        let validRotation = calibration.rotationRad?.isFinite == true
        var rotationDetail: String
        if let rotation = calibration.rotationRad, rotation.isFinite {
            rotationDetail = String(
                format: "%@%@", RQRotationConvention.displayText(fromApp: rotation),
                (calibration.transposeQR ?? false) ? " · transposed" : ""
            )
        } else {
            rotationDetail = "Scan and detector axes are not aligned"
        }
        if provenance.rotation == .importedFile, let note = provenance.rotationImportNote {
            rotationDetail += "\n" + note
        }

        let positiveQ = calibration.qPixelSize.map { $0.isFinite && $0 > 0 } ?? false
        let positiveR = calibration.rPixelSize.map { $0.isFinite && $0 > 0 } ?? false
        let validQ = positiveQ
            && CalibrationUnitConversion.isPhysicalReciprocalUnit(calibration.qPixelUnits)
        let validR = calibration.rPixelSize.flatMap {
            CalibrationUnitConversion.realAngstromPerPixel(
                value: $0, units: calibration.rPixelUnits
            )
        } != nil
        var qDetail: String
        if validQ, let size = calibration.qPixelSize, let units = calibration.qPixelUnits {
            qDetail = "\(CalibrationUnitConversion.displayNumber(size, locale: locale)) \(CalibrationUnitConversion.displayLabel(units))/px"
            // A caveat, not a verdict: the row keeps `.ready(.measuredInApp)`.
            if provenance.qScale == .measuredInApp, let caveat = provenance.qShellCaveat,
               caveat.pixelSize == size {
                qDetail += "\n" + caveat.text
            }
        } else if positiveQ, let size = calibration.qPixelSize {
            let units = calibration.qPixelUnits ?? "no units"
            qDetail = CalibrationUnitConversion.isPixelUnit(calibration.qPixelUnits)
                ? "Reciprocal dimensions remain in pixels (\(CalibrationUnitConversion.displayNumber(size, locale: locale)) \(CalibrationUnitConversion.displayLabel(units))/px)"
                : "Reciprocal scale lacks supported physical units (\(units))"
        } else {
            qDetail = "Reciprocal dimensions remain in pixels"
        }
        let rDetail: String
        if validR, let size = calibration.rPixelSize, let units = calibration.rPixelUnits {
            rDetail = "\(CalibrationUnitConversion.displayNumber(size, locale: locale)) \(CalibrationUnitConversion.displayLabel(units))/px"
        } else if positiveR, let size = calibration.rPixelSize {
            let units = calibration.rPixelUnits ?? "no units"
            rDetail = CalibrationUnitConversion.isPixelUnit(calibration.rPixelUnits)
                ? "Real-space dimensions remain in pixels (\(CalibrationUnitConversion.displayNumber(size, locale: locale)) \(CalibrationUnitConversion.displayLabel(units))/px)"
                : "Real-space scale lacks supported physical units (\(units))"
        } else {
            rDetail = "Real-space dimensions remain in pixels"
        }

        return CalibrationReadinessReport(items: [
            CalibrationReadinessItem(
                kind: .originProbe,
                // Three outcomes, not two. `.unusable` is reserved for the
                // case where the origin and probe are both *present* and it is
                // only the fit quality that fails — otherwise something really
                // is missing and the user does need to go measure it.
                status: originAndProbeReady
                    ? .ready(originProbeSource)
                    : (originSource != nil && validProbe ? .unusable : .missing),
                detail: originDetail,
                flag: originFlag,
                mixedSources: originProbeSource == .mixed
                    ? "origin \(originSource?.stateLabel ?? "Not set"), probe \(provenance.probe?.stateLabel ?? "Not set")" : nil
            ),
            CalibrationReadinessItem(
                kind: .ellipse,
                status: readyStatus(validEllipse, provenance.ellipse),
                detail: ellipseDetail
            ),
            CalibrationReadinessItem(
                kind: .rotation,
                status: readyStatus(validRotation, provenance.rotation),
                detail: rotationDetail
            ),
            CalibrationReadinessItem(
                kind: .qScale,
                status: readyStatus(validQ, provenance.qScale),
                detail: qDetail
            ),
            CalibrationReadinessItem(
                kind: .rScale,
                status: readyStatus(validR, provenance.rScale),
                detail: rDetail
            )
        ])
    }

    private static func readyStatus(
        _ valid: Bool,
        _ provenance: CalibrationValueProvenance?
    ) -> CalibrationReadinessStatus {
        guard valid else { return .missing }
        return .ready(provenance ?? .manual)
    }

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
    package nonisolated init(items: [CalibrationReadinessItem]) {
        self.items = items
    }
}
