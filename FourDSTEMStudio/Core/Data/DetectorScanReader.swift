//
//  DetectorScanReader.swift
//  Role: DECTRIS ARINA scans (a `_master.h5` and its data files), NanoMEGAS blockfiles (`.blo`), NumPy arrays (`.npy`), HyperSpy's
//        `.zspy` stores and Direct Electron's movies (`_movie.mrc`) as a `FourDDataSource`. FormatoKit's readers read the files; this keeps the app's side: the descriptor, the
//        LoadView crops and binning, the refusals, and the note an open shows. One actor for all: each is a kit array of scan rows,
//        scan columns, detector rows, detector columns at its stored type.
//        DEVIATION from RosettaSciIO, which gives them as stored: a pixel the ARINA's own mask marks and that holds the "no count"
//        value (every bit set) reads as 0, what the detector writes itself when it applies its mask. Left in, three such pixels of a
//        public scan (Zenodo 24444990) outweigh the rest of each pattern.
//

import Foundation
import FormatoArina
import FormatoBlockfile
import FormatoCore
import FormatoHDF5
import FormatoHSPY
import FormatoMRC
import FormatoNPY

package actor DetectorScanReader: FourDDataSource {
    private let path: String
    private let descriptor: DatasetDescriptor
    private let array: any FormatoLazyArray
    /// False for a line of patterns, whose array has one scan axis.
    private let hasScanRows: Bool
    private let calibration: PixelCalibration?
    private let kilovolts: Double?
    /// Pixels the detector masks, as row times columns plus column.
    private let maskedPixels: [Int]
    /// The disk watch, opened BEFORE the kit opens the file. A blockfile is mapped: without the watch a read after its disk went
    /// ends the app. The ARINA files are read: there the watch only words the refusal.
    private let liveness: MappingLiveness
    /// The bytes of the scan's files together: a master file alone is a few MB beside data files of many GB.
    package nonisolated let fileByteCount: Int?
    /// THE LATCH (as `DM4Reader`): set by the first read that finds the disk gone, never cleared.
    private var diskGone = false

    /// An ARINA scan by its master file. `liveness` replaces the real disk watch, for tests.
    package init(arinaMaster path: String, liveness injected: MappingLiveness? = nil) throws {
        let watch = try injected ?? vendorLiveness(path: path)
        let scan: ArinaReader
        do { scan = try Self.arinaScan(master: path) } catch { throw Self.refusal(error, path: path) }
        let shape = scan.signal.array.shape, positions = shape[0] * shape[1]
        var notes: [String] = []
        switch scan.scanSource {
        case .assumedSquare where positions == 1: break                 // one pattern is no guess
        case .assumedSquare:
            notes.append("The file does not state the scan's shape: its \(positions) patterns were read as a square of \(shape[0]) x \(shape[1]).")
        case .triggers:
            notes.append("The file does not state the scan's shape: it was read as \(shape[0]) lines of \(shape[1]), one line for each trigger of the detector.")
        case .detector, .given: break
        }
        if !scan.missingFiles.isEmpty {
            notes.append("\(Self.listed(scan.missingFiles)) cannot be found beside the master file: the scan was stopped, or not all of its "
                + "files were copied. " + (scan.storedPatterns < positions
                    ? "Only \(scan.storedPatterns) of its \(positions) patterns are there: the missing ones read as 0."
                    : "Lines of the scan can be missing."))
        } else if scan.storedPatterns < positions {
            notes.append("The scan was stopped after \(scan.storedPatterns) of its \(positions) patterns: the missing ones read as 0.")
        }
        if !scan.maskedPixels.isEmpty {
            notes.append("The detector masks \(scan.maskedPixels.count) of its pixels: where they hold no count they read as 0.")
        }
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
        let files = [path] + ((try? ArinaReader.dataFileNames(path: path)) ?? []).filter { !scan.missingFiles.contains($0) }
            .map { folder.appendingPathComponent($0).path }
        self.init(path: path, files: files, signal: scan.signal, datasetPath: "/entry/data", format: "ARINA",
                  // The detector writes one pattern per chunk.
                  chunkShape: [1, 1, shape[2], shape[3]], maskedPixels: scan.maskedPixels, liveness: watch, notes: notes)
    }

    /// The scan of the master file at `path`, read from the files that `CompanionFolder` knows and from no other. Throws the kit's errors.
    package static func arinaScan(master path: String) throws -> ArinaReader {
        // Asked before the data files are opened: `CompanionFolder.need` does not know these either, and the sandbox hides them.
        let known = CompanionFolder.files(readWith: URL(fileURLWithPath: path)).map(\.lastPathComponent)
        if let other = try ArinaReader.dataFileNames(path: path).first(where: { !known.contains($0) }) {
            if known.isEmpty, other.hasSuffix(".h5"), !path.lowercased().hasSuffix("_master.h5") {
                // Too large to be told from any other HDF5 file by its content.
                throw VendorRawError.refused("\(displayFileName(path)) is the master file of an ARINA scan under another name. Give it a name that ends in "
                    + "_master.h5, as the detector does, and open it again.")
            }
            throw VendorRawError.refused("\(displayFileName(path)) names \(other) as a file of its scan. \(AppName.display) opens a scan whose data files "
                + "have the names the detector gives them, such as scan_data_000001.h5.")
        }
        // A stopped scan may never have written the last files its master names. They read as 0 and the note names them.
        return try ArinaReader(path: path, opensWithoutLastFiles: true)
    }

    package init(blockfile path: String, liveness injected: MappingLiveness? = nil) throws {
        let watch = try injected ?? vendorLiveness(path: path)
        let scan: BlockfileReader
        do { scan = try BlockfileReader(path: path) } catch { throw Self.refusal(error, path: path) }
        let shape = scan.signal.array.shape, positions = shape[0] * shape[1]
        var notes: [String] = []
        if scan.storedPatterns < positions {
            notes.append("The file ends after \(scan.storedPatterns) of its \(positions) patterns: the missing ones read as 0.")
        }
        self.init(path: path, files: [path], signal: scan.signal, datasetPath: "/NanoMEGAS/blo", format: "blockfile",
                  chunkShape: nil, maskedPixels: [], liveness: watch, notes: notes)
    }

    /// A NumPy array of four dimensions, or a stack of patterns. It states its dimensions and nothing else.
    package init(numpy path: String, liveness injected: MappingLiveness? = nil) throws {
        let watch = try injected ?? vendorLiveness(path: path)
        var scan: NPYReader, notes: [String] = []
        do {
            scan = try NPYReader(path: path)
            if scan.signal.array.shape.count == 3 {
                let patterns = scan.signal.array.shape[0], side = Int(Double(patterns).squareRoot().rounded())
                let isSquare = side * side == patterns
                scan = try NPYReader(path: path, scanShape: isSquare ? (side, side) : (1, patterns))
                if patterns > 1 {
                    notes.append("The file does not state the scan's shape: its \(patterns) patterns were read as "
                        + (isSquare ? "a square of \(side) x \(side)." : "one line."))
                }
            }
        } catch { throw Self.refusal(error, path: path) }
        let shape = scan.signal.array.shape
        guard shape.count == 4 else {
            throw VendorRawError.refused("\(displayFileName(path)) holds \(shape.count == 2 ? "one image" : "an array of \(shape.count) dimensions"), not a 4D dataset.")
        }
        if scan.isTransposed {
            notes.append("The file is in Fortran order: its dimensions \(Self.sizes(scan.storedShape)) were read in reverse, the scan first.")
        }
        self.init(path: path, files: [path], signal: scan.signal, datasetPath: "/numpy/npy", format: "NumPy",
                  chunkShape: nil, maskedPixels: [], liveness: watch, notes: notes, pixel: { _, _ in nil })
    }

    /// A 4D-STEM movie of a Direct Electron camera, with the scan its settings file states.
    package init(directElectron path: String, liveness injected: MappingLiveness? = nil) throws {
        let watch = try injected ?? vendorLiveness(path: path)
        let scan: DEMovieReader
        do { scan = try DEMovieReader(path: path) } catch { throw Self.refusal(error, path: path) }
        let shape = scan.signal.array.shape, positions = shape[0] * shape[1]
        guard shape.count == 4 else {
            throw VendorRawError.refused("\(displayFileName(path)) holds up to \(shape[2]) patterns for one scan position, which \(AppName.display) does not open.")
        }
        var notes: [String] = []
        if scan.storedPatterns < positions {
            notes.append(scan.scanType == "Raster"
                ? "The scan was stopped after \(scan.storedPatterns) of its \(positions) patterns: the missing ones read as 0."
                : "The scan was no raster (\"\(scan.scanType)\"): \(positions - scan.storedPatterns) of its \(positions) positions have no pattern and read as 0.")
        }
        self.init(path: path, files: [path], signal: scan.signal, datasetPath: "/DirectElectron/movie", format: "Direct Electron",
                  chunkShape: nil, maskedPixels: [], liveness: watch, notes: notes,
                  pixel: { axis, _ in axis.units.isEmpty ? nil : (axis.scale, axis.units) })
    }

    /// HyperSpy's `.zspy` store, a zip archive or a folder: its first 4D signal, or its first line of patterns.
    package init(hyperSpyStore path: String, liveness injected: MappingLiveness? = nil) throws {
        let watch = try injected ?? vendorLiveness(path: path)
        let url = URL(fileURLWithPath: path)
        let signal: FormatoLazySignal, name: String
        var notes: [String] = []
        do {
            let listed = try HSPYReader.experiments(url: url)
            // HyperSpy says which axes are the scan's.
            let scans = listed.filter { [[true, true, false, false], [true, false, false]].contains($0.axes.map(\.navigate)) }
            guard let chosen = scans.first(where: { $0.shape.count == 4 }) ?? scans.first else {
                if let refusal = listed.compactMap(\.refusal).first { throw refusal }
                throw VendorRawError.refused("\(displayFileName(path)) holds no scan of diffraction patterns, only signals of "
                    + listed.map { Self.sizes($0.shape) }.joined(separator: ", ") + " values.")
            }
            if listed.count > 1 { notes.append("The file holds \(listed.count) signals: \"\(chosen.name)\" was opened.") }
            signal = try HSPYReader.read(url: url, experiment: chosen.name)
            name = chosen.name
        } catch { throw Self.refusal(error, path: path) }
        self.init(path: path, files: FileRouting.isFolderDataset(url) ? [] : [path], signal: signal, datasetPath: "/Experiments/\(name)/data",
                  format: "HyperSpy", chunkShape: [], maskedPixels: [], liveness: watch, notes: notes,
                  pixel: { H5Reader.hyperSpyPixel(scale: $0.scale, units: $0.units, isScan: $1) })
    }

    /// `pixel` is what an axis states of the size of a pixel; its second argument is true for an axis of the scan. Without it the scan
    /// step only: the detector's pixel is in nobody's reciprocal unit (a blockfile states centimetres on the camera).
    private init(path: String, files: [String], signal: FormatoLazySignal, datasetPath: String, format: String, chunkShape: [Int]?,
                 maskedPixels: [Int], liveness: MappingLiveness, notes: [String],
                 pixel: (FormatoAxis, Bool) -> (size: Double, units: String)? = { axis, isScan in
                     isScan && !axis.units.isEmpty && axis.scale.isFinite && axis.scale > 0 ? (axis.scale, axis.units) : nil
                 }) {
        self.path = path
        let sizes = files.map { (try? FileManager.default.attributesOfItem(atPath: $0)[.size]) as? NSNumber }
        fileByteCount = sizes.isEmpty || sizes.contains(nil) ? nil : sizes.reduce(0) { $0 + ($1?.intValue ?? 0) }
        array = signal.array
        hasScanRows = signal.array.shape.count == 4
        self.maskedPixels = maskedPixels
        self.liveness = liveness
        // 0 is a field nobody filled in.
        kilovolts = signal.metadata["Acquisition_instrument.TEM.beam_energy"]?.value.number.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        var notes = notes
        /// The size both axes state. One each cannot be used. Units are compared by their label: a public scan says "1 / nm" on one
        /// axis and "nm^-1" on the other.
        func shared(_ axes: ArraySlice<FormatoAxis>, isScan: Bool, _ differ: String, _ untaken: String) -> (size: Double, units: String)? {
            guard let last = axes.last, let first = axes.first, let x = pixel(last, isScan), let y = pixel(first, isScan) else { return nil }
            guard CalibrationUnitConversion.displayLabel(x.units) == CalibrationUnitConversion.displayLabel(y.units), abs(x.size - y.size) <= 0.001 * x.size else {
                let steps = [x, y].map { String(format: "%.4g", $0.size) + " " + $0.units }
                notes.append("\(differ) (\(steps[0]) along x, \(steps[1]) along y): \(untaken) was taken from the file.")
                return nil
            }
            return x
        }
        let step = shared(signal.axes.dropLast(2), isScan: true, "The scan steps differ", "no scan step")
        let detector = shared(signal.axes.suffix(2), isScan: false, "The detector's pixel sizes differ", "no detector pixel size")
        calibration = step == nil && detector == nil ? nil
            : PixelCalibration(rSize: step?.size, rUnits: step?.units, qSize: detector?.size, qUnits: detector?.units)
        descriptor = DatasetDescriptor(filePath: path, datasetPath: datasetPath, shape: (hasScanRows ? [] : [1]) + signal.array.shape,
                                       dtypeDescription: "\(signal.array.dataType.rawValue) (\(format))", chunkShape: chunkShape,
                                       openingNote: notes.isEmpty ? nil : notes.joined(separator: " "))
    }

    /// The scan readers' sentences stand as they are, with the app named where they name the kit. Worded here: what the app cannot do
    /// yet, and the HDF5 layer's, which name an operation and not the file.
    private static func refusal(_ error: Error, path: String) -> VendorRawError {
        let name = displayFileName(path)
        switch error {
        case let error as VendorRawError: return error
        case ArinaError.unknownScan(let patterns):
            return .refused("\(name) does not state the scan's rows and columns, and its \(patterns) patterns make no square. "
                + "\(AppName.display) cannot open such a scan as a whole yet; each of its data files opens as one line of patterns.")
        case ArinaError.missingDataFiles(let names):
            return .refused("\(listed(names)) cannot be found beside \(name). Keep all files of the scan in one folder. "
                + "A scan that was stopped opens without its last files when its rows and columns are known.")
        case HDF5FileError.library: return .refused(error.localizedDescription)
        case HDF5FileError.notPermitted:
            return .refused("\(AppName.display) may not read one of the files of \(name). Open it again and allow its folder when asked. "
                + "If nothing is asked, change the files' permissions in the Finder (File > Get Info).")
        case HDF5FileError.cannotOpen:
            return .refused("One of the files of \(name) is not complete or not an HDF5 file. Copy all files of the scan again.")
        case is HDF5FileError:
            return .refused("The files of \(name) are damaged and cannot be read. Copy all files of the scan again.")
        default: return .refused(error.localizedDescription.replacingOccurrences(of: "FormatoKit", with: AppName.display))
        }
    }

    /// "a.h5", "a.h5 and b.h5", "a.h5, b.h5, c.h5 and 4 more"
    private static func listed(_ names: [String]) -> String {
        let rest = names.count > 3 ? ["\(names.count - 3) more"] : []
        let all = names.prefix(3) + rest
        guard let last = all.last, all.count > 1 else { return all.joined() }
        return all.dropLast().joined(separator: ", ") + " and " + last
    }

    /// "3 x 4 x 16 x 16"
    private static func sizes(_ shape: [Int]) -> String { shape.map(String.init).joined(separator: " x ") }

    package func discoverPrimaryDataset() throws -> DatasetDescriptor { descriptor }

    /// One pattern is one unit: a scan crop skips patterns, a detector crop is cut out of a pattern read whole.
    package nonisolated func loadPushdown(for view: LoadView) -> LoadPushdown { .scanOnly }

    /// One check per public read; latches on the first failure.
    private func requireDiskAlive() throws {
        if !diskGone, !liveness.isAlive() { diskGone = true }
        if diskGone { throw VendorRawError.volumeGone(displayFileName(path)) }
    }

    /// Checked before an empty request is answered: an empty view of another dataset is refused, not answered with nothing.
    private func validate(_ view: LoadView, viewRows: Range<Int>, viewColumns: Range<Int>) throws {
        try view.requireSource(shape: descriptor.shape)
        guard viewRows.lowerBound >= 0, viewRows.upperBound <= view.descriptor.ry,
              viewColumns.lowerBound >= 0, viewColumns.upperBound <= view.descriptor.rx else {
            throw VendorRawError.malformed("The scan position lies outside the file's scan.")
        }
    }

    /// `viewRows` x `viewColumns` positions of the view over the read crop, at the stored type, BEFORE binning.
    private func stored(_ view: LoadView, viewRows: Range<Int>, viewColumns: Range<Int>) throws -> FormatoArray {
        try requireDiskAlive()
        let slab = try vendorStoredSlab(array, view: view, viewRows: viewRows, viewColumns: viewColumns,
                                        detector: (descriptor.qy, descriptor.qx), hasScanY: hasScanRows, path: path, refusal: Self.refusal(_:path:))
        return try withoutFlags(slab, crop: view.readDetectorCrop)
    }

    /// The slab with 0 in the masked pixels that hold no count.
    private func withoutFlags(_ slab: FormatoArray, crop: AxisCrop?) throws -> FormatoArray {
        let width = slab.shape[slab.shape.count - 1], height = slab.shape[slab.shape.count - 2], size = slab.dataType.byteSize
        guard [.uint8, .uint16, .uint32].contains(slab.dataType) else { return slab }
        let inside = maskedPixels.compactMap { pixel -> Int? in
            let row = pixel / descriptor.qx - (crop?.yOffset ?? 0), column = pixel % descriptor.qx - (crop?.xOffset ?? 0)
            guard (0 ..< height).contains(row), (0 ..< width).contains(column) else { return nil }
            return (row * width + column) * size
        }
        guard !inside.isEmpty else { return slab }
        var bytes = slab.bytes
        bytes.withUnsafeMutableBytes { buffer in
            for pattern in stride(from: 0, to: buffer.count, by: height * width * size) {
                for at in inside {
                    let value = pattern + at ..< pattern + at + size
                    guard value.allSatisfy({ buffer[$0] == 0xFF }) else { continue }
                    for byte in value { buffer[byte] = 0 }
                }
            }
        }
        return try FormatoArray(dataType: slab.dataType, shape: slab.shape, bytes: bytes)
    }

    private func pixels(_ view: LoadView, viewRows: Range<Int>, viewColumns: Range<Int>) throws -> [Float] {
        try validate(view, viewRows: viewRows, viewColumns: viewColumns)
        guard !viewRows.isEmpty, !viewColumns.isEmpty else { return [] }
        guard let values = try stored(view, viewRows: viewRows, viewColumns: viewColumns).float32Values() else {
            throw VendorRawError.malformed("The file's pixels are not numbers.")
        }
        return view.binned(values, patternCount: viewRows.count * viewColumns.count)
    }

    package func readPattern(_ view: LoadView, ry: Int, rx: Int) throws -> [Float] {
        try pixels(view, viewRows: ry ..< ry + 1, viewColumns: rx ..< rx + 1)
    }

    package func readScanRow(_ view: LoadView, ry: Int) throws -> [Float] {
        try pixels(view, viewRows: ry ..< ry + 1, viewColumns: 0 ..< view.descriptor.rx)
    }

    package func readScanTile(_ view: LoadView, yRange: Range<Int>) throws -> FourDScanTile {
        FourDScanTile(yRange: yRange, scanWidth: view.descriptor.rx, detectorHeight: view.descriptor.qy, detectorWidth: view.descriptor.qx,
                      pixels: try pixels(view, viewRows: yRange, viewColumns: 0 ..< view.descriptor.rx))
    }

    /// The stored count type, for an unbinned view (#260).
    package nonisolated func storedElementType(for view: LoadView) -> FormatoDataType? { vendorStoredType(array.dataType, view: view) }

    package func readStoredScanTile(_ view: LoadView, yRange: Range<Int>) throws -> FourDStoredTile {
        guard let type = storedElementType(for: view) else { throw FourDDataSourceError.noStoredRead }
        try validate(view, viewRows: yRange, viewColumns: 0 ..< view.descriptor.rx)
        guard !yRange.isEmpty else { throw VendorRawError.malformed("No scan rows were asked for.") }
        return FourDStoredTile(yRange: yRange, dataType: type,
                               bytes: try stored(view, viewRows: yRange, viewColumns: 0 ..< view.descriptor.rx).bytes)
    }

    /// The beam energy in kV, under the name the opener asks for.
    package func readDoubleAttribute(_ name: String, onObjectPath path: String) -> Double? {
        name == AcceleratingVoltage.attributeName ? kilovolts : nil
    }

    package func pixelCalibration() -> PixelCalibration? { calibration }
}
