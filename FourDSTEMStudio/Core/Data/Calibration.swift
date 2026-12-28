import Foundation
import DiffractoGeometry   // EllipseTransform: the ellipse correction is the kit's (2026-10-15)

/// Where the detector origin currently shown by the aperture came from.
/// This is deliberately separate from `hasFittedOrigin`: a py4DSTEM file can
/// provide a trustworthy fitted *mean* without carrying the per-position maps
/// needed by analyses that require descan correction.
package enum OriginProvenance: Equatable, Sendable {
    /// Detector geometry only; no calibration has supplied an origin.
    case geometricDefault
    /// py4DSTEM qx0_mean/qy0_mean metadata, converted to the app's axis frame.
    case fileMean
    /// Full fitted per-position qx0/qy0 maps loaded from a py4DSTEM file.
    case fileMaps
    /// Origin mean restored from the mac4DSTEM session companion.
    case sessionMean
    /// Full origin maps restored from the mac4DSTEM session companion.
    case sessionMaps
    /// Mean of the per-position origin map fitted in this app.
    case fitted
    /// The user moved the aperture center after loading or calibration.
    case manual

    package var displayName: String {
        switch self {
        case .geometricDefault: return "Geometric default (unfitted)"
        case .fileMean:         return "From file (qx0/qy0 mean)"
        case .fileMaps:         return "From file (fitted origin maps)"
        case .sessionMean:      return "From session file (origin mean)"
        case .sessionMaps:      return "From session file (origin maps)"
        case .fitted:           return "Fitted by calibration"
        case .manual:           return "Manual centre"
        }
    }

    package var readinessProvenance: CalibrationValueProvenance? {
        switch self {
        case .geometricDefault: return nil
        case .fileMean, .fileMaps: return .importedFile
        case .sessionMean, .sessionMaps: return .sessionSidecar
        case .fitted: return .measuredInApp
        case .manual: return .manual
        }
    }
}

/// Source of a calibration value shown by the preprocessing readiness guide.
/// This is tracked separately from the value itself so imported/session values
/// are never presented as measurements performed by this app.
package enum CalibrationValueProvenance: String, Equatable, Sendable {
    case importedFile = "Imported from file"
    case sessionSidecar = "Restored from session"
    case measuredInApp = "Measured in app"
    case manual = "Manual"
    case mixed = "Mixed sources"
    /// Set only on the ellipse, only by `CalibrationSession.applyEllipseFit`,
    /// when the user accepted a fit below the angular-coverage degeneracy
    /// bound (`EllipseCalibration`'s "anyway" path, 2026-09-15) on their own
    /// assertion that the annulus holds one ring. It is ready — the value is
    /// used by strain and ACOM exactly like any other ellipse — and shown as
    /// a warning, because the assertion is the user's, not the fit's.
    case fitAnyway = "Fitted anyway on sparse ring coverage"

    /// The short state word a readiness row shows (v2.5 step 4b).
    package var stateLabel: String {
        switch self {
        case .importedFile: "From file"
        case .sessionSidecar: "From session"
        case .measuredInApp: "Measured"
        case .manual: "Manual"
        case .mixed: "Mixed"
        case .fitAnyway: "Fit anyway"
        }
    }
}

/// Provenance for fields that do not already carry `OriginProvenance`.
/// A nil entry means no trustworthy value is currently active.
package nonisolated struct CalibrationProvenance: Equatable, Sendable {
    package var probe: CalibrationValueProvenance?
    package var ellipse: CalibrationValueProvenance?
    package var rotation: CalibrationValueProvenance?
    package var qScale: CalibrationValueProvenance?
    package var rScale: CalibrationValueProvenance?
    /// A caveat the file attached to its rotation (S15: an R–Q rotation this app
    /// exported before 2026-09-28 has an unknown sign). Shown on the R–Q row only
    /// while `rotation` is still `.importedFile`: measuring or typing it retires it.
    package var rotationImportNote: String?
    /// Why the origin run stored no probe radius (mac4DSTEM#203: several disks as bright as the beam). Shown on the
    /// Origin & probe row only while no probe radius is set; a typed, restored or measured radius needs no clearing.
    package var probeNotMeasuredNote: String?
    /// The last Calibrate Origin ran on a spot pattern (several disks as bright as the beam), where the centre of mass follows
    /// the spots and not the beam. The Origin & probe row then points to "Origin from Bragg Peaks"; that run clears it.
    package var suggestsOriginFromBraggPeaks = false
    /// What the session's record says against the origin it restored (#568): the row and the badge would otherwise forget it at a
    /// reopen. Read through `restoredOriginConcern(for:)`, so a new origin retires it.
    package var recordedOriginConcern: RestoredOriginConcern?

    package nonisolated enum RestoredOriginConcern: Equatable, Sendable { case setByHand, scattered }

    /// The recorded concern while the restored origin is still the one in force.
    package func restoredOriginConcern(for calibration: Calibration) -> RestoredOriginConcern? {
        switch calibration.originProvenance {
        case .sessionMaps, .sessionMean: recordedOriginConcern
        default: nil
        }
    }
    /// What the known-crystal Q calibration could NOT check about the scale it
    /// produced (lane Q, 2026-09-30): "Shell ratio unchecked — …". Shown on the
    /// Q row only while that row still describes the value it was written for —
    /// provenance still `.measuredInApp` AND the scale equal to `pixelSize` — so
    /// a typed, restored or rewound scale never carries another value's caveat.
    package var qShellCaveat: QShellCaveat?

    package nonisolated struct QShellCaveat: Equatable, Sendable {
        package var pixelSize: Double
        package var text: String
        package nonisolated init(pixelSize: Double, text: String) {
            self.pixelSize = pixelSize
            self.text = text
        }
    }

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
    package nonisolated init(probe: CalibrationValueProvenance? = nil, ellipse: CalibrationValueProvenance? = nil, rotation: CalibrationValueProvenance? = nil, qScale: CalibrationValueProvenance? = nil, rScale: CalibrationValueProvenance? = nil) {
        self.probe = probe
        self.ellipse = ellipse
        self.rotation = rotation
        self.qScale = qScale
        self.rScale = rScale
    }
}

/// One normalization contract for the physical sampling units accepted by
/// readiness, DPC/iDPC, ACOM scale setup, and reconstruction preprocessing.
/// Pixel labels deliberately do not pass: a positive value such as
/// `1 pixels/pixel` is metadata, but it is not a physical calibration.
package nonisolated enum CalibrationUnitConversion {
    /// Canonical labels offered by the manual calibration controls. File
    /// imports may use any accepted spelling below; manual edits normalize to
    /// one of these labels so the value and its physical meaning are explicit.
    package static let editableRealUnits = ["Å", "nm", "pm"]
    package static let editableReciprocalUnits = ["Å⁻¹", "nm⁻¹", "mrad"]

    package static func normalized(_ unit: String?) -> String {
        (unit ?? "")
            .precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "ångström", with: "angstrom")
    }

    package static func realAngstromPerPixel(value: Double, units: String?) -> Double? {
        guard value.isFinite, value > 0 else { return nil }
        switch normalized(units) {
        case "a", "å", "angstrom", "ang":
            return value
        case "nm", "nanometer", "nanometers", "nanometre", "nanometres":
            return value * 10
        case "pm", "picometer", "picometers", "picometre", "picometres":
            return value * 0.01
        default:
            return nil
        }
    }

    package static func canonicalEditableRealUnit(_ units: String?) -> String? {
        switch normalized(units) {
        case "a", "å", "angstrom", "ang":
            return "Å"
        case "nm", "nanometer", "nanometers", "nanometre", "nanometres":
            return "nm"
        case "pm", "picometer", "picometers", "picometre", "picometres":
            return "pm"
        default:
            return nil
        }
    }

    package static func reciprocalInvAngstromPerPixel(
        value: Double, units: String?, wavelengthAngstrom: Double? = nil
    ) -> Double? {
        guard value.isFinite, value > 0 else { return nil }
        switch normalized(units) {
        case "1/a", "1/å", "a^-1", "å^-1", "a⁻¹", "å⁻¹",
             "angstrom^-1", "angstrom⁻¹", "1/angstrom", "ang^-1", "ang⁻¹":
            return value
        case "1/nm", "nm^-1", "nm⁻¹", "1/nanometer", "1/nanometre",
             "nanometer^-1", "nanometer⁻¹", "nanometre^-1", "nanometre⁻¹":
            return value * 0.1
        case "mrad":
            guard let wavelengthAngstrom,
                  wavelengthAngstrom.isFinite, wavelengthAngstrom > 0 else { return nil }
            return value / (1_000 * wavelengthAngstrom)
        default:
            return nil
        }
    }

    package static func canonicalEditableReciprocalUnit(_ units: String?) -> String? {
        switch normalized(units) {
        case "1/a", "1/å", "a^-1", "å^-1", "a⁻¹", "å⁻¹",
             "angstrom^-1", "angstrom⁻¹", "1/angstrom", "ang^-1", "ang⁻¹":
            return "Å⁻¹"
        case "1/nm", "nm^-1", "nm⁻¹", "1/nanometer", "1/nanometre",
             "nanometer^-1", "nanometer⁻¹", "nanometre^-1", "nanometre⁻¹":
            return "nm⁻¹"
        case "mrad":
            return "mrad"
        default:
            return nil
        }
    }

    /// The label a stored unit is SHOWN with. A file or a restored session
    /// keeps the spelling it was written with ("A^-1", "1/nm"); live
    /// calibration writes the canonical one ("Å⁻¹"), so the same scale read
    /// two ways on screen (drives 2A/2B, 2026-09-30). Display boundary only —
    /// nothing stored changes, and a spelling nobody recognises is shown as
    /// it is rather than guessed.
    package static func displayLabel(_ units: String?) -> String {
        if ["px", "pix", "[pix]", "[px]", "pixel", "pixels"].contains(normalized(units)) { return "px" }
        return canonicalEditableReciprocalUnit(units)
            ?? canonicalEditableRealUnit(units)
            ?? units ?? ""
    }

    /// A number as the reader's locale writes it, at most `digits` significant
    /// digits, no grouping ("0,25" in de_DE, where `%g` always printed "0.25").
    /// DISPLAY ONLY: provenance, sidecar and export strings keep their own
    /// locale-free spelling.
    package static func displayNumber(
        _ value: Double, digits: Int = 6, locale: Locale = .autoupdatingCurrent
    ) -> String {
        guard value.isFinite else { return "—" }
        return value.formatted(
            .number.locale(locale).grouping(.never).precision(.significantDigits(1...digits)))
    }

    /// A count as the Mac's Region writes it ("29.964" in de_DE, "29,964" in en_US): status lines, the toolbar, inspector rows.
    /// DISPLAY ONLY: records, exports and the agent door keep plain digits.
    package static func displayCount(_ value: Int, locale: Locale = .autoupdatingCurrent) -> String {
        value.formatted(.number.locale(locale))
    }

    /// "12.35 ± 0.56": a value and its 1σ, the σ to two significant digits and the value to the same decimal place, at most
    /// four decimals; the rule of the Spectroscopy table. A σ that would print as zero at four decimals is "< 0.0001".
    /// Without a σ (nil, zero, not finite) the value alone, to one decimal. `locale` nil writes the C spelling a record keeps.
    package static func plusMinus(_ value: Double, _ sigma: Double?, locale: Locale? = .autoupdatingCurrent) -> String {
        func fixed(_ v: Double, _ places: Int) -> String {
            let c = String(format: "%.\(places)f", v)
            return locale.map { localizedDecimal(c, locale: $0) } ?? c
        }
        guard value.isFinite else { return "\u{2013}" }
        guard let sigma, sigma.isFinite, sigma > 0 else { return fixed(value, 1) }
        let places = max(0, min(4, 1 - Int(floor(log10(sigma)))))
        let shown = fixed(sigma, places)
        let isZero = !shown.contains { "123456789".contains($0) }
        return "\(fixed(value, places)) \u{00B1} " + (isZero ? "< " + fixed(0.0001, 4) : shown)
    }

    /// A line a record keeps in the C spelling ("Al 97.6 ± 0.5 · Si 1.5 ± 0.3"), shown with the Region's decimal mark. A line
    /// has no thousands separators, so only the mark changes. DISPLAY ONLY.
    package static func localizedRecordLine(_ line: String, locale: Locale = .autoupdatingCurrent) -> String {
        guard let mark = locale.decimalSeparator, mark != "." else { return line }
        // A lookahead keeps the second digit unconsumed, so "1.2.3" style runs and adjacent numbers are all reached.
        return line.replacing(#/(\d)\.(?=\d)/#) { "\($0.1)\(mark)" }
    }

    /// A C-formatted number ("0.88", "1.16e+04", "-0.02908") with the locale's own decimal mark: the one way colorbars, scale
    /// bars and histogram readouts localise, so a screen never mixes "0,2 Å⁻¹" with "0.88". The digits are the C-format ones
    /// as always (en output is byte-identical); only the mark changes. DISPLAY ONLY, exports burn with en_US_POSIX.
    package static func localizedDecimal(_ cFormatted: String, locale: Locale = .autoupdatingCurrent) -> String {
        guard let mark = locale.decimalSeparator, mark != "." else { return cFormatted }
        return cFormatted.replacingOccurrences(of: ".", with: mark)
    }

    /// The detector ellipse as the readiness row, the Prepare row and the status
    /// line print it. a and b are semi-axes in detector pixels (py4DSTEM's
    /// qx/qy convention; `CalibrationReReference` rescales them as lengths),
    /// θ the tilt of the a axis from qx in degrees. Display only.
    package static func ellipseSummary(
        a: Double, b: Double, thetaDegrees: Double, locale: Locale = .autoupdatingCurrent
    ) -> String {
        "a \(displayNumber(a, digits: 4, locale: locale)) px · b \(displayNumber(b, digits: 4, locale: locale)) px"
            + " · θ \(RQRotationConvention.degreesText(thetaDegrees, locale: locale))"
    }

    package static func isPhysicalReciprocalUnit(_ units: String?) -> Bool {
        if normalized(units) == "mrad" { return true }
        return reciprocalInvAngstromPerPixel(value: 1, units: units) != nil
    }

    package static func isPixelUnit(_ units: String?) -> Bool {
        switch normalized(units) {
        case "px", "pix", "[pix]", "[px]", "pixel", "pixels", "1", "1/px", "1/pixel", "1/pixels":
            return true
        default:
            return false
        }
    }
}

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
            if let excluded = calibration.origin?.excludedFraction,
               excluded > Calibration.excludedFractionDisclosureFloor {
                originDetail += String(
                    format: " over all positions (%.0f%% of them left out of the fit as outliers)",
                    Double(excluded) * 100
                )
            }
            if !calibration.originResidualIsAcceptable {
                originDetail += " (exceeds probe radius; recalibrate before quantitative use)"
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

    /// RMS of measured minus fitted origins, over EVERY scan position.
    package var rmsResidual: Float? {
        guard let measuredX, let measuredY,
              measuredX.count == fittedX.count,
              measuredY.count == fittedY.count,
              !measuredX.isEmpty else { return nil }
        let count = measuredX.count

        var accumulator = 0.0   // Double, as in `Calibration.meanOrigin`
        for index in 0..<count {
            let dx = Double(measuredX[index]) - Double(fittedX[index])
            let dy = Double(measuredY[index]) - Double(fittedY[index])
            accumulator += dx * dx + dy * dy
        }
        return Float((accumulator / Double(count)).squareRoot())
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
    package nonisolated init(width: Int, height: Int, measuredX: [Float]?, measuredY: [Float]?, fittedX: [Float], fittedY: [Float], excludedFraction: Float? = nil, robustResidual: Float? = nil, originValidity: [Bool]? = nil, windowPullBoundPixels: Float? = nil, beamStopCoversBeam: Bool? = nil, friedelFallbackResidualPixels: Float? = nil, measuredByFriedel: Bool? = nil) {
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
    /// `NoisyOriginTests` (4 px probe): at 3 counts per pixel the fit is 2.69 px
    /// off with an RMS residual of 1.20 px against an 8.26 px radius, and the
    /// residual test trusted it. The bias is the background inside the origin
    /// window: each centre-of-mass pass moves the centre only the beam's share
    /// of the way to the beam, so a pattern whose window is mostly background
    /// stays near where its search started. The pull bound reads 6.5 px there,
    /// 1.85 px at 5 counts (fit 0.29 px off), 0.07 px at 10 counts (fit 0.04 px
    /// off) and below 0.001 px on the demo cubes. The 1 px limit therefore
    /// refuses the 5-count cube too, whose fit is good to 0.3 px: the bound
    /// over-states the bias (the fit error is 0.15 to 0.6 of it), so a refused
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

    /// All four tests: the residual (scatter, `originResidualIsAcceptable`),
    /// since 2026-10-31 the window pull (bias, `originWindowPullIsAcceptable`),
    /// the beam stop (`originBeamStopIsAcceptable`) and, for a Friedel run,
    /// the 1 px residual limit (`originFriedelResidualIsAcceptable`).
    package var originFitIsSane: Bool {
        originResidualIsAcceptable && originWindowPullIsAcceptable && originBeamStopIsAcceptable
            && originFriedelResidualIsAcceptable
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
        guard !originResidualIsAcceptable, let residual = judgedOriginResidual else { return nil }
        let excluded = origin?.excludedFraction
        let scope = (excluded ?? 0) > Self.excludedFractionDisclosureFloor
            ? String(format: " over all scan positions, %.0f%% of them left out of the fit as outliers,",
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
            measuredByFriedel: measuredByFriedel
        )
    }
}
