//
//  ArrayFileReaderTests.swift
//  NumPy's .npy files and HyperSpy's .zspy stores through the app's reader: the shape, what the files state of the pixel sizes, the
//  notes an open shows, and the refusals. Both are written here, the .zspy as a folder with its values uncompressed; the packings and
//  the public scans are FormatoKit's to check (its docs/parity.md).
//  Red before: a .npy was an unknown format, and a .zspy could not be picked.
//

import XCTest
import DSTEMCore
import UniformTypeIdentifiers
@testable import FourDSTEMStudio

final class ArrayFileReaderTests: XCTestCase {

    private var directory: URL!
    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("array-files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }

    /// 0, 1, 2, ... as uint16.
    private func counts(_ shape: [Int]) -> Data {
        var data = Data()
        for n in 0..<shape.reduce(1, *) { data.append(contentsOf: [UInt8(n % 256), UInt8(n / 256)]) }
        return data
    }

    // MARK: NumPy

    /// A `.npy` as `numpy.save` writes it (`numpy/lib/format.py`, version 1.0), its values 0, 1, 2, ... in the order of the file.
    private func writeNPY(_ name: String, _ shape: [Int], type: String = "<u2", fortran: Bool = false) throws -> String {
        var header = "{'descr': '\(type)', 'fortran_order': \(fortran ? "True" : "False"), 'shape': (\(shape.map { "\($0)," }.joined(separator: " "))), }"
        while (header.utf8.count + 11) % 64 != 0 { header += " " }
        header += "\n"
        let url = directory.appendingPathComponent(name), length = header.utf8.count
        try (Data([0x93] + Array("NUMPY".utf8) + [1, 0, UInt8(length % 256), UInt8(length / 256)]) + Data(header.utf8) + counts(shape)).write(to: url)
        return url.path
    }

    /// Mutation: route a .npy to another reader, or give it a pixel size nobody stated - red.
    func testANumPyScanOpensAsItIs() async throws {
        let path = try writeNPY("scan.npy", [2, 3, 4, 5])
        XCTAssertEqual(FileRouting.route(path: path), .numpy)
        let reader = try await AppState.makeReader(for: URL(fileURLWithPath: path))
        let source = try await reader.discoverPrimaryDataset()
        XCTAssertEqual(source.shape, [2, 3, 4, 5])
        XCTAssertEqual(source.dtypeDescription, "uint16 (NumPy)")
        XCTAssertNil(source.openingNote)
        let calibration = await reader.pixelCalibration()
        XCTAssertNil(calibration)
        let pattern = try await reader.readPattern(LoadView(fullExtentOf: source), ry: 1, rx: 2)
        XCTAssertEqual(pattern, (100..<120).map { Float($0) })
    }

    /// Mutation: read a stack as one line although it makes a square, or say nothing about it - red.
    func testAStackOfPatternsSaysHowItWasRead() async throws {
        let square = try DetectorScanReader(numpy: try writeNPY("nine.npy", [9, 2, 2]))
        let nine = try await square.discoverPrimaryDataset()
        XCTAssertEqual(nine.shape, [3, 3, 2, 2])
        XCTAssertEqual(nine.openingNote, "The file does not state the scan's shape: its 9 patterns were read as a square of 3 x 3.")
        let one = try await DetectorScanReader(numpy: try writeNPY("one.npy", [1, 2, 2])).discoverPrimaryDataset()
        XCTAssertEqual(one.shape, [1, 1, 2, 2])
        XCTAssertNil(one.openingNote, "one pattern is no guess")
        let line = try DetectorScanReader(numpy: try writeNPY("seven.npy", [7, 2, 2]))
        let seven = try await line.discoverPrimaryDataset()
        XCTAssertEqual(seven.shape, [1, 7, 2, 2])
        XCTAssertEqual(seven.openingNote, "The file does not state the scan's shape: its 7 patterns were read as one line.")
        let last = try await line.readPattern(LoadView(fullExtentOf: seven), ry: 0, rx: 6)
        XCTAssertEqual(last, [24, 25, 26, 27])
    }

    /// Fortran order: the first index changes fastest, so the file's last dimensions are the scan.
    func testAFileInFortranOrderIsReadInReverseAndSaysSo() async throws {
        let reader = try DetectorScanReader(numpy: try writeNPY("turned.npy", [5, 4, 3, 2], fortran: true))
        let source = try await reader.discoverPrimaryDataset()
        XCTAssertEqual(source.shape, [2, 3, 4, 5])
        XCTAssertEqual(source.openingNote, "The file is in Fortran order: its dimensions 5 x 4 x 3 x 2 were read in reverse, the scan first.")
        let second = try await reader.readPattern(LoadView(fullExtentOf: source), ry: 0, rx: 1)
        XCTAssertEqual(second, (20..<40).map { Float($0) }, "each pattern lies in one piece")
    }

    /// Mutation: open an image as a scan of one position - red.
    func testAnArrayThatIsNoScanIsRefusedByWhatItIs() throws {
        func refusal(_ name: String, _ shape: [Int], type: String = "<u2") throws -> String {
            let path = try writeNPY(name, shape, type: type)
            do { _ = try DetectorScanReader(numpy: path); return "it opened" } catch {
                XCTAssertTrue(error is VendorRawError, "\(error)")
                return error.localizedDescription
            }
        }
        XCTAssertEqual(try refusal("image.npy", [8, 9]), "image.npy holds one image, not a 4D dataset.")
        XCTAssertEqual(try refusal("five.npy", [2, 2, 2, 2, 2]), "five.npy holds an array of 5 dimensions, not a 4D dataset.")
        XCTAssertTrue(try refusal("waves.npy", [1, 1, 2, 2], type: "<c8").contains("complex numbers"))
    }

    // MARK: HyperSpy

    private struct Signal {
        var title = "scan", shape = [2, 3, 4, 5], navigates = 2
        var scales = [0.5, 0.5, 0.01, 0.01], units = ["nm", "nm", "$A^{-1}$", "$A^{-1}$"]
    }

    /// A `.zspy` folder in the layout of RosettaSciIO's `rsciio/zspy/_api.py`, every signal in one chunk without a compressor.
    private func writeStore(_ name: String, _ signals: [Signal]) throws -> URL {
        let store = directory.appendingPathComponent(name)
        func write(_ path: String, _ json: [String: Any]) throws {
            let url = store.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: json).write(to: url)
        }
        try write(".zattrs", ["file_format": "ZSpy", "file_format_version": "3.3"])
        for signal in signals {
            let at = "Experiments/\(signal.title)/"
            for (index, size) in signal.shape.enumerated() {
                try write(at + "axis-\(index)/.zattrs", [
                    "_type": "UniformDataAxis", "name": "axis \(index)", "size": size, "scale": signal.scales[index], "offset": 0,
                    "units": signal.units[index], "navigate": index < signal.navigates,
                ])
            }
            try write(at + "metadata/General/.zattrs", ["title": signal.title])
            try write(at + "metadata/Acquisition_instrument/TEM/.zattrs", ["beam_energy": 200])
            try write(at + "data/.zarray", ["zarr_format": 2, "shape": signal.shape, "chunks": signal.shape, "dtype": "<u2",
                                            "compressor": NSNull(), "filters": NSNull(), "fill_value": 0, "order": "C"])
            try counts(signal.shape).write(to: store.appendingPathComponent(at + "data/" + signal.shape.map { _ in "0" }.joined(separator: ".")))
        }
        // Every folder that is no array is a group.
        for case let url as URL in try XCTUnwrap(FileManager.default.enumerator(at: store, includingPropertiesForKeys: [.isDirectoryKey])) {
            guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true, url.lastPathComponent != "data" else { continue }
            try Data("{\"zarr_format\": 2}".utf8).write(to: url.appendingPathComponent(".zgroup"))
        }
        try Data("{\"zarr_format\": 2}".utf8).write(to: store.appendingPathComponent(".zgroup"))
        return store
    }

    /// Mutation: drop one of the pixel sizes, its unit or the voltage - red.
    func testAHyperSpyFolderOpensWithWhatItStates() async throws {
        let url = try writeStore("scan.zspy", [Signal()])
        XCTAssertEqual(FileRouting.route(path: url.path), .hyperSpyStore)
        let reader = try await AppState.makeReader(for: url)
        let source = try await reader.discoverPrimaryDataset()
        XCTAssertEqual(source.shape, [2, 3, 4, 5])
        XCTAssertEqual(source.dtypeDescription, "uint16 (HyperSpy)")
        XCTAssertNil(source.openingNote)
        let read = await reader.pixelCalibration()
        let calibration = try XCTUnwrap(read)
        XCTAssertEqual(calibration.rSize, 0.5)
        XCTAssertEqual(calibration.rUnits, "nm")
        XCTAssertEqual(calibration.qSize, 0.01)
        XCTAssertEqual(CalibrationUnitConversion.canonicalEditableReciprocalUnit(calibration.qUnits), "Å⁻¹")
        let voltage = await AcceleratingVoltage.kilovolts(from: reader)
        XCTAssertEqual(voltage, 200)
        let pattern = try await reader.readPattern(LoadView(fullExtentOf: source), ry: 1, rx: 2)
        XCTAssertEqual(pattern, (100..<120).map { Float($0) })
        XCTAssertNil((reader as? DetectorScanReader)?.fileByteCount, "a folder has no size of its own")
    }

    /// HyperSpy's default axis has the scale 1 and the unit "<undefined>": nothing was measured.
    /// Mutation: take a size with an unknown unit, or one of two different sizes - red.
    func testSizesNobodyMeasuredAreNotTaken() async throws {
        let unset = Signal(scales: [1, 1, 1, 1], units: ["<undefined>", "<undefined>", "<undefined>", "<undefined>"])
        let plain = try DetectorScanReader(hyperSpyStore: try writeStore("unset.zspy", [unset]).path)
        let none = await plain.pixelCalibration()
        XCTAssertNil(none)
        let uneven = try DetectorScanReader(hyperSpyStore: try writeStore("uneven.zspy", [Signal(scales: [0.5, 0.5, 0.01, 0.02])]).path)
        let some = await uneven.pixelCalibration()
        XCTAssertEqual(some?.rSize, 0.5)
        XCTAssertNil(some?.qSize)
        let note = try await uneven.discoverPrimaryDataset().openingNote
        XCTAssertEqual(note, "The detector's pixel sizes differ (0.02 A^-1 along x, 0.01 A^-1 along y): no detector pixel size was taken from the file.")
    }

    /// As in a public scan (Zenodo 21790591, pos1-1): the scan flipped along y, and one unit written in two ways.
    /// Mutation: compare the units as text, or take a negative scale for no size - red.
    func testOneSizeWrittenInTwoWaysIsTaken() async throws {
        let flipped = Signal(scales: [-3, 3, 0.0545, 0.0545], units: ["nm", "nm", "1 / nm", "nm^-1"])
        let reader = try DetectorScanReader(hyperSpyStore: try writeStore("flipped.zspy", [flipped]).path)
        let calibration = await reader.pixelCalibration()
        XCTAssertEqual(calibration?.rSize, 3)
        XCTAssertEqual(calibration?.qSize, 0.0545)
        XCTAssertEqual(CalibrationUnitConversion.canonicalEditableReciprocalUnit(calibration?.qUnits ?? ""), "nm⁻¹")
        let note = try await reader.discoverPrimaryDataset().openingNote
        XCTAssertNil(note)
    }

    /// Mutation: open the first signal whatever it is, or not say that there are more - red.
    func testTheScanIsFoundAmongOtherSignals() async throws {
        let spectra = Signal(title: "a map", shape: [2, 3, 20], navigates: 2, scales: [1, 1, 10], units: ["nm", "nm", "eV"])
        let line = Signal(title: "b line", shape: [6, 4, 5], navigates: 1, scales: [2, 0.01, 0.01], units: ["nm", "$A^{-1}$", "$A^{-1}$"])
        let reader = try DetectorScanReader(hyperSpyStore: try writeStore("many.zspy", [spectra, line, Signal(title: "c scan")]).path)
        let source = try await reader.discoverPrimaryDataset()
        XCTAssertEqual(source.shape, [2, 3, 4, 5])
        XCTAssertEqual(source.openingNote, "The file holds 3 signals: \"c scan\" was opened.")

        let single = try DetectorScanReader(hyperSpyStore: try writeStore("line.zspy", [line]).path)
        let row = try await single.discoverPrimaryDataset()
        XCTAssertEqual(row.shape, [1, 6, 4, 5])
        XCTAssertNil(row.openingNote, "the file says that it is a line")
        let step = await single.pixelCalibration()
        XCTAssertEqual(step?.rSize, 2)
        let tile = try await single.readScanTile(LoadView(fullExtentOf: row), yRange: 0..<1)
        XCTAssertEqual(tile.pixels, (0..<120).map { Float($0) })

        let store = try writeStore("spectra.zspy", [spectra]).path
        XCTAssertThrowsError(try DetectorScanReader(hyperSpyStore: store)) { error in
            XCTAssertEqual(error.localizedDescription, "spectra.zspy holds no scan of diffraction patterns, only signals of 2 x 3 x 20 values.")
        }
    }

    // MARK: Picking the files

    /// Mutation: drop either extension from the list or from Info.plist, or the package type of a .zspy folder - red.
    func testTheOpenPanelAndTheFinderOfferBoth() throws {
        XCTAssertTrue(Set(FileRouting.openPanelExtensions).isSuperset(of: ["npy", "zspy"]))
        let types = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
        let viewers = types.filter { $0["CFBundleTypeRole"] as? String == "Viewer" }
        XCTAssertTrue(viewers.flatMap { $0["CFBundleTypeExtensions"] as? [String] ?? [] }.contains("npy"))
        let named = Set(viewers.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] })
        XCTAssertEqual(named, ["org.hyperspy.zspy", "org.hyperspy.zspy-folder"])
        let declared = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "UTImportedTypeDeclarations") as? [[String: Any]])
        XCTAssertTrue(named.isSubset(of: declared.compactMap { $0["UTTypeIdentifier"] as? String }))
        XCTAssertTrue(FileRouting.openPanelTypes.contains { $0.conforms(to: .package) }, "a .zspy folder can be picked as one item")
    }

    func testOnlyAZspyFolderIsADataset() throws {
        XCTAssertTrue(FileRouting.isFolderDataset(try writeStore("scan.zspy", [Signal()])))
        XCTAssertFalse(FileRouting.isFolderDataset(directory))
        let file = directory.appendingPathComponent("packed.zspy")
        try Data("PK".utf8).write(to: file)
        XCTAssertFalse(FileRouting.isFolderDataset(file))
        guard case .refused = FileRouting.route(path: directory.path) else { return XCTFail("any other folder is no dataset") }
    }
}
