//
//  WorkingMapStoreTests.swift
//  #576: the strain, orientation and phase maps in the session file, at the file's side: every number back bit for bit, untouched by
//  the saves that do not carry them, and a damaged or newer one refused alone. Each test names the mutation it was written against.
//

import XCTest
import DSTEMCore
import FormatoCore
import FormatoHDF5

final class WorkingMapStoreTests: XCTestCase {

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("WorkingMapStoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func url(_ name: String = "scan") -> URL { folder.appendingPathComponent("\(name).mac4dstem.h5") }
    private let calibration = PixelCalibration(rSize: 1.5, rUnits: "nm", qSize: 0.01, qUnits: "A^-1", qrFlip: false)

    /// One column of every type, a NaN, an infinity and an empty column.
    private func map(_ kind: StoredWorkingMap.Kind, first: Float = 0.1) -> StoredWorkingMap {
        StoredWorkingMap(kind: kind, width: 3, height: 2, header: #"{"of":"\#(kind.rawValue)","words":"β″ \"quoted\""}"#, columns: [
            "flags": .uint8([0, 1, 255, 3, 4, 5]), "index": .int32([-1, 0, .max, .min, 7, 8]),
            "value": .float32([first, .nan, -.infinity, 1e-38, 5, 6]), "relationship.relation": .float64([0.1, .nan, 3]),
            "none": .float64([]),
        ])
    }

    @discardableResult
    private func save(_ maps: [StoredWorkingMap], to url: URL, vectors: BraggVectors? = nil) throws -> String? {
        try BraggVectorEMDWriter.mergeSessionWork(vectors: vectors, workingMaps: maps, qWidth: 16, qHeight: 16, calibration: calibration,
                                                  to: url)
    }

    private func maps(in url: URL) throws -> [StoredWorkingMap.Kind: StoredWorkingMap] {
        try BraggVectorEMDWriter.loadWorkingMaps(from: url).reduce(into: [:]) { found, read in
            if case .map(let map) = read { found[map.kind] = map }
        }
    }

    /// Mutations: the empty column left out of the header; a float32 column written as float64; the owner's words cut.
    func testEveryNumberComesBackBitForBit() throws {
        let saved = StoredWorkingMap.Kind.allCases.enumerated().map { map($1, first: Float($0)) }
        try save(saved, to: url())
        XCTAssertEqual(try maps(in: url()), Dictionary(uniqueKeysWithValues: saved.map { ($0.kind, $0) }))
        let session = try BraggVectorEMDWriter.loadSession(from: url())
        XCTAssertEqual(session.inventory.workingMaps, [.strain, .orientation, .phase])
        XCTAssertEqual(session.calibration?.rSize, 1.5)
        XCTAssertEqual(session.inventory.results.count, 0, "a map is no picture for Results")
    }

    /// A session from before this has no maps, and opens as it did. Mutation: `loadWorkingMaps` throwing on the missing group.
    func testASessionWithoutMapsReadsAsNone() throws {
        try BraggVectorEMDWriter.mergeCalibration(calibration, qWidth: 16, qHeight: 16, to: url())
        XCTAssertEqual(try BraggVectorEMDWriter.loadWorkingMaps(from: url()), [])
        XCTAssertEqual(try BraggVectorEMDWriter.loadSession(from: url()).inventory.workingMaps, [])
        XCTAssertEqual(try BraggVectorEMDWriter.loadWorkingMaps(from: url("absent")), [])
    }

    /// The minimum reader stays where it was: a version from before this still opens the file. Mutation: the marker raised.
    func testMapsDoNotLockOutAnEarlierVersion() throws {
        try save([map(.strain)], to: url())
        XCTAssertNoThrow(try BraggVectorEMDWriter.loadSession(from: url(), supportedSchema: BraggVectorEMDWriter.minimumReaderSchema(for: nil)))
    }

    /// Every save that says nothing about the maps keeps them, and one that brings a map replaces that map alone.
    /// Mutations: the carry left out; the carry restricted to the kinds this version knows; the new map written beside the old.
    func testOtherSavesCarryTheMaps() throws {
        try save([map(.strain, first: 1), map(.phase, first: 2)], to: url())
        try BraggVectorEMDWriter.mergeCalibration(calibration, qWidth: 16, qHeight: 16, to: url())
        XCTAssertEqual(try maps(in: url()), [.strain: map(.strain, first: 1), .phase: map(.phase, first: 2)])

        try save([map(.strain, first: 9), map(.orientation, first: 3)], to: url())
        XCTAssertEqual(try maps(in: url()), [.strain: map(.strain, first: 9), .orientation: map(.orientation, first: 3),
                                             .phase: map(.phase, first: 2)])
    }

    /// Mutations: the removal dropping every map; the removed map carried back from the old file.
    func testRemovingOneMapKeepsTheRest() throws {
        let vectors = BraggVectors(scanWidth: 1, scanHeight: 1, peaks: [[BraggPeak(x: 3, y: 4, intensity: 1)]])
        try save([map(.strain), map(.phase)], to: url(), vectors: vectors)
        try BraggVectorEMDWriter.removeWorkingMap(.strain, qWidth: 16, qHeight: 16, calibration: calibration, from: url())
        XCTAssertEqual(try maps(in: url()), [.phase: map(.phase)])
        XCTAssertEqual(try BraggVectorEMDWriter.loadPeakGrid(from: url())?.vectors.totalPeakCount, 1)
    }

    func testAColumnNameThatIsAPathIsNotWritten() throws {
        for name in ["../metadatabundle", "a/b", "header", "", ".", "Exx"] {
            let bad = StoredWorkingMap(kind: .strain, width: 1, height: 1, header: "{}", columns: [name: .uint8([1])])
            XCTAssertThrowsError(try save([bad], to: url()), name)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url().path), "a refused save leaves no file")
    }

    // MARK: Files this version did not write

    /// A session whose `strain` group is written by `body`, beside a good phase map and a group of an analysis this version lacks.
    private func crafted(_ name: String, header: String?, _ body: (HDF5WriteSession, String) throws -> Void = { _, _ in }) throws -> URL {
        let good = url("good-\(name)"), out = url(name)
        try save([map(.phase)], to: good)
        let root = "/" + SessionSidecarFormat.rootGroupName, group = "\(root)/working_maps"
        HDF5Serial.acquire(); defer { HDF5Serial.release() }
        try HDF5NewFile.write(to: out) { session in
            try session.createGroup(root)
            try session.createGroup(group)
            try session.copyObject(from: good, "\(group)/phase_mapping", to: "\(group)/phase_mapping")
            try session.createGroup("\(group)/of_a_later_version")
            try session.writeText("\(group)/of_a_later_version/header", "{}")
            try session.createGroup("\(group)/strain")
            if let header { try session.writeText("\(group)/strain/header", header) }
            try body(session, "\(group)/strain")
        }
        return out
    }

    private func refusal(_ url: URL) throws -> String? {
        let reads = try BraggVectorEMDWriter.loadWorkingMaps(from: url)
        XCTAssertTrue(reads.contains(.map(map(.phase))), "the good map beside it is read")
        return reads.lazy.compactMap { if case .refused(.strain, let reason) = $0 { reason } else { nil } }.first
    }

    private func column(_ values: [Float], shape: [Int]? = nil) throws -> FormatoArray {
        try FormatoArray(dataType: .float32, shape: shape ?? [values.count], bytes: values.withUnsafeBytes { Data($0) })
    }

    private func header(version: Int = 1, count: Int = 2, type: String = "float32", name: String = "exx", width: Int = 2) -> String {
        #"{"version":\#(version),"width":\#(width),"height":1,"columns":[{"name":"\#(name)","type":"\#(type)","count":\#(count)}],"owner":"{}"}"#
    }

    /// Mutations: any one of the reader's checks removed (the later version read as this one; a missing or short column filled in; a
    /// column of another type or shape reinterpreted; a header's path followed out of its group).
    func testADamagedOrNewerMapIsRefusedAlone() throws {
        let good = try crafted("fine", header: header()) { try $0.writeDataset("\($1)/exx", try self.column([1, 2])) }
        XCTAssertNil(try refusal(good), "precondition: the crafted file is read when nothing is wrong with it")
        XCTAssertEqual(try maps(in: good)[.strain]?.columns, ["exx": .float32([1, 2])])

        let newer = #"{"version":2,"tables":"in words this version does not know"}"#
        XCTAssertEqual(try refusal(crafted("newer", header: newer)), "it was saved by a newer \(AppName.display)")
        XCTAssertEqual(try refusal(crafted("headerless", header: nil)), "its header is missing")
        XCTAssertEqual(try refusal(crafted("garbage", header: "not JSON")), "its header cannot be read")
        XCTAssertEqual(try refusal(crafted("no-size", header: header(width: 0))), "its header cannot be read")
        XCTAssertEqual(try refusal(crafted("overflow", header: header(width: .max).replacingOccurrences(of: "\"height\":1", with: "\"height\":2"))),
                       "its header cannot be read")
        XCTAssertEqual(try refusal(crafted("path", header: header(name: "../phase_mapping/value"))), "its header names a column that no save writes")
        let wrong = "its column exx is not what the header says"
        XCTAssertEqual(try refusal(crafted("missing", header: header())), wrong)
        XCTAssertEqual(try refusal(crafted("short", header: header(count: 3)) { try $0.writeDataset("\($1)/exx", try self.column([1, 2])) }), wrong)
        XCTAssertEqual(try refusal(crafted("type", header: header(type: "int32")) { try $0.writeDataset("\($1)/exx", try self.column([1, 2])) }), wrong)
        XCTAssertEqual(try refusal(crafted("shape", header: header()) { try $0.writeDataset("\($1)/exx", try self.column([1, 2], shape: [2, 1])) }), wrong)
    }

    /// The map of an analysis a later version adds is not this version's to lose. Mutation: carrying by `Kind`.
    func testAMapOfALaterVersionIsCarriedThroughASave() throws {
        let file = try crafted("later", header: header()) { try $0.writeDataset("\($1)/exx", try self.column([1, 2])) }
        try save([map(.orientation)], to: file)
        HDF5Serial.acquire(); defer { HDF5Serial.release() }
        let reader = try HDF5Reader(url: file)
        XCTAssertNoThrow(try reader.datasetInfo("/\(SessionSidecarFormat.rootGroupName)/working_maps/of_a_later_version/header"))
    }
}
