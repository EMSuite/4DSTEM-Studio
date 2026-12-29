//
//  CalibrationProvenance.swift
//  Where each calibration value came from: the file, the session, a measurement in the app, or by hand.
//

import Foundation

/// Where the detector origin currently shown by the aperture came from.
/// This is deliberately separate from `hasFittedOrigin`: a py4DSTEM file can
/// provide a trustworthy fitted *mean* without carrying the per-position maps
/// needed by analyses that require descan correction.
package nonisolated enum OriginProvenance: Equatable, Sendable {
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
    /// The beam's radius at half maximum on the mean pattern, around the origin in force (`ProbeHalfMaximum`, #611): a second measure
    /// beside the stored radius, which `CalibrationReadinessReport.probeRadiusOffer` compares with it. nil until a mean pattern and
    /// an origin exist; `AppState.measureProbeHalfMaximum` renews it with either.
    package var probeHalfMaximum: Float?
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
