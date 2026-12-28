//
//  CalibrationUnitConversion.swift
//  The units a pixel size may have, and the conversions between them.
//

import Foundation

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
