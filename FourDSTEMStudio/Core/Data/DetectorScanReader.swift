//
//  DetectorScanReader.swift
//  Role: DECTRIS ARINA scans (a `_master.h5` and its data files) and NanoMEGAS blockfiles (`.blo`) as a `FourDDataSource`. FormatoKit's
//        `ArinaReader` and `BlockfileReader` read the files; this keeps the app's side: the descriptor, the LoadView crops and binning,
//        the refusals, and the note an open shows. One actor for both: each is a kit array of scan rows, scan columns, detector rows,
//        detector columns at its stored counts.
//        DEVIATION from RosettaSciIO, which gives them as stored: a pixel the ARINA's own mask marks and that holds the "no count"
//        value (every bit set) reads as 0, what the detector writes itself when it applies its mask. Left in, three such pixels of a
//        public scan (Zenodo 24444990) outweigh the rest of each pattern.
//

import Foundation
import FormatoArina
import FormatoBlockfile
import FormatoCore
import FormatoHDF5

package actor DetectorScanReader: FourDDataSource {
    private let path: String
    private let descriptor: DatasetDescriptor
    private let array: any FormatoLazyArray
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
        do { scan = try ArinaReader(path: path) } catch { throw Self.refusal(error, path: path) }
        let shape = scan.signal.array.shape, positions = shape[0] * shape[1]
        var notes: [String] = []
        switch scan.scanSource {
        case .assumedSquare:
            notes.append("The file does not state the scan's shape: its \(positions) patterns were read as a square of \(shape[0]) x \(shape[1]).")
        case .triggers:
            notes.append("The file does not state the scan's shape: it was read as \(shape[0]) lines of \(shape[1]), one line for each trigger of the detector.")
        case .detector, .given: break
        }
        if scan.storedPatterns < positions {
            notes.append("The scan was stopped after \(scan.storedPatterns) of its \(positions) patterns: the missing ones read as 0.")
        }
        if !scan.maskedPixels.isEmpty {
            notes.append("The detector masks \(scan.maskedPixels.count) of its pixels: where they hold no count they read as 0.")
        }
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
        let files = [path] + ((try? ArinaReader.dataFileNames(path: path)) ?? []).map { folder.appendingPathComponent($0).path }
        self.init(path: path, files: files, signal: scan.signal, datasetPath: "/entry/data", format: "ARINA",
                  // The detector writes one pattern per chunk.
                  chunkShape: [1, 1, shape[2], shape[3]], maskedPixels: scan.maskedPixels, liveness: watch, notes: notes)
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

    private init(path: String, files: [String], signal: FormatoLazySignal, datasetPath: String, format: String, chunkShape: [Int]?,
                 maskedPixels: [Int], liveness: MappingLiveness, notes: [String]) {
        self.path = path
        let sizes = files.map { (try? FileManager.default.attributesOfItem(atPath: $0)[.size]) as? NSNumber }
        fileByteCount = sizes.contains(nil) ? nil : sizes.reduce(0) { $0 + ($1?.intValue ?? 0) }
        array = signal.array
        self.maskedPixels = maskedPixels
        self.liveness = liveness
        // 0 is a field nobody filled in.
        kilovolts = signal.metadata["Acquisition_instrument.TEM.beam_energy"]?.value.number.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        // The scan step only: the detector's pixel is in nobody's reciprocal unit (a blockfile states centimetres on the camera).
        let y = signal.axes[0], x = signal.axes[1]
        var notes = notes
        if x.units.isEmpty || !(x.scale.isFinite && x.scale > 0 && y.scale.isFinite && y.scale > 0) {
            calibration = nil
        } else if abs(x.scale - y.scale) > 0.001 * x.scale {
            calibration = nil
            let steps = [x, y].map { String(format: "%.4g", $0.scale) }
            notes.append("The scan steps differ (\(steps[0]) \(x.units) along x, \(steps[1]) \(x.units) along y): no scan step was taken from the file.")
        } else {
            calibration = PixelCalibration(rSize: x.scale, rUnits: x.units)
        }
        descriptor = DatasetDescriptor(filePath: path, datasetPath: datasetPath, shape: signal.array.shape,
                                       dtypeDescription: "\(signal.array.dataType.rawValue) (\(format))", chunkShape: chunkShape,
                                       openingNote: notes.isEmpty ? nil : notes.joined(separator: " "))
    }

    /// The scan readers' sentences stand as they are: they name the file and what to do. The HDF5 layer's name an operation and
    /// not the file: those are worded here.
    private static func refusal(_ error: Error, path: String) -> VendorRawError {
        let name = displayFileName(path)
        switch error {
        case let error as VendorRawError: return error
        case HDF5FileError.library: return .refused(error.localizedDescription)
        case HDF5FileError.notPermitted:
            return .refused("\(AppName.display) may not read one of the files of \(name). Allow access to their folder, or copy the scan to a folder of your own.")
        case HDF5FileError.cannotOpen:
            return .refused("One of the files of \(name) is not complete or not an HDF5 file. Copy all files of the scan again.")
        case is HDF5FileError:
            return .refused("The files of \(name) are damaged and cannot be read. Copy all files of the scan again.")
        default: return .refused(error.localizedDescription)
        }
    }

    package func discoverPrimaryDataset() throws -> DatasetDescriptor { descriptor }

    /// One pattern is one unit in both formats: a scan crop skips patterns, a detector crop is cut out of a pattern read whole.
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
            throw VendorRawError.malformed("the scan position is out of bounds.")
        }
    }

    /// `viewRows` x `viewColumns` positions of the view over the read crop, at the stored type, BEFORE binning.
    private func stored(_ view: LoadView, viewRows: Range<Int>, viewColumns: Range<Int>) throws -> FormatoArray {
        try requireDiskAlive()
        let slab = try vendorStoredSlab(array, view: view, viewRows: viewRows, viewColumns: viewColumns,
                                        detector: (descriptor.qy, descriptor.qx), path: path, refusal: Self.refusal(_:path:))
        return try withoutFlags(slab, crop: view.readDetectorCrop)
    }

    /// The slab with 0 in the masked pixels that hold no count.
    private func withoutFlags(_ slab: FormatoArray, crop: AxisCrop?) throws -> FormatoArray {
        let height = slab.shape[2], width = slab.shape[3], size = slab.dataType.byteSize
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
            throw VendorRawError.malformed("pixels are not numeric.")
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
        guard !yRange.isEmpty else { throw VendorRawError.malformed("the tile is empty.") }
        return FourDStoredTile(yRange: yRange, dataType: type,
                               bytes: try stored(view, viewRows: yRange, viewColumns: 0 ..< view.descriptor.rx).bytes)
    }

    /// The beam energy in kV, under the name the opener asks for.
    package func readDoubleAttribute(_ name: String, onObjectPath path: String) -> Double? {
        name == AcceleratingVoltage.attributeName ? kilovolts : nil
    }

    package func pixelCalibration() -> PixelCalibration? { calibration }
}
