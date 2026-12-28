//
//  ACOMAngleUnitTests.swift
//  The orientation maps of angles hold what their unit says. DiffractoKit's planes give the in-plane angle, φ₁ and φ₂ as parts of a turn
//  and Φ as a part of a half turn; the app showed, exported and saved them under "rad". They are radians now, and a map saved before is
//  read as radians.
//

import DiffractoCore
import DiffractoOrientation
import XCTest
@testable import DSTEMCore
import DSTEMSession
@testable import FourDSTEMStudio

@MainActor
final class ACOMAngleUnitTests: XCTestCase {
    private let angles: [ACOMDisplayMode: Float] = [.inPlane: 1.5, .phi1: 2 * .pi - 0.25, .Phi: 0.7, .phi2: 4]

    /// One matched position whose φ₁ is stored as -0.25, a full turn short.
    private func orientationMap() -> OrientationMap {
        var match = OrientationResult.empty
        match.templateIndex = 0
        match.inPlaneAngle = 1.5
        match.euler = EulerAngles(phi1: -0.25, Phi: 0.7, phi2: 4)
        var map = OrientationMap(width: 1, height: 1, symmetry: .cubic)
        map.results = [match]
        return map
    }

    /// Mutation: the kit's parts of a turn published as they are (as until 5.5.0) - red for all four.
    func testAnAngleMapHoldsTheRadiansItsUnitSays() throws {
        let state = AppState()
        state.acomSession.orientationMap = orientationMap()
        state.navigation.analysisMode = .acom
        for (display, radians) in angles {
            state.acomSession.display = display
            state.applyACOMDisplay()
            let product = try XCTUnwrap(state.resultPresentation.product, display.rawValue)
            XCTAssertEqual(product.valueUnits, "rad", display.rawValue)
            XCTAssertEqual(try XCTUnwrap(state.resultPresentation.resultImage).pixels[0], radians, accuracy: 1e-5, display.rawValue)
            // What Export Data writes and Save Results stores is this same map, marked as radians.
            let saved = try XCTUnwrap(state.currentScalarResultMapForPersistence())
            XCTAssertEqual(saved.pixels[0], radians, accuracy: 1e-5, display.rawValue)
            XCTAssertEqual(saved.provenance[ScalarResultMap.acomAngleEncodingKey], ScalarResultMap.dpcAngleRadiansEncoding, display.rawValue)
        }
        state.acomSession.display = .score
        state.applyACOMDisplay()
        XCTAssertNil(try XCTUnwrap(state.resultPresentation.product).provenance[ScalarResultMap.acomAngleEncodingKey], "a score has no angle")
    }

    /// A session written by 5.5.0 or before holds parts of a turn and no mark; one written since is not multiplied a second time.
    /// Mutation: only the DPC angle translated - red.
    func testASavedMapOfPartsOfATurnIsReadAsRadians() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("acom-angles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("session.h5")
        let radiansMark = [ScalarResultMap.acomAngleEncodingKey: ScalarResultMap.dpcAngleRadiansEncoding]
        let maps: [(kind: String, stored: Float, provenance: [String: String], read: Float)] = [
            ("acom_full_in_plane", 0.25, [:], .pi / 2), ("acom_preview_phi1", 0.5, [:], .pi), ("acom_region_phi2", 0.75, [:], 1.5 * .pi),
            ("acom_full_Phi", 0.5, [:], .pi / 2), ("acom_full_phi1", 0.5, radiansMark, 0.5), ("acom_full_cubic_fz_angle", 0.5, [:], 0.5),
        ]
        for map in maps {
            try BraggVectorEMDWriter.mergeResultMap(
                ScalarResultMap(width: 2, height: 1, pixels: [map.stored, 0], kind: map.kind, displayName: map.kind, valueUnits: "rad",
                                provenance: map.provenance),
                vectors: nil, qWidth: 4, qHeight: 4, calibration: PixelCalibration(), to: url)
        }
        for map in maps {
            let id = BraggVectorEMDWriter.resultNodeName(forKind: map.kind)
            let read = try XCTUnwrap(try BraggVectorEMDWriter.loadResultMap(id: id, from: url), map.kind)
            XCTAssertEqual(read.pixels[0], map.read, accuracy: 1e-5, map.kind)
            let listed = try XCTUnwrap(try BraggVectorEMDWriter.loadInventory(from: url).results.first { $0.id == id }, map.kind)
            XCTAssertEqual(listed.provenance[ScalarResultMap.acomAngleEncodingKey], read.provenance[ScalarResultMap.acomAngleEncodingKey], map.kind)
        }
    }

    /// An encoding this app does not know is refused, as the DPC angle's is, and another program's unit is left alone.
    func testAnUnknownEncodingIsRefused() throws {
        let key = ScalarResultMap.acomAngleEncodingKey
        XCTAssertThrowsError(try BraggVectorEMDWriter.angleReadState(kind: "acom_full_phi1", valueUnits: "rad", provenance: [key: "degrees"]))
        XCTAssertNil(try BraggVectorEMDWriter.angleReadState(kind: "acom_full_phi1", valueUnits: "deg", provenance: [:]).radiansPerStored)
    }
}
