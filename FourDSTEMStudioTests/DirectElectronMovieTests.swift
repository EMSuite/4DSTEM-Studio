//
//  DirectElectronMovieTests.swift
//  Direct Electron's 4D-STEM movies through the app's reader: the route (an .mrc is a scan only with its settings file beside it), the
//  sizes the settings state, the notes, the refusals and the folder the sandbox needs. The files are written here; the maker's own ones
//  are FormatoKit's to check (its docs/parity.md).
//  Red before: every .mrc was refused as an image.
//

import XCTest
import DSTEMCore
@testable import FourDSTEMStudio

final class DirectElectronMovieTests: XCTestCase {

    private var directory: URL!
    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("de-movies-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }

    /// `<name>_movie.mrc` of `patterns` patterns of 2 x 3 pixels, 0, 1, 2, ... as uint16, its settings and the positions of its scan.
    private func write(_ name: String, patterns: Int, settings: [String: String]?, positions: [(x: Int, y: Int)]? = nil) throws -> URL {
        var words = [UInt32](repeating: 0, count: 256)
        words[0] = 3; words[1] = 2; words[2] = UInt32(patterns); words[3] = 6
        var bytes = words.withUnsafeBytes { Data($0) }
        for value in 0..<UInt16(patterns * 6) { withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) } }
        let movie = directory.appendingPathComponent("\(name)_movie.mrc")
        try bytes.write(to: movie)
        if let settings {
            let text = settings.map { "\($0.key) = \($0.value)" }.joined(separator: "\n")
            try text.write(to: directory.appendingPathComponent("\(name)_info.txt"), atomically: true, encoding: .utf8)
        }
        if let positions {
            let text = positions.map { "\($0.x),\($0.y)\n" }.joined()
            try text.write(to: directory.appendingPathComponent("\(name)_scan_coordinates.csv"), atomically: true, encoding: .utf8)
        }
        return movie
    }

    private let raster = ["Scan - Enable": "Enable", "Scan - Type": "Raster", "Scan - Size X": "4", "Scan - Size Y": "3",
                          "Specimen Pixel Size X (nanometers)": "0.5", "Specimen Pixel Size Y (nanometers)": "0.5",
                          "Diffraction Pixel Size X": "0.02", "Diffraction Pixel Size Y": "0.02",
                          "Instrument Accelerating Voltage (V)": "300000"]

    /// Mutation: refuse every .mrc again, or drop the detector's pixel size - red.
    func testAMovieOpensAsTheScanItsSettingsState() async throws {
        let movie = try write("scan", patterns: 12, settings: raster)
        XCTAssertEqual(FileRouting.route(path: movie.path), .directElectron)
        let reader = try await AppState.makeReader(for: movie)
        let source = try await reader.discoverPrimaryDataset()
        XCTAssertEqual(source.shape, [3, 4, 2, 3])
        XCTAssertEqual(source.dtypeDescription, "uint16 (Direct Electron)")
        XCTAssertNil(source.openingNote)
        let calibration = await reader.pixelCalibration()
        XCTAssertEqual(calibration?.rSize, 0.5)
        XCTAssertEqual(calibration?.rUnits, "nm")
        XCTAssertEqual(calibration?.qSize, 0.02)
        XCTAssertEqual(calibration?.qUnits, "nm^-1")
        let kilovolts = await reader.readDoubleAttribute(AcceleratingVoltage.attributeName, onObjectPath: "/")
        XCTAssertEqual(kilovolts, 300)
        let pattern = try await reader.readPattern(LoadView(fullExtentOf: source), ry: 1, rx: 2)
        XCTAssertEqual(pattern, [36, 37, 38, 39, 40, 41])
    }

    /// Mutation: say nothing about the missing patterns, or give a size nobody set - red.
    func testAStoppedScanAndASizeNobodySet() async throws {
        let unset = raster.merging(["Diffraction Pixel Size X": "-1", "Diffraction Pixel Size Y": "-1"]) { $1 }
        let reader = try DetectorScanReader(directElectron: try write("stopped", patterns: 7, settings: unset).path)
        let source = try await reader.discoverPrimaryDataset()
        XCTAssertEqual(source.shape, [3, 4, 2, 3])
        XCTAssertEqual(source.openingNote, "The scan was stopped after 7 of its 12 patterns: the missing ones read as 0.")
        let calibration = await reader.pixelCalibration()
        XCTAssertEqual(calibration?.rSize, 0.5)
        XCTAssertNil(calibration?.qSize)
        XCTAssertNil(calibration?.qUnits)
        let missing = try await reader.readPattern(LoadView(fullExtentOf: source), ry: 1, rx: 3)
        XCTAssertEqual(missing, [0, 0, 0, 0, 0, 0])
    }

    func testAScanThatWasNoRasterSaysWhatIsEmpty() async throws {
        let settings = raster.merging(["Scan - Type": "XY File"]) { $1 }
        let reader = try DetectorScanReader(directElectron: try write("custom", patterns: 3, settings: settings, positions: [(2, 0), (0, 1), (1, 1)]).path)
        let source = try await reader.discoverPrimaryDataset()
        XCTAssertEqual(source.shape, [2, 3, 2, 3])
        XCTAssertEqual(source.openingNote, "The scan was no raster (\"XY File\"): 3 of its 6 positions have no pattern and read as 0.")
        let first = try await reader.readPattern(LoadView(fullExtentOf: source), ry: 0, rx: 2)
        XCTAssertEqual(first, [0, 1, 2, 3, 4, 5])
        let twice = try write("twice", patterns: 3, settings: settings, positions: [(0, 0), (1, 0), (1, 0)]).path
        XCTAssertThrowsError(try DetectorScanReader(directElectron: twice)) { error in
            XCTAssertEqual(error.localizedDescription, "twice_movie.mrc holds up to 2 patterns for one scan position, which \(AppName.display) does not open.")
        }
    }

    /// Mutation: open a movie without its settings, or say of every image that settings are missing - red.
    func testAnyOtherMRCIsNoDataset() async throws {
        guard case .refused(let alone) = FileRouting.route(path: try write("alone", patterns: 2, settings: nil).path) else { return XCTFail("no settings, no scan") }
        XCTAssertTrue(alone.contains("_info.txt"), alone)
        let image = directory.appendingPathComponent("image.mrc")
        try FileManager.default.copyItem(at: directory.appendingPathComponent("alone_movie.mrc"), to: image)
        XCTAssertEqual(FileRouting.route(path: image.path), .refused("image.mrc is an MRC image or stack, not a 4D dataset."))
        let film = try write("film", patterns: 2, settings: ["Scan - Enable": "Disable"])
        do {
            _ = try await AppState.makeReader(for: film)
            XCTFail("a movie of one place is no scan")
        } catch { XCTAssertTrue(error.localizedDescription.contains("film_movie.mrc"), error.localizedDescription) }
    }

    /// Mutation: leave the positions out, or ask when every file opens - red.
    func testTheFolderIsAskedForWhenTheSettingsOrThePositionsCannotBeOpened() throws {
        let movie = try write("scan", patterns: 1, settings: raster, positions: [(0, 0)])
        XCTAssertNil(CompanionFolder.need(for: movie))
        for name in ["scan_info.txt", "scan_scan_coordinates.csv"] {
            let companion = directory.appendingPathComponent(name).path
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: companion)
            let need = try XCTUnwrap(CompanionFolder.need(for: movie), name)
            XCTAssertEqual(need.folder.standardizedFileURL, directory.standardizedFileURL)
            XCTAssertTrue(need.description.contains("scan_info.txt"), need.description)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: companion)
        }
        // The settings of a movie named by date and number may have another name, which a folder that cannot be listed hides.
        let dated = try write("20250429_06688_0", patterns: 1, settings: nil), other = try write("other", patterns: 1, settings: nil)
        XCTAssertNil(CompanionFolder.need(for: dated), "the folder can be listed: there is no such file")
        try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path) }
        XCTAssertNotNil(CompanionFolder.need(for: dated))
        XCTAssertNil(CompanionFolder.need(for: other), "any other .mrc is refused without a question")
    }
}
