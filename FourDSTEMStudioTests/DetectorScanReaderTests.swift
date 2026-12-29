//
//  DetectorScanReaderTests.swift
//  DECTRIS ARINA scans and NanoMEGAS blockfiles through the app's reader: shape, scan step, voltage, the crops and the stored counts,
//  the masked pixels that hold no count, and the refusals. The ARINA files are FormatoKit's planted ones (its tools/arina/make_fixtures.py):
//  wide is 3 x 4 patterns of 24 x 40 in two data files, with the detector's mask on pixel (3, 5), which holds "no count" in every
//  pattern, and on (23, 39), which holds counts; square is 9 patterns of 16 x 16 and no scan shape, with a 0.125 nm step in square.h5; partial states 4 x 6 over the same patterns,
//  halted names it with four triggers of six images only;
//  strong is 2 x 2 patterns of 16 x 16 as uint32, masked in pixel (5, 6), which holds "no count".
//  The blockfiles are written here. The real scans the kit was checked on are named in FormatoKit's docs/parity.md.
//  Red before: no reader; a master file was refused as an HDF5 file without a datacube, a .blo as an unknown format.
//

import XCTest
import DSTEMCore
import FormatoCore
@testable import FourDSTEMStudio

final class DetectorScanReaderTests: XCTestCase {

    private var directory: URL!
    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("detector-scan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }

    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/DetectorScan")
    private func fixture(_ name: String) -> String { fixtures.appendingPathComponent(name).path }

    /// Copies of the named fixtures in the test's own folder.
    private func copy(_ names: [String]) throws {
        for name in names { try FileManager.default.copyItem(at: fixtures.appendingPathComponent(name), to: directory.appendingPathComponent(name)) }
    }

    // MARK: ARINA

    /// Mutation: drop the step, the voltage or the note about the assumed square - red.
    func testAnArinaScanOpensWithWhatItsFilesState() async throws {
        let wide = try DetectorScanReader(arinaMaster: fixture("wide_master.h5"))
        let source = try await wide.discoverPrimaryDataset()
        XCTAssertEqual(source.shape, [3, 4, 24, 40])
        XCTAssertEqual(source.dtypeDescription, "uint16 (ARINA)")
        XCTAssertEqual((source.filePath as NSString).lastPathComponent, "wide_master.h5")
        XCTAssertEqual(wide.fileByteCount, 19_744 + 9323 + 8622, "the master and its two data files")
        let voltage = await AcceleratingVoltage.kilovolts(from: wide)
        XCTAssertEqual(voltage, 200)
        let none = await wide.pixelCalibration()
        XCTAssertNil(none?.rSize, "no file states a step")
        XCTAssertEqual(source.openingNote, "The detector masks 2 of its pixels: where they hold no count they read as 0.")

        let square = try DetectorScanReader(arinaMaster: fixture("square_master.h5"))
        let nine = try await square.discoverPrimaryDataset()
        XCTAssertEqual(nine.shape, [3, 3, 16, 16])
        let step = await square.pixelCalibration()
        XCTAssertEqual(try XCTUnwrap(step?.rSize), 1.25, accuracy: 1e-12)
        XCTAssertEqual(CalibrationUnitConversion.canonicalEditableRealUnit(step?.rUnits), "Å")
        let note = "The file does not state the scan's shape: its 9 patterns were read as a square of 3 x 3."
        XCTAssertEqual(nine.openingNote, note)
        let cropped = try LoadView(source: nine, specification: LoadSpecification(scanCrop: AxisCrop(yOffset: 0, xOffset: 0, height: 2, width: 2)))
        XCTAssertEqual(cropped.descriptor.openingNote, note, "a crop of the scan is still a crop of the assumed square")
    }

    /// A scan of 4 x 6 positions that was stopped after nine patterns keeps its shape and says so.
    /// So does one whose lines only the detector's triggers name, and says where they come from.
    /// Mutation: say nothing about the missing patterns, or about the triggers - red.
    func testAStoppedScanSaysHowFarItGot() async throws {
        let reader = try DetectorScanReader(arinaMaster: fixture("partial_master.h5"))
        let source = try await reader.discoverPrimaryDataset()
        XCTAssertEqual(source.shape, [4, 6, 16, 16])
        XCTAssertEqual(source.openingNote, "The scan was stopped after 9 of its 24 patterns: the missing ones read as 0.")
        let last = try await reader.readPattern(LoadView(fullExtentOf: source), ry: 3, rx: 5)
        XCTAssertEqual(last, [Float](repeating: 0, count: 256))
        let stored = try await reader.readPattern(LoadView(fullExtentOf: source), ry: 1, rx: 2)
        XCTAssertGreaterThan(stored.max() ?? 0, 100)

        let halted = try await DetectorScanReader(arinaMaster: fixture("halted_master.h5")).discoverPrimaryDataset()
        XCTAssertEqual(halted.shape, [2, 6, 16, 16], "the lines it began: the detector can wait for more triggers than the scan has lines")
        XCTAssertEqual(halted.openingNote, "The file does not state the scan's shape: it was read as 2 lines of 6, one line for each trigger of the detector. "
            + "The scan was stopped after 9 of its 12 patterns: the missing ones read as 0.")
    }

    /// The counts planted in wide, but for 0 in pixel (3, 5), which holds "no count" in the file.
    private func plantedWide() -> [Float] {
        var out: [Float] = []
        for n in 0..<12 { for y in 0..<24 { for x in 0..<40 {
            let dy: Int = y - 12 - n % 3, dx: Int = x - 20 + n % 4
            let background: Int = (x + 2 * y + 5 * n) % 7
            let inDisc: Bool = dy * dy + dx * dx < 25
            let count: Int = inDisc ? background + 9000 - 3 * n : background
            out.append(y == 3 && x == 5 ? 0 : Float(count))
        } } }
        return out
    }

    /// A masked pixel that holds no count reads as 0 through every read; the masked pixel that counts, and every other, is as stored.
    /// Mutation: return the slab unchanged, or clear every masked pixel - red.
    func testMaskedPixelsWithoutACountReadAsZero() async throws {
        let expected = plantedWide(), pattern = 24 * 40
        let counting: [Float] = (0..<12).map { (n: Int) in expected[n * pattern + 959] }
        XCTAssertGreaterThan(counting.max() ?? 0, 0, "the other masked pixel, (23, 39), counts")

        let reader = try DetectorScanReader(arinaMaster: fixture("wide_master.h5"))
        let source = try await reader.discoverPrimaryDataset()
        let view = LoadView(fullExtentOf: source)
        let tile = try await reader.readScanTile(view, yRange: 0..<3)
        XCTAssertEqual(tile.pixels, expected)
        let row = try await reader.readScanRow(view, ry: 1)
        XCTAssertEqual(row, Array(expected[(4 * pattern)..<(8 * pattern)]))
        let one = try await reader.readPattern(view, ry: 2, rx: 3)
        XCTAssertEqual(one, Array(expected[(11 * pattern)...]))
        XCTAssertEqual(reader.storedElementType(for: view)?.rawValue, "uint16")
        let raw = try await reader.readStoredScanTile(view, yRange: 1..<3)
        XCTAssertEqual(raw.bytes.count, 8 * pattern * 2)
        let counts = raw.bytes.withUnsafeBytes { Array($0.bindMemory(to: UInt16.self)) }
        XCTAssertEqual(counts.map(Float.init), Array(expected[(4 * pattern)...]))
    }

    /// The same at 32 bits. Mutation: clear 8 and 16 bit counts only, or two of the four bytes - red.
    func testAMaskedPixelOf32BitsWithoutACountReadsAsZero() async throws {
        let reader = try DetectorScanReader(arinaMaster: fixture("strong_master.h5"))
        let source = try await reader.discoverPrimaryDataset()
        XCTAssertEqual(source.dtypeDescription, "uint32 (ARINA)")
        let pattern = try await reader.readPattern(LoadView(fullExtentOf: source), ry: 1, rx: 1)
        XCTAssertEqual(pattern[5 * 16 + 6], 0)
        let brightest = try XCTUnwrap(pattern.max())
        XCTAssertGreaterThan(brightest, 65_535, "the counts keep their 32 bits")
        XCTAssertLessThan(brightest, 4_000_000_000)
    }

    /// Mutation: ignore the crop's offsets when the masked pixels are placed - red.
    func testACroppedAndBinnedViewKeepsThePixelsInPlace() async throws {
        let reader = try DetectorScanReader(arinaMaster: fixture("wide_master.h5"))
        let source = try await reader.discoverPrimaryDataset()
        let full = try await reader.readScanTile(LoadView(fullExtentOf: source), yRange: 0..<3).pixels
        let crop = AxisCrop(yOffset: 2, xOffset: 4, height: 8, width: 10), scan = AxisCrop(yOffset: 1, xOffset: 1, height: 2, width: 3)
        for bin in [1, 2] {
            let view = try LoadView(source: source, specification: LoadSpecification(scanCrop: scan, detectorCrop: crop, detectorBin: bin))
            let tile = try await reader.readScanTile(view, yRange: 0..<2).pixels
            var expected: [Float] = []
            for ry in 1..<3 { for rx in 1..<4 { for qy in 0..<(8 / bin) { for qx in 0..<(10 / bin) {
                var sum: Float = 0
                let first: Int = (ry * 4 + rx) * 24 * 40
                for y in 0..<bin { for x in 0..<bin {
                    let row: Int = 2 + qy * bin + y, column: Int = 4 + qx * bin + x
                    sum += full[first + row * 40 + column]
                } }
                expected.append(sum)
            } } } }
            XCTAssertEqual(tile, expected, "bin \(bin)")
        }
    }

    /// The master names every file that was planned; a stopped scan may never have written the last ones.
    /// Mutation: refuse the scan, or say nothing about the files - red.
    func testAScanWithoutItsLastFilesOpensAndNamesThem() async throws {
        try copy(["wide_master.h5", "wide_data_000001.h5"])
        let reader = try DetectorScanReader(arinaMaster: directory.appendingPathComponent("wide_master.h5").path)
        let source = try await reader.discoverPrimaryDataset()
        XCTAssertEqual(source.shape, [3, 4, 24, 40])
        XCTAssertEqual(source.openingNote, "wide_data_000002.h5 cannot be found beside the master file: the scan was stopped, or not all of its files were "
            + "copied. Only 7 of its 12 patterns are there: the missing ones read as 0. "
            + "The detector masks 2 of its pixels: where they hold no count they read as 0.")
        XCTAssertEqual(reader.fileByteCount, 19_744 + 9323, "the files that are there")
        let tile = try await reader.readScanTile(LoadView(fullExtentOf: source), yRange: 0..<3).pixels, there = 7 * 24 * 40
        XCTAssertEqual(Array(tile[..<there]), Array(plantedWide()[..<there]))
        XCTAssertEqual(tile[there...].max(), 0)
    }

    private func refusal(ofMaster path: String) -> String {
        do { _ = try DetectorScanReader(arinaMaster: path); return "it opened" } catch {
            XCTAssertTrue(error is VendorRawError, "\(error)")
            return error.localizedDescription
        }
    }

    /// Mutation: open a scan with a gap, or pass the kit's sentence through - red.
    func testAMissingFirstDataFileIsNamed() throws {
        try copy(["wide_master.h5", "wide_data_000002.h5"])
        XCTAssertEqual(refusal(ofMaster: directory.appendingPathComponent("wide_master.h5").path),
                       "wide_data_000001.h5 cannot be found beside wide_master.h5. Keep all files of the scan in one folder. "
                           + "A scan that was stopped opens without its last files when its rows and columns are known.")
    }

    /// The master of wide without the scan's rows and columns: its 12 patterns make no square. The names of the two values are changed in
    /// the file, so that nobody finds them.
    /// Mutation: pass the kit's sentence through, which names neither the file nor what the app does with it - red.
    func testAScanWithoutAShapeThatMakesNoSquareIsRefusedInPlainWords() throws {
        try copy(["wide_master.h5", "wide_data_000001.h5", "wide_data_000002.h5"])
        let master = directory.appendingPathComponent("wide_master.h5")
        var bytes = try Data(contentsOf: master)
        for name in ["n_slow", "n_fast"] {
            let at = try XCTUnwrap(bytes.range(of: Data((name + "\0").utf8)))
            bytes.replaceSubrange(at, with: Data((name.dropLast() + "_\0").utf8))
        }
        try bytes.write(to: master)
        XCTAssertEqual(refusal(ofMaster: master.path), "wide_master.h5 does not state the scan's rows and columns, and its 12 patterns make no square. "
            + "\(AppName.display) cannot open such a scan as a whole yet; each of its data files opens as one line of patterns.")
        XCTAssertEqual(FileRouting.route(path: directory.appendingPathComponent("wide_data_000001.h5").path), .hdf5, "the only way to its patterns")
    }

    /// A data file points to its master only where that is the way to the whole scan. The master of wide states its shape, square's does not.
    /// Mutation: point to any master beside it, or to one that is not asked which files it names - red.
    func testADataFileOpensByItselfWhereItsMasterIsNoWayIn() throws {
        func route(_ name: String) -> OpenRoute { FileRouting.route(path: directory.appendingPathComponent(name).path) }
        func isRefused(_ name: String) -> Bool { if case .refused = route(name) { true } else { false } }
        try copy(["wide_master.h5", "wide_data_000001.h5", "square_master.h5", "square_data_000001.h5"])
        XCTAssertTrue(isRefused("wide_data_000001.h5"), "a scan without its last file opens by its master")
        XCTAssertTrue(isRefused("square_data_000001.h5"))
        // Left over from another scan of that name.
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("square_data_000001.h5"), to: directory.appendingPathComponent("wide_data_000009.h5"))
        XCTAssertEqual(route("wide_data_000009.h5"), .hdf5)
        // The first file is missing: the master opens nothing.
        try copy(["wide_data_000002.h5"])
        try FileManager.default.removeItem(at: directory.appendingPathComponent("wide_data_000001.h5"))
        XCTAssertEqual(route("wide_data_000002.h5"), .hdf5)
    }

    /// `wide_master.h5` in the test's folder with `old` in its bytes changed to `new`.
    private func changeMaster(_ old: Data, to new: Data) throws {
        let master = directory.appendingPathComponent("wide_master.h5")
        var bytes = try Data(contentsOf: master)
        let at = try XCTUnwrap(bytes.range(of: old))
        XCTAssertEqual(old.count, new.count)
        XCTAssertNil(bytes.range(of: old, in: at.upperBound..<bytes.endIndex), "one place only")
        bytes.replaceSubrange(at, with: new)
        try bytes.write(to: master)
    }

    /// An interrupted copy, and a master whose rows and columns fit no scan of its patterns: the master is refused, so the files that are
    /// whole open by themselves. Mutation: point to every master that states rows and columns - red.
    func testAWholeDataFileOpensWhereItsMasterIsRefused() throws {
        let files = ["wide_master.h5", "wide_data_000001.h5", "wide_data_000002.h5"], master = directory.appendingPathComponent("wide_master.h5").path
        func route() -> OpenRoute { FileRouting.route(path: directory.appendingPathComponent("wide_data_000001.h5").path) }
        try copy(files)
        let second = directory.appendingPathComponent("wide_data_000002.h5")
        try Data(contentsOf: second).prefix(700).write(to: second)
        XCTAssertTrue(refusal(ofMaster: master).contains("is not complete"))
        XCTAssertEqual(route(), .hdf5)
        for name in files { try FileManager.default.removeItem(at: directory.appendingPathComponent(name)) }

        func stated(_ rows: Int64, _ columns: Int64) -> Data {
            [rows, columns].reduce(into: Data()) { data, number in withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) } }
        }
        for (rows, columns) in [(0, 0), (1, 1), (3, 3)] as [(Int64, Int64)] {
            try copy(files)
            try changeMaster(stated(3, 4), to: stated(rows, columns))
            XCTAssertNotEqual(refusal(ofMaster: master), "it opened", "\(rows) x \(columns)")
            XCTAssertEqual(route(), .hdf5, "\(rows) x \(columns)")
            for name in files { try FileManager.default.removeItem(at: directory.appendingPathComponent(name)) }
        }
    }

    /// The files an export may not replace and an agent may not follow out of its folder.
    /// Mutation: leave out a kind, or the ones that are not there - red.
    func testTheFilesAScanIsReadWithAreKnown() throws {
        func names(_ file: String) -> [String] { CompanionFolder.files(readWith: directory.appendingPathComponent(file)).map(\.lastPathComponent) }
        try copy(["wide_master.h5", "square_data_000001.h5", "square_master.h5", "square.h5"])
        XCTAssertEqual(names("wide_master.h5"), ["wide_data_000001.h5", "wide_data_000002.h5"])
        XCTAssertEqual(names("square_master.h5"), ["square_data_000001.h5", "square.h5"])
        XCTAssertEqual(names("square_data_000001.h5"), [])
        for name in ["scan_movie.mrc", "scan_info.txt", "scan_scan_coordinates.csv", "set.hdr", "set1.mib", "set2.mib"] {
            try Data([1]).write(to: directory.appendingPathComponent(name))
        }
        XCTAssertEqual(names("scan_movie.mrc"), ["scan_info.txt", "scan_scan_coordinates.csv"])
        XCTAssertEqual(names("set2.mib"), ["set.hdr", "set1.mib", "set2.mib"])
        XCTAssertEqual(names("alone.mib"), ["alone.hdr", "alone.mib"])
        try Data(#"<root><raw_file filename="../elsewhere/scan_x4_y4.raw"/></root>"#.utf8).write(to: directory.appendingPathComponent("scan.xml"))
        let named = CompanionFolder.files(readWith: directory.appendingPathComponent("scan.raw")).map { $0.path.replacingOccurrences(of: directory.deletingLastPathComponent().path, with: "") }
        XCTAssertEqual(named, ["scan.xml", "scan_x4_y4.raw"].map { "/\(directory.lastPathComponent)/\($0)" } + ["/elsewhere/scan_x4_y4.raw"])
        XCTAssertEqual(names("scan.dm4"), [])
    }

    /// The kit takes a master called `.emd` too. Mutation: look into `.h5` and `.hdf5` files only - red.
    func testTheFilesOfAMasterCalledEmdAreKnown() throws {
        try copy(["wide_master.h5", "wide_data_000001.h5", "wide_data_000002.h5"])
        let master = directory.appendingPathComponent("wide.emd"), data = directory.appendingPathComponent("wide_data_000001.h5")
        try FileManager.default.moveItem(at: directory.appendingPathComponent("wide_master.h5"), to: master)
        XCTAssertEqual(FileRouting.route(path: master.path), .arina)
        _ = try DetectorScanReader(arinaMaster: master.path)
        XCTAssertTrue(CompanionFolder.isRead(data, with: master))
        XCTAssertNil(CompanionFolder.need(for: master))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: data.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: data.path) }
        XCTAssertNotNil(CompanionFolder.need(for: master))
    }

    /// A master that names a file by which no export and no agent's open would know it: not opened. Its other files open by themselves.
    /// Mutation: open whatever the kit reads - red.
    func testAMasterThatNamesAFileOfAnotherKindIsRefused() throws {
        try copy(["wide_master.h5", "wide_data_000001.h5"])
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("wide_data_000002.h5"), to: directory.appendingPathComponent("wide_data_00002.dat"))
        try changeMaster(Data("wide_data_000002.h5\0".utf8), to: Data("wide_data_00002.dat\0".utf8))
        XCTAssertEqual(refusal(ofMaster: directory.appendingPathComponent("wide_master.h5").path),
                       "wide_master.h5 names wide_data_00002.dat as a file of its scan. \(AppName.display) opens a scan whose data files have the names the "
                           + "detector gives them, such as scan_data_000001.h5.")
        XCTAssertEqual(FileRouting.route(path: directory.appendingPathComponent("wide_data_000001.h5").path), .hdf5)
    }

    /// The master of a scan of 3000 x 3000 can be 72 MB large, with the names of its files at the end. Here an HDF5 file with a user block of
    /// 64 MiB, which takes no room on the disk. Under another name it is too large to be known by its content.
    /// Mutation: look for the names in the first 64 MiB only, or open the data files before the names are asked about - red.
    func testTheNamesInAVeryLargeMasterAreFound() throws {
        try copy(["wide_data_000001.h5", "wide_data_000002.h5"])
        let master = directory.appendingPathComponent("wide_master.h5"), renamed = directory.appendingPathComponent("wide.h5")
        XCTAssertTrue(FileManager.default.createFile(atPath: master.path, contents: nil))
        let file = try FileHandle(forWritingTo: master)
        try file.seek(toOffset: 64 << 20)
        try file.write(contentsOf: Data(contentsOf: fixtures.appendingPathComponent("wide_master.h5")))
        try file.close()
        XCTAssertEqual(refusal(ofMaster: master.path), "it opened")
        XCTAssertTrue(CompanionFolder.isRead(directory.appendingPathComponent("wide_data_000002.h5"), with: master))
        guard case .refused(let why) = FileRouting.route(path: directory.appendingPathComponent("wide_data_000001.h5").path) else {
            return XCTFail("a part of the scan is not a dataset")
        }
        XCTAssertTrue(why.contains("open wide_master.h5"), why)
        // The sandbox hides the data files, and nothing asks for their folder.
        let hidden = directory.appendingPathComponent("wide_data_000001.h5").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: hidden)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: hidden) }
        try FileManager.default.moveItem(at: master, to: renamed)
        XCTAssertEqual(refusal(ofMaster: renamed.path), "wide.h5 is the master file of an ARINA scan under another name. Give it a name that ends in "
            + "_master.h5, as the detector does, and open it again.")
    }

    /// What the HDF5 layer cannot read is said with the scan's name and what to do, without the folders above it.
    /// Mutation: pass the HDF5 layer's own sentence through - red.
    func testADamagedOrForbiddenDataFileIsSaidInPlainWords() throws {
        try copy(["wide_master.h5", "wide_data_000001.h5", "wide_data_000002.h5"])
        let master = directory.appendingPathComponent("wide_master.h5").path, data = directory.appendingPathComponent("wide_data_000002.h5")
        func refusal() -> String { self.refusal(ofMaster: master) }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: data.path)
        XCTAssertEqual(refusal(), "\(AppName.display) may not read one of the files of wide_master.h5. Open it again and allow its folder when asked. "
            + "If nothing is asked, change the files' permissions in the Finder (File > Get Info).")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: data.path)
        try Data(contentsOf: data).prefix(700).write(to: data)
        XCTAssertEqual(refusal(), "One of the files of wide_master.h5 is not complete or not an HDF5 file. Copy all files of the scan again.")
    }

    /// Mutation: route the master as HDF5, or let a data file open alone - red.
    func testTheMasterFileOpensAndADataFilePointsToIt() async throws {
        XCTAssertEqual(FileRouting.route(path: fixture("wide_master.h5")), .arina)
        guard case .refused(let why) = FileRouting.route(path: fixture("wide_data_000001.h5")) else { return XCTFail("a part of the scan is not a dataset") }
        XCTAssertTrue(why.contains("open wide_master.h5"), why)
        // The sandbox hides the master of a data file that was opened alone.
        try copy(["wide_master.h5", "wide_data_000001.h5", "wide_data_000002.h5"])
        let hidden = directory.appendingPathComponent("wide_master.h5"), part = directory.appendingPathComponent("wide_data_000001.h5")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: hidden.path)
        guard case .refused = FileRouting.route(path: part.path) else { return XCTFail("the master opens once its folder is allowed") }
        for name in ["wide_master.h5", "wide_data_000001.h5", "wide_data_000002.h5"] { try FileManager.default.removeItem(at: directory.appendingPathComponent(name)) }
        try copy(["wide_data_000001.h5"])
        XCTAssertEqual(FileRouting.route(path: directory.appendingPathComponent("wide_data_000001.h5").path), .hdf5, "no master beside it: any HDF5 file")
        let reader = try await AppState.makeReader(for: URL(fileURLWithPath: fixture("wide_master.h5")))
        XCTAssertTrue(reader is DetectorScanReader)
    }

    /// Mutation: return nil for a data file that cannot be opened, or ask when every file opens - red.
    func testTheFolderIsAskedForOnlyWhenADataFileCannotBeOpened() throws {
        try copy(["wide_master.h5", "wide_data_000001.h5"])
        let master = directory.appendingPathComponent("wide_master.h5"), data = directory.appendingPathComponent("wide_data_000001.h5")
        XCTAssertNil(CompanionFolder.need(for: master))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: data.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: data.path) }
        let need = try XCTUnwrap(CompanionFolder.need(for: master))
        XCTAssertEqual(need.folder.standardizedFileURL, directory.standardizedFileURL)
        XCTAssertNil(CompanionFolder.need(for: directory.appendingPathComponent("scan.h5")), "any other HDF5 file")
    }

    /// The scan step may be in `<name>.h5`, and the data files of a renamed master have names that only the master knows.
    /// Mutation: look at the first data file only - red.
    func testTheFolderIsAskedForTheStepFileAndARenamedMaster() throws {
        try copy(["square_master.h5", "square_data_000001.h5", "square.h5"])
        let step = directory.appendingPathComponent("square.h5"), data = directory.appendingPathComponent("square_data_000001.h5"), master = directory.appendingPathComponent("square_master.h5")
        XCTAssertNil(CompanionFolder.need(for: master))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: step.path)
        XCTAssertNotNil(CompanionFolder.need(for: master))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: step.path)

        let renamed = directory.appendingPathComponent("grain 3_master.h5")
        try FileManager.default.moveItem(at: master, to: renamed)
        XCTAssertNil(CompanionFolder.need(for: renamed), "its data file opens")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: data.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: data.path) }
        XCTAssertNotNil(CompanionFolder.need(for: renamed))

        // Renamed altogether it is known by its content, as the reader knows it; any other HDF5 file that names files is not.
        let free = directory.appendingPathComponent("grain 3.h5"), foreign = directory.appendingPathComponent("foreign.h5")
        try FileManager.default.moveItem(at: renamed, to: free)
        XCTAssertNotNil(CompanionFolder.need(for: free))
        XCTAssertEqual(FileRouting.route(path: free.path), .arina)
        var bytes = try Data(contentsOf: free)
        while let at = bytes.range(of: Data("detectorSpecific".utf8)) { bytes.replaceSubrange(at, with: Data("anotherInstrument".utf8.prefix(16))) }
        try bytes.write(to: foreign)
        XCTAssertNil(CompanionFolder.need(for: foreign))

        // A file of that name that points to no other file is no such scan: nobody is asked for anything.
        let other = directory.appendingPathComponent("square_data_master.h5")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("square_data_000001.h5"), to: other)
        XCTAssertNil(CompanionFolder.need(for: other))
        XCTAssertEqual(CompanionFolder.arinaDataFiles(named: fixtures.appendingPathComponent("wide_master.h5")),
                       ["wide_data_000001.h5", "wide_data_000002.h5"])
    }

    /// Mutation: read on without asking whether the disk is there, or ask again after it was gone - red.
    func testAReadAfterTheDiskWentSaysSo() async throws {
        nonisolated final class Disk: @unchecked Sendable { var isThere = true }   // set between awaited reads only
        let blockfile = try writeBlockfile("disk.blo", rows: 2, columns: 2, side: 8, step: (1, 1))
        for name in ["wide_master.h5", "disk.blo"] {
            let disk = Disk(), watch = MappingLiveness { disk.isThere }
            let reader = name == "disk.blo" ? try DetectorScanReader(blockfile: blockfile, liveness: watch)
                : try DetectorScanReader(arinaMaster: fixture(name), liveness: watch)
            let view = LoadView(fullExtentOf: try await reader.discoverPrimaryDataset())
            _ = try await reader.readPattern(view, ry: 0, rx: 0)
            disk.isThere = false
            for _ in 0..<2 {
                do { _ = try await reader.readPattern(view, ry: 0, rx: 0); XCTFail("\(name) was read from a disk that is gone") } catch {
                    XCTAssertEqual(error.localizedDescription, "\(name) is no longer reachable: its disk was disconnected. Reconnect it and reopen.")
                }
                disk.isThere = true   // the old file stays dead after a reconnect
            }
        }
    }

    // MARK: NanoMEGAS

    /// A blockfile of `rows` x `columns` patterns of `side` x `side` bytes, ending after `stored` of them. Pixel `i` of pattern `n` is
    /// (31 n + i) mod 251. The layout is RosettaSciIO's `rsciio/blockfile/_api.py`.
    private func writeBlockfile(_ name: String, rows: Int, columns: Int, side: Int, step: (x: Double, y: Double), volts: UInt32 = 200_000,
                                stored: Int? = nil) throws -> String {
        func little<T: FixedWidthInteger>(_ value: T) -> [UInt8] { withUnsafeBytes(of: value.littleEndian) { Array($0) } }
        var head = Array("IMGBLO".utf8)
        head += little(UInt16(0x0102))
        for offset in [0x1000, 0x1000 + rows * columns, 0] { head += little(UInt32(offset)) }
        for number in [side, 0, columns, rows, 0] { head += little(UInt16(number)) }
        head += little(step.x.bitPattern)
        head += little(step.y.bitPattern)
        head += little(volts)
        head += little(UInt16(8000))
        head += little(UInt32(1500))
        head += little(Double(46000).bitPattern)
        var data = Data(head)
        data.append(Data(count: 0x1000 + rows * columns - data.count))
        for n in 0..<(stored ?? rows * columns) {
            data.append(contentsOf: [0xAA, 0x55])
            data.append(contentsOf: little(UInt32(n)))
            let pixels: [UInt8] = (0..<(side * side)).map { (i: Int) in UInt8((31 * n + i) % 251) }
            data.append(contentsOf: pixels)
        }
        let url = directory.appendingPathComponent(name)
        try data.write(to: url)
        return url.path
    }

    /// Mutation: drop the step or the voltage, name another unit, or keep a voltage of 0 - red.
    func testABlockfileOpensWithItsStepAndVoltage() async throws {
        let path = try writeBlockfile("scan.blo", rows: 3, columns: 4, side: 16, step: (2.5, 2.5))
        XCTAssertEqual(FileRouting.route(path: path), .blockfile)
        let reader = try await AppState.makeReader(for: URL(fileURLWithPath: path))
        let source = try await reader.discoverPrimaryDataset()
        XCTAssertEqual(source.shape, [3, 4, 16, 16])
        XCTAssertEqual(source.dtypeDescription, "uint8 (blockfile)")
        let calibration = await reader.pixelCalibration()
        XCTAssertEqual(calibration?.rSize, 2.5)
        XCTAssertEqual(calibration?.rUnits, "nm")
        XCTAssertNil(calibration?.qSize, "centimetres on the camera are no reciprocal pixel size")
        let voltage = await AcceleratingVoltage.kilovolts(from: reader)
        XCTAssertEqual(voltage, 200)
        XCTAssertNil(source.openingNote)
        let pattern = try await reader.readPattern(LoadView(fullExtentOf: source), ry: 1, rx: 2)
        let planted: [Float] = (0..<256).map { (i: Int) in Float((186 + i) % 251) }
        XCTAssertEqual(pattern, planted, "pattern 6 of the file")

        let unstated = try DetectorScanReader(blockfile: try writeBlockfile("unstated.blo", rows: 2, columns: 2, side: 8, step: (1, 1), volts: 0))
        let none = await AcceleratingVoltage.kilovolts(from: unstated)
        XCTAssertNil(none, "0 V is a field nobody filled in")
    }

    /// Mutation: say nothing about the missing patterns, or take one of two different steps - red.
    func testAShortBlockfileAndUnevenStepsAreSaid() async throws {
        let short = try DetectorScanReader(blockfile: try writeBlockfile("short.blo", rows: 3, columns: 4, side: 8, step: (1, 1), stored: 7))
        let source = try await short.discoverPrimaryDataset()
        XCTAssertEqual(source.openingNote, "The file ends after 7 of its 12 patterns: the missing ones read as 0.")
        let last = try await short.readPattern(LoadView(fullExtentOf: source), ry: 2, rx: 3)
        XCTAssertEqual(last, [Float](repeating: 0, count: 64))

        let uneven = try DetectorScanReader(blockfile: try writeBlockfile("uneven.blo", rows: 2, columns: 2, side: 8, step: (2, 3)))
        let calibration = await uneven.pixelCalibration()
        XCTAssertNil(calibration)
        let note = try await uneven.discoverPrimaryDataset().openingNote
        XCTAssertEqual(note, "The scan steps differ (2 nm along x, 3 nm along y): no scan step was taken from the file.")
    }

    /// Nobody waits for the pixels any more: that is no fault of the file, and no failure of the data's source.
    /// Mutation: word the kit's cancellation as a refusal - red.
    func testACancelledReadIsACancellationAndNoRefusal() async throws {
        let path = try writeBlockfile("long.blo", rows: 20, columns: 20, side: 8, step: (1, 1))
        let read = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            let reader = try DetectorScanReader(blockfile: path)
            _ = try await reader.readScanTile(LoadView(fullExtentOf: try await reader.discoverPrimaryDataset()), yRange: 0..<20)
        }
        do { try await read.value; XCTFail("the read went on") } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
    }

    func testAnotherDatasetsViewIsRefused() async throws {
        let one = try DetectorScanReader(blockfile: try writeBlockfile("one.blo", rows: 2, columns: 2, side: 8, step: (1, 1)))
        let two = try DetectorScanReader(blockfile: try writeBlockfile("two.blo", rows: 2, columns: 3, side: 8, step: (1, 1)))
        let foreign = LoadView(fullExtentOf: try await two.discoverPrimaryDataset())
        do { _ = try await one.readScanTile(foreign, yRange: 0..<0); XCTFail("an empty tile of another dataset is not an answer") } catch {}
        let own = LoadView(fullExtentOf: try await one.discoverPrimaryDataset())
        do { _ = try await one.readPattern(own, ry: 2, rx: 0); XCTFail("outside the scan") } catch { XCTAssertTrue(error is VendorRawError) }
    }

    /// The kit reads TVIPS streams but has met no real one: the app names the format and does not open it.
    func testATVIPSRecordingIsNamedAndNotOpened() throws {
        let url = directory.appendingPathComponent("scan_000.tvips")
        try Data([0, 1, 0, 0, 2, 0, 0, 0] + [UInt8](repeating: 0, count: 248)).write(to: url)
        guard case .refused(let why) = FileRouting.route(path: url.path) else { return XCTFail("a TVIPS file is not opened yet") }
        XCTAssertTrue(why.contains("scan_000.tvips") && why.contains("TVIPS"), why)
    }

    /// Mutation: drop "blo" from the open panel's list or from Info.plist - red.
    func testBlockfilesAreOfferedByTheOpenPanelAndTheFinder() throws {
        XCTAssertTrue(FileRouting.openPanelExtensions.contains("blo"))
        let types = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
        let viewer = types.filter { $0["CFBundleTypeRole"] as? String == "Viewer" }.flatMap { $0["CFBundleTypeExtensions"] as? [String] ?? [] }
        XCTAssertTrue(viewer.contains("blo"), "\(viewer)")
    }
}
