//
//  FileRouting.swift
//  Role: Open routes by content (FormatoKit 0.9: `FormatoLoader.sniff`, the extension picks the candidates and the first bytes confirm
//        them) instead of an extension switch; and the single spectrum of an `.msa` file as a one-pixel spectrum image, and back
//        (`MSAWriter`) so the Spectroscopy room can read and write the format. The 4D readers stay the app's (EMPAD, MIB, ARINA, blockfile, Direct Electron and HDF5
//        4D files have their own options; the kit names them and says `useDedicatedReader`). Pure: no AppState, no UI.
//

import Foundation
import Formato
import FormatoArina
import FormatoCore
import FormatoEMD
import FormatoHDF5
import FormatoMRC
import FormatoMSA
import SpectroCore
import UniformTypeIdentifiers

/// Where an Open goes.
package nonisolated enum OpenRoute: Equatable, Sendable {
    /// A Gatan DM3/DM4 file: the app's `DM4Reader` (3D to 4D reshape, kept on purpose).
    case digitalMicrograph
    case merlinMIB
    case empad
    /// A DECTRIS ARINA master file (`_master.h5`): `DetectorScanReader`.
    case arina
    /// A NanoMEGAS blockfile (`.blo`): `DetectorScanReader`.
    case blockfile
    /// A NumPy array (`.npy`): `DetectorScanReader`.
    case numpy
    /// HyperSpy's `.zspy`, a Zarr store as a zip archive or a folder: `DetectorScanReader`.
    case hyperSpyStore
    /// A 4D-STEM movie of a Direct Electron camera (`_movie.mrc` with its `_info.txt`): `DetectorScanReader`.
    case directElectron
    /// HDF5 (py4DSTEM, EMD, HyperSpy's .hspy, Velox with a cube): `H5Reader`.
    case hdf5
    /// A single spectrum (`.msa`): the Spectroscopy room as a one-pixel spectrum image.
    case singleSpectrum
    /// Not a 4D dataset: the sentence says what the file is.
    case refused(String)
}

package nonisolated enum FileRouting {
    /// The extensions File › Open and the other dataset pickers offer. HyperSpy's .hspy is HDF5 and routes by its first bytes
    /// like .h5 (#458); it was missing here, so the panel greyed it out. Of the .mrc files only Direct Electron's scans open: Info.plist
    /// does not name them, or the Finder would offer the app for every image.
    package static let openPanelExtensions = ["h5", "hdf5", "hspy", "emd", "dm4", "dm3", "mib", "raw", "xml", "blo", "npy", "zspy", "mrc"]

    /// Those extensions as types for a file picker. A .zspy can also be a folder: Info.plist declares it as a package, so a picker and
    /// the Finder show it as one item, and it has a type of its own.
    package static var openPanelTypes: [UTType] {
        (openPanelExtensions.map { UTType(filenameExtension: $0) } + [UTType(filenameExtension: "zspy", conformingTo: .package)]).compactMap { $0 }
    }

    /// Whether `url` is a dataset that is a folder: HyperSpy writes a .zspy as one unless it is told otherwise.
    package static func isFolderDataset(_ url: URL) -> Bool {
        var isFolder: ObjCBool = false
        return url.pathExtension.lowercased() == "zspy" && FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue
    }

    /// The route for `path`. `.raw` is EMPAD's data file (the kit names only its `.xml`); a file whose extension the kit does not
    /// know but whose first bytes are HDF5 still goes to the HDF5 reader, as every unknown extension did before.
    package static func route(path: String) -> OpenRoute {
        let name = (path as NSString).lastPathComponent
        let ext = (path as NSString).pathExtension.lowercased()
        switch FormatoLoader.sniff(path: path) {
        case .digitalMicrograph: return .digitalMicrograph
        case .merlinMIB: return .merlinMIB
        case .empad: return .empad
        case .npy: return .numpy
        case .hyperSpy where ext == "zspy": return .hyperSpyStore
        // FormatoKit 0.19 names HyperSpy's .hspy (it sniffed as unknown and reached the HDF5 reader by its signature): the same route.
        case .hdf5, .veloxEMD, .hyperSpy:
            if let master = arinaMaster(ofDataFile: path) {
                return .refused("\(name) holds one part of a DECTRIS ARINA scan. The whole scan is read from its master file: open \(master).")
            }
            return .hdf5
        case .arina: return .arina
        case .blockfile: return .blockfile
        // The kit reads TVIPS streams, but has met no real recording: not opened until one was checked (FormatoKit#97).
        case .tvips: return .refused("\(name) is a TVIPS recording, which 4DSTEM Studio does not open yet.")
        case .msa: return .singleSpectrum
        case .tiff: return .refused("\(name) is a TIFF image, not a 4D dataset.")
        case .mrc:
            if DEMovieReader.infoFile(ofMovie: path) != nil { return .directElectron }
            return .refused("\(name) is an MRC image or stack, not a 4D dataset."
                + (name.lowercased().hasSuffix("_movie.mrc") ? " A 4D-STEM movie of a Direct Electron camera opens with its _info.txt file beside it." : ""))
        case .tia: return .refused("\(name) is a TIA (.ser or .emi) file, which 4DSTEM Studio does not open; Electron Microscopy Studio does.")
        // FormatoKit 0.24 names the SEM-EDS files (Bruker, EDAX, JEOL).
        case .brukerEDS, .edaxEDS, .jeolEDS: return .refused("\(name) is a SEM-EDS file, not a 4D dataset.")
        case .unknown:
            // A file the app may not read sniffs as unknown too: say it can't be read, not that its format is wrong (#356).
            if let reason = unreadableReason(path) {
                return .refused("\(name) can't be read: \(reason). Open it with File › Open, which gives the app access to it.")
            }
            if ext == "raw" { return .empad }
            if hasHDF5Signature(path) { return .hdf5 }
            return .refused("\(name) is not a format the app opens (or its extension and its first bytes disagree).")
        }
    }

    /// Why `path` cannot be opened for reading (the system's words, e.g. "Operation not permitted"), or nil when it can.
    package static func unreadableReason(_ path: String) -> String? {
        let fd = open(path, O_RDONLY)
        guard fd < 0 else { close(fd); return nil }
        return String(cString: strerror(errno))
    }

    /// The master file's name when `path` is one of the data files (`scan_data_000001.h5`) that an ARINA master beside it names, and the
    /// master opens the scan, or would with the access that opening it asks for. Any other data file opens by itself, as a line of patterns.
    private static func arinaMaster(ofDataFile path: String) -> String? {
        let name = (path as NSString).lastPathComponent
        guard let part = name.range(of: #"_data_\d{6}\.h5$"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let master = name[..<part.lowerBound] + "_master.h5"
        let beside = ((path as NSString).deletingLastPathComponent as NSString).appendingPathComponent(String(master))
        guard FileManager.default.fileExists(atPath: beside) else { return nil }
        guard CompanionFolder.canOpen(beside) else { return String(master) }                 // the sandbox hides it until it is opened
        let names = CompanionFolder.arinaDataFiles(named: URL(fileURLWithPath: beside)).sorted(), folder = (beside as NSString).deletingLastPathComponent as NSString
        guard names.contains(name) else { return nil }
        // With its rows and columns stated a scan opens up to its last file that is there: a thousand data files are not opened to know it.
        let there = names.map { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0)) }
        guard !there.drop(while: { $0 }).contains(true) else { return nil }
        do {
            if try !HDF5Reader(url: URL(fileURLWithPath: beside)).exists("/entry/instrument/scanning/n_slow") {
                _ = try ArinaReader(path: beside, opensWithoutLastFiles: true)
            }
            return String(master)
        } catch HDF5FileError.notPermitted { return String(master) } catch { return nil }
    }

    private static func hasHDF5Signature(_ path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        let head = [UInt8]((try? handle.read(upToCount: 8)) ?? Data())
        return head == [0x89, 0x48, 0x44, 0x46, 0x0D, 0x0A, 0x1A, 0x0A]
    }

    // MARK: .msa

    package struct MSAReadError: Error, LocalizedError, Equatable {
        package var text: String
        package var errorDescription: String? { text }
    }

    /// An `.msa` spectrum as a 1 x 1 spectrum image on a keV axis. Counts are rounded to whole counts (a spectrum with negative or
    /// non-finite values is refused); the beam energy is the file's `BEAMKV` when it states one. `validation` stays with the
    /// quantification, as for every file.
    package static func spectrumImage(msaPath path: String) throws -> LoadedSpectrumImage {
        let spectrum = try MSAReader.read(path: path)
        let signal = spectrum.signal
        guard let axis = signal.axes.first else { throw MSAReadError(text: "The spectrum has no energy axis.") }
        let values = signal.data.doubles()
        guard !values.isEmpty, values.allSatisfy({ $0.isFinite && $0 >= 0 }) else {
            throw MSAReadError(text: "The spectrum holds negative or non-finite values: it is not a count spectrum.")
        }
        // MSA axes are eV unless the file says keV.
        let toKeV = axis.units.lowercased() == "kev" ? 1.0 : 0.001
        let energyAxis = EnergyAxis(offset: axis.offset * toKeV, scale: axis.scale * toKeV, size: values.count)
        guard energyAxis.scale > 0 else { throw MSAReadError(text: "The spectrum's channel width is not positive.") }
        var meta = SpectrumImageMetadata(fileName: (path as NSString).lastPathComponent, filePath: path, scanWidth: 1, scanHeight: 1,
                                         channelCount: values.count, energyOffsetEV: axis.offset * toKeV * 1000,
                                         energyDispersionEV: axis.scale * toKeV * 1000)
        if let beam = signal.metadata["Acquisition_instrument.TEM.beam_energy"]?.value.number, beam > 0 { meta.beamEnergyKeV = beam }
        let counts = values.map { UInt32(min($0.rounded(), Double(UInt32.max))) }
        return LoadedSpectrumImage(image: DenseSpectrumImage(ny: 1, nx: 1, channels: values.count, counts: counts),
                                   metadata: meta, energyAxis: energyAxis)
    }

    /// The `.msa` bytes of one shown spectrum (keV axis, counts as Y): FormatoKit's `MSAWriter`.
    package static func msaData(counts: [Double], offsetKeV: Double, scaleKeV: Double, title: String, beamEnergyKeV: Double?) throws -> Data {
        var bytes = Data()
        for v in counts { withUnsafeBytes(of: v.bitPattern.littleEndian) { bytes.append(contentsOf: $0) } }
        let array = try FormatoArray(dataType: .float64, shape: [counts.count], bytes: bytes)
        var metadata = FormatoMetadata()
        if let beamEnergyKeV {
            metadata.set(FormatoMetadataEntry(key: "Acquisition_instrument.TEM.beam_energy", value: .number(beamEnergyKeV), units: "kV",
                                              provenance: FormatoProvenance(file: title, source: "spectrum image", rule: "beam energy of the spectrum image")))
        }
        let axis = FormatoAxis(name: "Energy", size: counts.count, scale: scaleKeV, offset: offsetKeV, units: "keV", navigate: false)
        return try MSAWriter.encode(FormatoSignal(title: title, signalType: "", axes: [axis], metadata: metadata, data: array))
    }

    // MARK: Velox single spectra

    /// A Velox file's first single EDS spectrum (`Data/Spectrum`, FormatoKit's `VeloxSpectrumSignals`) as a 1 x 1 spectrum image, with
    /// the detector's live and real time as the file states them (seconds). nil when the file holds none (an image-only or a
    /// spectrum-image Velox file, or not a Velox file): the caller falls through to the other readers. The kit's energy axis is keV.
    package static func veloxSpectrum(path: String) -> (image: LoadedSpectrumImage, liveTimeSeconds: Double?, realTimeSeconds: Double?)? {
        guard FormatoLoader.sniff(path: path) == .veloxEMD,
              let signal = (try? VeloxSpectrumSignals(path: path))?.signals.first,
              let energy = signal.axes.last else { return nil }
        var counts = signal.data.doubles()
        // A stack of spectra: the first one.
        if signal.axes.count == 2, let n = signal.data.shape.last, n > 0, counts.count >= n { counts = Array(counts[0..<n]) }
        guard !counts.isEmpty, counts.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
        let toKeV = energy.units.lowercased() == "ev" ? 0.001 : 1.0
        let axis = EnergyAxis(offset: energy.offset * toKeV, scale: energy.scale * toKeV, size: counts.count)
        guard axis.scale > 0 else { return nil }
        var meta = SpectrumImageMetadata(fileName: (path as NSString).lastPathComponent, filePath: path, scanWidth: 1, scanHeight: 1,
                                         channelCount: counts.count, energyOffsetEV: axis.offset * 1000, energyDispersionEV: axis.scale * 1000)
        meta.origin = .veloxEMD
        if let beam = signal.metadata["Acquisition_instrument.TEM.beam_energy"]?.value.number, beam > 0 { meta.beamEnergyKeV = beam }
        func seconds(_ key: String) -> Double? {
            guard let v = signal.metadata[key]?.value else { return nil }
            return v.number ?? v.text.flatMap(Double.init)
        }
        let image = LoadedSpectrumImage(
            image: DenseSpectrumImage(ny: 1, nx: 1, channels: counts.count, counts: counts.map { UInt32(min($0.rounded(), Double(UInt32.max))) }),
            metadata: meta, energyAxis: axis)
        return (image, seconds("Acquisition_instrument.TEM.Detector.EDS.live_time"), seconds("Acquisition_instrument.TEM.Detector.EDS.real_time"))
    }
}
