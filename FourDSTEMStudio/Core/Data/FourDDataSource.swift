//
//  FourDDataSource.swift
//  Role: The abstraction over a 4D-STEM data file, so FourDArray and AppState
//        work identically against HDF5 (H5Reader) or Gatan DM4 (DM4Reader).
//
//  All conformers are actors (file access is serialized off the main thread).
//  Reads return Float32 regardless of the on-disk dtype; a reader that can also
//  hand out a view's tiles at the stored bit depth (for the resident cube, #260)
//  says so with `storedElementType(for:)`.
//

import Foundation
import FormatoCore

/// How a data file is named in a message the user reads.
///
/// The readers all knew the file by its absolute path and printed it. On a
/// public repo, in a screenshot, in a pasted bug report, that path is the
/// user's home directory, their volume names and their folder structure —
/// none of which helps them fix a file that will not open. The message names
/// the file; the log and the recents list still hold the whole path.
package nonisolated func displayFileName(_ path: String) -> String {
    let name = (path as NSString).lastPathComponent
    return name.isEmpty ? path : name
}

/// Contiguous scan-row tile in app order `[tileRy,Rx,Qy,Qx]`.
package nonisolated struct FourDScanTile: Sendable {
    package let yRange: Range<Int>
    package let scanWidth: Int
    package let detectorHeight: Int
    package let detectorWidth: Int
    package let pixels: [Float]

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
    package nonisolated init(yRange: Range<Int>, scanWidth: Int, detectorHeight: Int, detectorWidth: Int, pixels: [Float]) {
        self.yRange = yRange
        self.scanWidth = scanWidth
        self.detectorHeight = detectorHeight
        self.detectorWidth = detectorWidth
        self.pixels = pixels
    }
}

/// Contiguous view scan rows at the stored bit depth, in app order
/// `[tileRy,Rx,Qy,Qx]`, little-endian: what the resident cube holds (#260).
package nonisolated struct FourDStoredTile: Sendable {
    package let yRange: Range<Int>
    package let dataType: FormatoDataType
    package let bytes: Data

    package nonisolated init(yRange: Range<Int>, dataType: FormatoDataType, bytes: Data) {
        self.yRange = yRange
        self.dataType = dataType
        self.bytes = bytes
    }
}

/// Per-position origin arrays read from a py4DSTEM calibration bundle. Values
/// stay in py4DSTEM's detector-axis frame here; AppState performs the single
/// documented qx/qy -> app y/x conversion when activating the dataset.
package nonisolated struct PixelOriginMaps: Sendable {
    /// py4DSTEM real-space array shape [R_Nx, R_Ny].
    package var shape: [Int]
    package var fittedQX: [Double]
    package var fittedQY: [Double]
    package var measuredQX: [Double]? = nil
    package var measuredQY: [Double]? = nil
    /// `OriginMaps.windowPullBoundPixels`, carried by this app's session sidecar
    /// (`SessionSidecarFormat.originWindowPullAttribute`); nil from py4DSTEM files
    /// and from sessions saved before 2026-10-31 (unknown).
    package var windowPullBoundPixels: Double? = nil
    /// `OriginMaps.beamStopCoversBeam` and `friedelFallbackResidualPixels`, carried the same way
    /// (`SessionSidecarFormat.originBeamStopAttribute`, `originFriedelFallbackAttribute`); nil when absent (unknown).
    package var beamStopCoversBeam: Bool? = nil
    package var friedelFallbackResidualPixels: Double? = nil
    /// `OriginMaps.measuredByFriedel` (`SessionSidecarFormat.originMethodAttribute`); nil when absent (unknown).
    package var measuredByFriedel: Bool? = nil
    /// `OriginMaps.fitRegion` (`SessionSidecarFormat.originFitRegionAttribute`); nil when absent (the whole scan).
    package var fitRegion: [Bool]? = nil

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
    package nonisolated init(shape: [Int], fittedQX: [Double], fittedQY: [Double], measuredQX: [Double]? = nil, measuredQY: [Double]? = nil) {
        self.shape = shape
        self.fittedQX = fittedQX
        self.fittedQY = fittedQY
        self.measuredQX = measuredQX
        self.measuredQY = measuredQY
    }
}

extension PixelOriginMaps {
    /// The origin gate's five fields as the text root attributes this app writes beside origin maps
    /// (`SessionSidecarFormat.origin*Attribute`), in the session sidecar and in the calibrated-cube export alike.
    /// A field that is unknown (nil, or a length that is not finite and non-negative) writes nothing.
    package nonisolated var gateAttributes: [String: String] {
        var out: [String: String] = [:]
        if let pull = windowPullBoundPixels, pull.isFinite, pull >= 0 {
            out[SessionSidecarFormat.originWindowPullAttribute] = String(pull)
        }
        if let stop = beamStopCoversBeam {
            out[SessionSidecarFormat.originBeamStopAttribute] = stop ? "true" : "false"
        }
        if let fallback = friedelFallbackResidualPixels, fallback.isFinite, fallback >= 0 {
            out[SessionSidecarFormat.originFriedelFallbackAttribute] = String(fallback)
        }
        if let friedel = measuredByFriedel {
            out[SessionSidecarFormat.originMethodAttribute] = friedel ? "friedel" : "centreOfMass"
        }
        // An HDF5 attribute holds 64 KB. A rectangle or a circle takes two short numbers per scan row, far below it.
        if let region = fitRegion.map(Self.runs), region.utf8.count < 60_000 {
            out[SessionSidecarFormat.originFitRegionAttribute] = region
        }
        return out
    }

    /// A scan mask as run lengths, row by row through the whole scan: the positions outside first, then inside, outside, and so on.
    package nonisolated static func runs(_ mask: [Bool]) -> String {
        var lengths: [Int] = [0], inside = false
        for value in mask {
            if value != inside { lengths.append(0); inside = value }
            lengths[lengths.count - 1] += 1
        }
        return lengths.map(String.init).joined(separator: " ")
    }

    /// The inverse of `runs`; nil for text that is not a list of lengths of exactly `count` positions.
    package nonisolated static func mask(runs text: String, count: Int) -> [Bool]? {
        var mask: [Bool] = [], inside = false
        for part in text.split(separator: " ") {
            guard let length = Int(part), length >= 0, length <= count - mask.count else { return nil }
            mask.append(contentsOf: repeatElement(inside, count: length))
            inside.toggle()
        }
        return mask.count == count ? mask : nil
    }

    /// The inverse of `gateAttributes`: each field from its root attribute, read through `text`. An attribute that is
    /// absent or does not parse leaves its field nil (unknown, which the origin gate does not refuse); a file written
    /// before the field existed reads that way.
    package nonisolated mutating func readGateAttributes(_ text: (String) -> String?) {
        if let value = text(SessionSidecarFormat.originWindowPullAttribute).flatMap(Double.init),
           value.isFinite, value >= 0 {
            windowPullBoundPixels = value
        }
        switch text(SessionSidecarFormat.originBeamStopAttribute) {
        case "true": beamStopCoversBeam = true
        case "false": beamStopCoversBeam = false
        default: break
        }
        if let value = text(SessionSidecarFormat.originFriedelFallbackAttribute).flatMap(Double.init),
           value.isFinite, value >= 0 {
            friedelFallbackResidualPixels = value
        }
        switch text(SessionSidecarFormat.originMethodAttribute) {
        case "friedel": measuredByFriedel = true
        case "centreOfMass": measuredByFriedel = false
        default: break
        }
        fitRegion = text(SessionSidecarFormat.originFitRegionAttribute).flatMap { Self.mask(runs: $0, count: fittedQX.count) }
    }
}

/// The accelerating voltage as the app holds it (kV) and as a file's root
/// attribute spells it. ONE rule for both directions: the opener
/// (`AppState.activate`) and the export's raw-file door read the attribute
/// through `kilovolts(fromAttribute:)`, and the datacube writer stamps the same
/// `attributeName`, so the spelling and the unit rule cannot drift between a
/// file the app wrote and a file it opens.
package nonisolated enum AcceleratingVoltage {
    /// The HDF5 root attribute ("/"): a scalar double.
    package static let attributeName = "accelerating_voltage"

    /// py4DSTEM metadata commonly stores eV while microscope UIs and DM tags
    /// expose kV (a DM4's "Microscope Info.Voltage" is in volts): one app
    /// convention, kV. Values above 1000 are read as eV. Deliberately no
    /// finite/positive filter here — the opener has always taken the stored
    /// number as is, and `CalibrationSession.hasUsableVoltage` judges it.
    package static func kilovolts(fromAttribute raw: Double) -> Double {
        raw > 1_000 ? raw / 1_000 : raw
    }

    /// The root attribute naming the voltage's unit ("kV"), written beside it by this app's datacube export since
    /// 2026-10-30. Without it a session voltage above 1000 kV reopened divided by 1000 (the rule above).
    package static let unitsAttributeName = "accelerating_voltage_units"

    /// `raw` in kV, by its stated unit: "kV" as is, "V" or "eV" divided by 1000 (the electron energy in eV is the voltage
    /// in V). No unit, or one this does not know: the rule above, as every file before the unit was written.
    package static func kilovolts(fromAttribute raw: Double, units: String?) -> Double {
        switch units?.trimmingCharacters(in: .whitespaces).lowercased() {
        case "kv": return raw
        case "v", "ev": return raw / 1_000
        default: return kilovolts(fromAttribute: raw)
        }
    }

    /// The file's accelerating voltage in kV, from its root attributes; nil when it has none.
    package static func kilovolts(from reader: any FourDDataSource) async -> Double? {
        guard let raw = await reader.readDoubleAttribute(attributeName, onObjectPath: "/") else { return nil }
        return kilovolts(fromAttribute: raw, units: await reader.readStringAttribute(unitsAttributeName, onObjectPath: "/"))
    }
}

/// Pixel-size calibration read from the file, when the format carries it
/// (DM4 does; plain HDF5 usually doesn't). Units are the file's own strings
/// (Gatan: "nm" real-space, "1/nm" diffraction).
package nonisolated struct PixelCalibration: Sendable {
    package var rSize: Double?
    package var rUnits: String?
    package var qSize: Double?
    package var qUnits: String?
    /// py4DSTEM QR_flip (detector axes transposed relative to scan), if stored.
    package var qrFlip: Bool?

    // py4DSTEM origin/ellipse calibration, kept under py4DSTEM's own names
    // and axis frame to avoid a silent swap: py4DSTEM patterns are indexed
    // (qx, qy) with qx along the FIRST (row) axis, so its qx corresponds to
    // this app's detector y and its qy to this app's detector x. Convert at
    // the point of use, not here.
    /// Mean fitted beam origin along py4DSTEM's qx (first/row) axis, px.
    package var qx0Mean: Double? = nil
    /// Mean fitted beam origin along py4DSTEM's qy (second/column) axis, px.
    package var qy0Mean: Double? = nil
    /// Elliptical distortion parameters (py4DSTEM keys "a", "b", "theta";
    /// theta in radians).
    package var ellipseA: Double? = nil
    package var ellipseB: Double? = nil
    package var ellipseTheta: Double? = nil
    /// py4DSTEM QR_rotation in radians.
    package var qrRotationRad: Double? = nil
    /// `RQRotationConvention.marker` when `qrRotationRad` is in py4DSTEM's
    /// convention and this app wrote it (sidecars since 2026-09-28); nil for
    /// older sidecars, which hold the app's own sign (ADR 040).
    package var qrRotationConvention: String? = nil
    /// Set by `H5Reader` when `qrRotationRad` comes from a datacube this app
    /// wrote before 2026-09-28, whose sign the file cannot prove
    /// (`RQRotationConvention.legacyNote`); the value itself is passed through
    /// unchanged. nil otherwise.
    package var qrRotationNote: String? = nil
    /// Set by the readers when the file carries an ellipse (`a` or `b`) that is
    /// not one (`Calibration.acceptedEllipse`: a non-positive or non-finite
    /// semi-axis, or a missing member of the triple): the ellipse is refused
    /// whole, and this says so by name (`ellipseRefusal(a:b:theta:)`) instead
    /// of leaving the Ellipse row reading "not set". nil otherwise.
    package var ellipseRefusalNote: String? = nil

    /// The words for a file ellipse the readers refuse, or nil when the file
    /// carries none (`a` and `b` both absent) or carries a valid one.
    package nonisolated static func ellipseRefusal(a: Double?, b: Double?, theta: Double?) -> String? {
        guard a != nil || b != nil else { return nil }
        if let a, let b, let theta, a.isFinite, b.isFinite, theta.isFinite, a > 0, b > 0 { return nil }
        func text(_ v: Double?) -> String {
            guard let v else { return "missing" }
            return v.isFinite ? String(format: "%.6g", v) : "\(v)"
        }
        var why: [String] = []
        if a == nil || b == nil || theta == nil { why.append("the triple is incomplete") }
        for (name, v) in [("a", a), ("b", b)] {
            if let v, !(v.isFinite && v > 0) { why.append("semi-axis \(name) is not a positive number") }
        }
        if let theta, !theta.isFinite { why.append("theta is not finite") }
        return "The file ellipse (a = \(text(a)), b = \(text(b)), theta = \(text(theta))) was refused: "
            + why.joined(separator: ", ") + ". No elliptical correction is applied; fit the ellipse in the app or "
            + "enter it manually."
    }
    /// Probe radius returned by py4DSTEM probe-size fitting, in detector px.
    package var probeSemiangle: Double? = nil
    /// Fitted (and optionally measured) per-position origins from py4DSTEM.
    package var originMaps: PixelOriginMaps? = nil

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
    package nonisolated init(rSize: Double? = nil, rUnits: String? = nil, qSize: Double? = nil, qUnits: String? = nil, qrFlip: Bool? = nil, qx0Mean: Double? = nil, qy0Mean: Double? = nil, ellipseA: Double? = nil, ellipseB: Double? = nil, ellipseTheta: Double? = nil, qrRotationRad: Double? = nil, probeSemiangle: Double? = nil, originMaps: PixelOriginMaps? = nil) {
        self.rSize = rSize
        self.rUnits = rUnits
        self.qSize = qSize
        self.qUnits = qUnits
        self.qrFlip = qrFlip
        self.qx0Mean = qx0Mean
        self.qy0Mean = qy0Mean
        self.ellipseA = ellipseA
        self.ellipseB = ellipseB
        self.ellipseTheta = ellipseTheta
        self.qrRotationRad = qrRotationRad
        self.probeSemiangle = probeSemiangle
        self.originMaps = originMaps
    }
}

/// A probe image the file carries beside its datacube — py4DSTEM's vacuum
/// probe. Two layouts exist and both are read: legacy v0.12
/// `diffractionslices/<name>/data`, (Qx, Qy) or (Qx, Qy, N) with the slices
/// LAST (read_v0_12.py get_diffractionslice_from_grp); and the modern `Probe`
/// class, (2, Qx, Qy) with the slices FIRST — `data[0]` the probe, `data[1]`
/// its kernel (braggvectors/probe.py:56-71). Only images whose detector shape
/// matches the cube's are candidates; a kernel must live on the cube's grid.
package nonisolated struct ProbeCandidate: Sendable, Equatable {
    package let path: String
    package let qy: Int
    package let qx: Int
    /// 1 for a single image; N for a stack, of which slice 0 is read.
    package let sliceCount: Int
    /// True for the modern (N, Qx, Qy) layout, false for (Qx, Qy, N).
    package let slicesFirst: Bool

    package init(path: String, qy: Int, qx: Int, sliceCount: Int, slicesFirst: Bool = false) {
        self.path = path; self.qy = qy; self.qx = qx; self.sliceCount = sliceCount; self.slicesFirst = slicesFirst
    }
}

package protocol FourDDataSource: Actor {
    /// Probe images in the file on the detector grid (`qy`, `qx`). Empty when
    /// the format carries none — the default for every reader but HDF5.
    func probeCandidates(detectorQY qy: Int, detectorQX qx: Int) throws -> [ProbeCandidate]

    /// Slice 0 of a candidate as `qy * qx` row-major floats on the detector
    /// grid (a bare array, so readers compile without `DiffractionPattern`).
    func readProbe(_ candidate: ProbeCandidate) throws -> [Float]

    /// The primary 4D datacube in the file, at **full extent**. A crop is a
    /// `LoadView` of this, never a different discovery result.
    func discoverPrimaryDataset() throws -> DatasetDescriptor

    /// What this reader pushes into its own I/O for **this view**, versus
    /// applies in memory.
    ///
    /// **Declared, never assumed** (decided 2026-08-18), and it takes the view
    /// because the answer is not a property of the format alone: HDF5's
    /// hyperslab skips cropped-out bytes on a *contiguous* dataset, but a
    /// chunked one is read and decompressed a whole chunk at a time, so a crop
    /// inside a chunk skips nothing. Measured 2026-08-18 on a gzip-chunked
    /// (16,16,256,256) f4 dataset with chunks (1,16,256,256): reading 1/64 of
    /// the detector pixels took 0.135 s against 0.137 s for all of them. The raw
    /// formats that store patterns contiguously make a scan crop a seek but a
    /// detector crop a slice after the read. DM4 permits either pair to be
    /// contiguous and therefore reports neither saving conservatively.
    ///
    /// The app records this in provenance, so the saving is never overstated —
    /// which is the whole reason the declaration exists rather than being
    /// inferred from the format name.
    nonisolated func loadPushdown(for view: LoadView) -> LoadPushdown

    // Every read takes a `LoadView`, not a bare descriptor. All scan and
    // detector indices below are in **view** coordinates, starting at 0; the
    // reader adds the view's offsets to reach the source. Passing the view
    // rather than the descriptor is what stops a reader from being handed a
    // cropped shape with no idea where that shape sits in the file — the state
    // three of these conformers were in before 2026-08-18, when the descriptor
    // was accepted and never read.

    /// One CBED pattern [Qy*Qx] at view scan position (ry, rx).
    func readPattern(_ view: LoadView, ry: Int, rx: Int) throws -> [Float]
    /// One view scan row [Rx*Qy*Qx] for a fixed ry (chunk-friendly streaming).
    func readScanRow(_ view: LoadView, ry: Int) throws -> [Float]
    /// Contiguous view scan rows `[yRange.count,Rx,Qy,Qx]`. Whole-cube analyses
    /// use this bounded unit instead of requiring a resident float32 datacube.
    func readScanTile(_ view: LoadView,
                      yRange: Range<Int>) throws -> FourDScanTile
    /// A scalar attribute (e.g. accelerating voltage), or nil if absent.
    func readDoubleAttribute(_ name: String, onObjectPath path: String) -> Double?
    /// A scalar text attribute (e.g. the voltage's unit), or nil if absent; nil for every format but HDF5.
    func readStringAttribute(_ name: String, onObjectPath path: String) -> String?
    /// Pixel sizes/units from file metadata, or nil if the format has none.
    func pixelCalibration() -> PixelCalibration?

    /// The element type `readStoredScanTile` hands out for `view`, or nil when
    /// this reader cannot read the view at its stored bit depth (a binned view,
    /// which is computed in Float32, or a format path without a stored read).
    /// Decides what the resident cube holds and how many bytes it is admitted
    /// at, so it must answer exactly what `readStoredScanTile` returns.
    nonisolated func storedElementType(for view: LoadView) -> FormatoDataType?
    /// Contiguous view scan rows at the stored bit depth; only called when
    /// `storedElementType(for:)` is non-nil. Converting it with
    /// `FormatoDataType.convertToFloat32` gives `readScanTile`'s pixels bit for bit.
    func readStoredScanTile(_ view: LoadView, yRange: Range<Int>) throws -> FourDStoredTile
}

package extension FourDDataSource {
    func readStringAttribute(_ name: String, onObjectPath path: String) -> String? { nil }
    func probeCandidates(detectorQY qy: Int, detectorQX qx: Int) throws -> [ProbeCandidate] { [] }
    func readProbe(_ candidate: ProbeCandidate) throws -> [Float] {
        throw FourDDataSourceError.noProbe(candidate.path)
    }
    nonisolated func storedElementType(for view: LoadView) -> FormatoDataType? { nil }
    func readStoredScanTile(_ view: LoadView, yRange: Range<Int>) throws -> FourDStoredTile {
        throw FourDDataSourceError.noStoredRead
    }
}

extension FourDDataSource {
    /// The element type a resident cube of `view` holds: the stored type when the
    /// reader hands it out and it is at most four bytes, else Float32 (binned or
    /// processed views, 8-byte types, readers without a stored read).
    package nonisolated func residentElementType(for view: LoadView) -> FormatoDataType {
        guard let stored = storedElementType(for: view), stored.isHeldAsStored else { return .float32 }
        return stored
    }

    /// Bytes a resident cube of `view` holds (#260): the view's element count at
    /// `residentElementType(for:)`. What the Keep-in-memory switch and the
    /// admission rule weigh.
    package nonisolated func residentByteCount(for view: LoadView) -> Int {
        view.descriptor.shape.reduce(1, *) * residentElementType(for: view).byteSize
    }
}

package nonisolated enum FourDDataSourceError: Error, LocalizedError {
    case noProbe(String)
    case noStoredRead
    package var errorDescription: String? {
        switch self {
        case .noProbe(let path): "This reader cannot read a probe image at \(path)."
        case .noStoredRead: "This reader cannot read the data at its stored bit depth."
        }
    }
}
