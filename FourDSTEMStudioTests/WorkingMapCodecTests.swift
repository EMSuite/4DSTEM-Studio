//
//  WorkingMapCodecTests.swift
//  #576: what a stored strain, orientation or phase map means. The stored forms are pinned as text and numbers, because a session has
//  to be read by every later version as it was written: a failure of a "pinned" test is a change of the file format. No two columns or
//  settings of one map hold the same values, so that none can trade places with another unseen.
//

import XCTest
import simd
import DiffractoCore
import DiffractoOrientation
import DSTEMCore
import DSTEMSession
@testable import FourDSTEMStudio

@MainActor
final class WorkingMapCodecTests: XCTestCase {

    private static let view = LoadSpecification(scanCrop: AxisCrop(yOffset: 1, xOffset: 2, height: 1, width: 2), detectorBin: 2)
    private static let recorded = Date(timeIntervalSinceReferenceDate: 788_918_400.25)
    private static let run = WorkingMapCodec.Run(step: "run-7", recorded: recorded)

    /// The run a map belongs to, and the disks and calibration it was made from, as every header holds them.
    private static let context = #"""
        {"run": {"step": "run-7", "recorded": 788918400.25},
         "madeFrom": {"disks": {"positions": 2, "disks": 17, "digest": 11345678901234567891},
                      "calibration": {"originX": 63.5, "originY": 62.25, "ellipse": [1.01, 0.99, 0.25],
                                      "originMaps": {"width": 2, "height": 3, "count": 6, "digest": 12345678901234567890}}}}
        """#

    private func expectContext(_ context: WorkingMapCodec.Context, line: UInt = #line) throws {
        XCTAssertEqual(context.run, Self.run, line: line)
        let stamp = try XCTUnwrap(context.madeFrom.calibration, line: line)
        XCTAssertEqual([stamp.originX, stamp.originY], [63.5, 62.25], line: line)
        XCTAssertEqual(stamp.ellipse, [1.01, 0.99, 0.25], line: line)
        let maps = try XCTUnwrap(stamp.originMaps, line: line)
        XCTAssertEqual([maps.width, maps.height, maps.count], [2, 3, 6], line: line)
        XCTAssertEqual(maps.digest, 12_345_678_901_234_567_890, line: line)
        let disks = try XCTUnwrap(context.madeFrom.disks, line: line)
        XCTAssertEqual([disks.positions, disks.disks], [2, 17], line: line)
        XCTAssertEqual(disks.digest, 11_345_678_901_234_567_891, line: line)
    }

    /// Written again as it was read.
    private func written(_ source: WorkingMapCodec.Source, _ context: WorkingMapCodec.Context) throws -> StoredWorkingMap {
        try source.stored(view: Self.view, disks: context.madeFrom.disks)
    }

    private func object(_ json: String) throws -> NSDictionary {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary)
    }

    /// Written as read: the same names, types and keys, none more and none less.
    private func expectSame(_ again: StoredWorkingMap, _ stored: StoredWorkingMap, line: UInt = #line) throws {
        XCTAssertEqual(again.columns, stored.columns, line: line)
        XCTAssertEqual([again.width, again.height], [stored.width, stored.height], line: line)
        XCTAssertEqual(again.kind, stored.kind, line: line)
        XCTAssertEqual(again.view, stored.view, line: line)
        XCTAssertEqual(try object(again.header), try object(stored.header), line: line)
    }

    private func refusal(_ body: () throws -> Void, line: UInt = #line) -> String? {
        do { try body(); return nil } catch let refusal as WorkingMapCodec.Refusal { return refusal.reason } catch {
            XCTFail("\(error)", line: line)
            return nil
        }
    }

    // MARK: Whether a map is used

    /// A map is used with the disks and the calibration it was made from, and, while the record holds its run, with the others its own
    /// file holds. Mutations: either of the two not compared; the file's accepted without the run; a calibration that is not the file's
    /// accepted with it.
    func testAMapIsUsedOnlyWithWhatItWasMadeFrom() throws {
        func disks(_ x: Float) -> WorkingMapCodec.DisksStamp {
            .init(BraggVectors(scanWidth: 1, scanHeight: 1, peaks: [[BraggPeak(x: x, y: 2, intensity: 3)]]))
        }
        func calibration(_ x: Float) -> PhaseMappingProduct.CalibrationStamp { .init(calibration: Calibration(), referenceOrigin: (x, 8)) }
        var context = WorkingMapCodec.Context(run: Self.run, calibration: calibration(8))
        context.madeFrom.disks = disks(1)
        func refusal(_ d: Float?, _ c: Float, recorded: Bool, filesCalibration: Bool = true) -> String? {
            WorkingMapCodec.refusal(context, now: .init(disks: d.map(disks), calibration: calibration(c)), runIsRecorded: recorded,
                                    windowHoldsTheFilesCalibration: filesCalibration)?.reason
        }
        XCTAssertNil(refusal(1, 8, recorded: false))
        XCTAssertNil(refusal(nil, 8, recorded: false), "a window without disks contradicts nothing")
        let otherDisks = "it was made from other disks than the ones here. Run it again"
        let otherCentre = "the origin or the ellipse is not the one it was made with. Run it again"
        XCTAssertEqual(refusal(2, 8, recorded: false), otherDisks)
        XCTAssertEqual(refusal(1, 9, recorded: false), otherCentre)
        XCTAssertNil(refusal(2, 9, recorded: true), "what a later save wrote: the record says the map is out of date")
        XCTAssertEqual(refusal(2, 9, recorded: true, filesCalibration: false), otherCentre)
        XCTAssertNil(refusal(1, 8, recorded: false, filesCalibration: false), "its own calibration, wherever the window has it from")
        // A map that was older than the window's disks when it was saved: which disks made it is not known.
        context.madeFrom.disks = nil
        XCTAssertNil(refusal(2, 9, recorded: true))
        XCTAssertEqual(refusal(2, 8, recorded: false), otherDisks)
    }

    /// Mutations: the intensity, the order or the position boundaries left out of the digest.
    func testTheDisksStampTellsDisksApart() {
        func stamp(_ peaks: [[BraggPeak]]) -> WorkingMapCodec.DisksStamp { .init(BraggVectors(scanWidth: 2, scanHeight: 1, peaks: peaks)) }
        let a = BraggPeak(x: 1, y: 2, intensity: 3), b = BraggPeak(x: 4, y: 5, intensity: 6), weak = BraggPeak(x: 1, y: 2, intensity: 2)
        let one = stamp([[a, b], []])
        XCTAssertEqual(one, stamp([[a, b], []]))
        XCTAssertEqual([one.positions, one.disks], [2, 2])
        for other in [[[a], [b]], [[b, a], []], [[weak, b], []], [[], [a, b]]] { XCTAssertNotEqual(one, stamp(other)) }
    }

    /// Two steps of the same name are told apart by their time. Mutation: the name alone compared.
    func testARunIsRecognisedByItsTimeToo() {
        func node(_ id: String, _ date: Date) -> SessionLineage.Node {
            .init(id: id, kind: "strain", inputs: [], frame: nil, parameters: [:], recorded: date, source: "live")
        }
        XCTAssertTrue(Self.run.isRecorded(as: node("run-7", Self.recorded.addingTimeInterval(0.0004))))
        XCTAssertFalse(Self.run.isRecorded(as: node("run-7", Self.recorded.addingTimeInterval(1))))
        XCTAssertFalse(Self.run.isRecorded(as: node("run-8", Self.recorded)))
    }

    // MARK: Strain

    private static let strain = StoredWorkingMap(kind: .strain, view: view, width: 2, height: 1, header: #"""
        {"context": \#(context), "reference": {"g1x": 12, "g1y": 0.5, "g2x": -0.25, "g2y": 11.5}, "referencePositionCount": 4,
         "indexedFraction": 0.75, "inputBasis": {"g1x": 13, "g1y": 0.625, "g2x": -0.375, "g2y": 10.5},
         "diagnostics": {"automaticBasis": false, "referenceMaskApplied": true, "basisObservationCount": 21, "basisSupportCount": 20,
                         "basisSupportFraction": 0.5, "basisResidualPixels": 0.125, "basisConditionNumber": 1.5,
                         "indexingTolerancePixels": 2.5, "localResidualMedianPixels": 0.0625, "referenceCandidateCount": 9,
                         "referenceRejectedCount": 3, "refusedLocalFitCount": 1, "firstLocalFitRefusal": "too few disks"},
         "originProvenance": {"origin_reference": "fit"}, "computedWithoutEllipse": true, "qualityReasons": ["The origin is weak."]}
        """#, columns: [
            "exx": .float32([0.01, .nan]), "eyy": .float32([-0.02, .nan]), "exy": .float32([0.003, .nan]), "theta": .float32([0.0004, .nan]),
            "indexed": .uint8([1, 0]), "g1x": .float32([12.5, 0]), "g1y": .float32([0.75, 0]), "g2x": .float32([-0.5, 0]),
            "g2y": .float32([11.25, 0]), "residual_px": .float32([0.375, .nan]),
        ])

    /// Mutations: two columns or two header fields swapped in writer and reader; the basis of a manual run left out.
    func testTheStoredStrainMapIsPinned() throws {
        let (map, header) = try WorkingMapCodec.strain(from: Self.strain)
        try expectContext(header.context)
        XCTAssertEqual([map.exx[0], map.eyy[0], map.exy[0], map.theta[0]], [0.01, -0.02, 0.003, 0.0004])
        XCTAssertTrue([map.exx[1], map.eyy[1], map.exy[1], map.theta[1], map.localResidualPixels[1]].allSatisfy(\.isNaN))
        XCTAssertEqual(map.mask, [true, false])
        XCTAssertEqual([map.localG1x[0], map.localG1y[0], map.localG2x[0], map.localG2y[0], map.localResidualPixels[0]],
                       [12.5, 0.75, -0.5, 11.25, 0.375])
        XCTAssertEqual([map.refG1.x, map.refG1.y, map.refG2.x, map.refG2.y], [12, 0.5, -0.25, 11.5])
        XCTAssertEqual(map.referencePositionCount, 4)
        XCTAssertEqual(map.indexedFraction, 0.75)
        XCTAssertEqual(map.diagnostics, StrainFitDiagnostics(
            automaticBasis: false, referenceMaskApplied: true, basisObservationCount: 21, basisSupportCount: 20, basisSupportFraction: 0.5,
            basisResidualPixels: 0.125, basisConditionNumber: 1.5, indexingTolerancePixels: 2.5, localResidualMedianPixels: 0.0625,
            referenceCandidateCount: 9, referenceRejectedCount: 3, refusedLocalFitCount: 1, firstLocalFitRefusal: "too few disks"))

        // Into the window's owner, and out of it for the next save.
        let product = StrainProduct()
        WorkingMapCodec.restore(map, header, into: product)
        XCTAssertEqual(product.basisMode, .manual)
        XCTAssertEqual(product.referenceMode, .selectedRegion)
        XCTAssertEqual([product.g1X, product.g1Y, product.g2X, product.g2Y], [13, 0.625, -0.375, 10.5], "the run's own vectors")
        XCTAssertTrue(product.computedWithoutEllipse)
        XCTAssertEqual(product.qualityReasons, ["The origin is weak."])
        XCTAssertEqual(product.originProvenance, ["origin_reference": "fit"])
        let again = try XCTUnwrap(WorkingMapCodec.source(of: product, run: Self.run))
        try expectSame(written(again, header.context), Self.strain)
    }

    /// A header without the fields a later version might add, and one whose map does not fit it. Mutation: a short column filled in.
    func testADamagedStrainMapIsRefusedByTheColumnsName() {
        func with(_ change: (inout [String: StoredWorkingMap.Column]) -> Void) -> String? {
            var columns = Self.strain.columns
            change(&columns)
            let stored = StoredWorkingMap(kind: .strain, view: Self.view, width: 2, height: 1, header: Self.strain.header, columns: columns)
            return refusal { _ = try WorkingMapCodec.strain(from: stored) }
        }
        XCTAssertNil(with { _ in })
        XCTAssertNil(with { $0["added_later"] = .int32([1]) }, "a column this version does not know does no harm")
        XCTAssertEqual(with { $0["exy"] = nil }, "its column exy is damaged")
        XCTAssertEqual(with { $0["theta"] = .float32([0]) }, "its column theta is damaged")
        XCTAssertEqual(with { $0["g2x"] = .float64([0, 0]) }, "its column g2x is damaged")
        let foreign = StoredWorkingMap(kind: .strain, view: Self.view, width: 2, height: 1, header: "{}", columns: Self.strain.columns)
        XCTAssertEqual(refusal { _ = try WorkingMapCodec.strain(from: foreign) }, "its header cannot be read")
    }

    // MARK: Orientation

    static func orientation(templates: Int = 200, backend: String = "Accelerate CPU", settings: String? = nil,
                            template: [Int32] = [17, -1]) -> StoredWorkingMap {
        let recorded = settings ?? #"""
            {"material": "si_diamond", "scale_inv_angstrom_per_pixel": "0.0125", "matching_backend": "Accelerate CPU", "scope": "fullScan",
             "quality": "best", "refines_in_plane": "true"}
            """#
        return StoredWorkingMap(kind: .orientation, view: view, width: 2, height: 1, header: #"""
            {"context": \#(context), "matchingBackend": "\#(backend)", "symmetry": "cubic", "templateCount": \#(templates),
             "matchedPositionCount": 1, "settings": \#(recorded), "reliabilityThreshold": 0.375,
             "semantics": {"materialModelID": "si_diamond", "materialDescription": "Silicon (diamond)", "invAngstromPerPixel": 0.0125,
                           "scaleProvenance": "measured_in_app", "materialProvenance": {"material": "si"},
                           "originProvenance": {"origin_reference": "fit"}, "qualityReasons": ["Few disks."]}}
            """#, columns: [
                "template": .int32(template), "euler": .float32([0.5, 0.25, 0.125, 0, 0, 0]), "in_plane_angle": .float32([0.0625, 0]),
                "score": .float32([0.875, 0]), "second_score": .float32([0.75, 0]), "phase_id": .int32([3, 0]),
                "symmetry_disorientation": .float32([0.03125, 0]), "mirrored": .uint8([1, 0]),
            ])
    }

    /// Mutations: two columns swapped; the Euler angles in another order; the run's quality or refinement left at the controls' own.
    func testTheStoredOrientationMapIsPinned() throws {
        let stored = Self.orientation()
        let (map, header) = try WorkingMapCodec.orientation(from: stored)
        try expectContext(header.context)
        XCTAssertEqual(map.matchingBackend, .cpu)
        XCTAssertEqual(map.symmetry, .cubic)
        XCTAssertEqual(map.templateCount, 200)
        let first = map.results[0]
        XCTAssertEqual(first.templateIndex, 17)
        XCTAssertEqual([first.euler.phi1, first.euler.Phi, first.euler.phi2], [0.5, 0.25, 0.125])
        XCTAssertEqual([first.inPlaneAngle, first.score, first.secondScore, first.symmetryDisorientationRad], [0.0625, 0.875, 0.75, 0.03125])
        XCTAssertEqual(first.phaseID, 3)
        XCTAssertTrue(first.mirrored)
        XCTAssertEqual(map.results[1].templateIndex, -1)

        let session = ACOMSession()
        var dropped = 0
        session.onResultInvalidated = { dropped += 1 }
        let note = try WorkingMapCodec.restore(map, header, into: session, held: []) { _, _ in XCTFail("a built-in phase is not held") }
        XCTAssertNil(note)
        XCTAssertEqual(session.modelSelection, .library("si_diamond"))
        XCTAssertEqual(session.quality, .best)
        XCTAssertTrue(session.refinesInPlaneAngle)
        XCTAssertEqual(session.scope, .fullScan)
        XCTAssertEqual(session.lastRunScope, .fullScan)
        XCTAssertEqual(session.lastMatchedPositionCount, 1)
        XCTAssertEqual(session.reliabilityThreshold, 0.375)
        XCTAssertTrue(session.hasOrientationMap)
        let semantics = try XCTUnwrap(session.lastRunSemantics)
        XCTAssertEqual(semantics.scale.provenance, .measuredInApp)
        XCTAssertEqual(semantics.scale.invAngstromPerPixel, 0.0125)
        XCTAssertEqual(semantics.qualityReasons, ["Few disks."])

        let silicon = try XCTUnwrap(CrystalModelLibrary.model(id: "si_diamond"))
        let again = try XCTUnwrap(WorkingMapCodec.source(of: session, model: silicon, run: Self.run))
        try expectSame(written(again, header.context), stored)
    }

    /// Mutations: the template range not checked (a read-out indexes the template list with it); an unknown setting ignored.
    func testAnOrientationMapThisVersionCannotReadIsRefused() throws {
        XCTAssertEqual(refusal { _ = try WorkingMapCodec.orientation(from: Self.orientation(template: [200, -1])) }, "its column template is damaged")
        XCTAssertEqual(refusal { _ = try WorkingMapCodec.orientation(from: Self.orientation(template: [-2, 0])) }, "its column template is damaged")
        XCTAssertEqual(refusal { _ = try WorkingMapCodec.orientation(from: Self.orientation(backend: "Quantum")) },
                       "it was made with a setting this version does not know")
        let (map, header) = try WorkingMapCodec.orientation(from: Self.orientation(settings: #"{"quality": "perfect"}"#))
        let session = ACOMSession()
        XCTAssertEqual(refusal { _ = try WorkingMapCodec.restore(map, header, into: session, held: []) { _, _ in } },
                       "it was made with a setting this version does not know")
        XCTAssertNil(session.orientationMap, "nothing of a refused map is left behind")
    }

    /// A preview and a region are trials and do not replace the kept map. Mutation: the scope not asked.
    func testAPreviewIsNotKept() throws {
        let (map, header) = try WorkingMapCodec.orientation(from: Self.orientation())
        let session = ACOMSession(), silicon = try XCTUnwrap(CrystalModelLibrary.model(id: "si_diamond"))
        _ = try WorkingMapCodec.restore(map, header, into: session, held: []) { _, _ in }
        for scope in ACOMRunScope.allCases {
            session.lastRunScope = scope
            let source = WorkingMapCodec.source(of: session, model: silicon, run: nil)
            XCTAssertEqual(source != nil, scope == .fullScan, "\(scope)")
        }
    }

    /// The map of an imported phase brings its CIF text; without a model that rebuilds, the map is still there and says what is missing,
    /// and the next save writes it as it was. Mutations: the model refusal thrown, which loses the map; the map left out of that save.
    func testAnOrientationMapWhosePhaseIsGoneIsKeptAndSaysSo() throws {
        let (map, saved) = try WorkingMapCodec.orientation(from: Self.orientation())
        var header = saved, phase = try setup(.structures).slots[1]
        (phase.modelID, phase.displayName, phase.fingerprint) = ("imported_gone", "θ-Al2Cu", "00")
        header.importedPhase = phase
        let session = ACOMSession()
        let note = try WorkingMapCodec.restore(map, header, into: session, held: []) { _, _ in XCTFail("nothing to hold") }
        XCTAssertEqual(note?.contains("θ-Al2Cu"), true)
        XCTAssertEqual(session.orientationMap?.results.first?.templateIndex, 17)
        let again = try XCTUnwrap(WorkingMapCodec.source(of: session, model: nil, run: Self.run))
        try expectSame(written(again, header.context), written(.orientation(map, header), header.context))
        session.resetForDataset(rx: 2, ry: 1)
        XCTAssertNil(session.restoredHeader, "the next dataset's map is not written with it")
    }

    // MARK: Phases, typed zone axes

    private func slots() throws -> [PhaseMappingSlot] {
        [PhaseMappingSlot(model: try XCTUnwrap(CrystalModelLibrary.model(id: "al_fcc")), isMatrix: true, u: 0, v: 0, w: 1),
         PhaseMappingSlot(model: try XCTUnwrap(CrystalModelLibrary.model(id: "si_diamond")), isMatrix: false, u: 0, v: 1, w: 1)]
    }

    private func setup(_ source: PhaseOrientationSource) throws -> PhaseSetupRecord {
        PhaseSetupRecord(phases: try slots(), reference: PhaseReferenceSettings(), matching: PhaseVectorSettings(), cifSources: [:],
                         orientationSource: source)
    }

    private func phaseHeader(_ source: PhaseOrientationSource, angle: String = "12.5", run: String = "") throws -> String {
        #"""
        {"context": \#(Self.context), "setup": \#(try XCTUnwrap(try setup(source).jsonString)),
         "run": {"phaseSignature": "Al|Si", "libraryEntryCount": 40, "matrixEntryIndex": 4, "matrixInPlaneDegrees": \#(angle),
                 "worstChanceMatchPercent": 3.5, "invAngstromPerPixel": 0.0125, "qScaleIsPhysical": true, "peakCount": 321,
                 "libraryKMaxInvAngstrom": 0.875, "learnedRelationships": ["Si: [001] along [011]"], "excitationSlabs": ["Si 0.04"],
                 "matrixDistortion": "0.3 %"}\#(run)}
        """#
    }

    /// Mutations: two columns swapped; a phase index past the list let through; the reach of the library read from the settings.
    func testTheStoredPhaseMapIsPinned() throws {
        let columns: [String: StoredWorkingMap.Column] = [
            "verdict": .uint8([0, 1, 2, 3]), "phase": .int32([0, 1, -1, -1]), "entry": .int32([4, 39, -1, -1]),
            "score": .float32([0.5, 0.25, .infinity, 0]), "matched": .int32([1, 12, 3, 0]), "surviving": .int32([2, 14, 5, 0]),
            "removed": .int32([9, 8, 7, 0]), "runner_up_phase": .int32([-1, 0, 1, -1]), "runner_up_score": .float32([.infinity, 0.375, 0.625, 0]),
        ]
        func stored(_ changed: [String: StoredWorkingMap.Column] = [:]) throws -> StoredWorkingMap {
            StoredWorkingMap(kind: .phase, view: Self.view, width: 2, height: 2, header: try phaseHeader(.typedZones),
                             columns: columns.merging(changed) { _, new in new })
        }
        func map(_ stored: StoredWorkingMap) throws -> PhaseMap {
            try WorkingMapCodec.typedPhaseMap(from: stored, header: WorkingMapCodec.phaseHeader(from: stored), phaseNames: ["Al", "Si"],
                                              matrixPhaseIndex: 0)
        }
        let header = try WorkingMapCodec.phaseHeader(from: stored())
        try expectContext(header.context)
        let read = try map(stored())
        XCTAssertEqual(read.results.map(\.verdict), [.matrix, .indexed, .notIndexed, .noData])
        XCTAssertEqual(read.results.map(\.phaseIndex), [0, 1, -1, -1])
        XCTAssertEqual(read.results.map(\.entryIndex), [4, 39, -1, -1])
        XCTAssertEqual(read.results.map(\.score), [0.5, 0.25, .infinity, 0])
        XCTAssertEqual(read.results.map(\.matchedCount), [1, 12, 3, 0])
        XCTAssertEqual(read.results.map(\.survivingCount), [2, 14, 5, 0])
        XCTAssertEqual(read.results.map(\.removedCount), [9, 8, 7, 0])
        XCTAssertEqual(read.results.map(\.runnerUpPhaseIndex), [-1, 0, 1, -1])
        XCTAssertEqual(read.results.map(\.runnerUpScore), [.infinity, 0.375, 0.625, 0])
        XCTAssertEqual(read.matrixEntryIndex, 4)

        XCTAssertEqual(refusal { _ = try map(stored(["phase": .int32([0, 2, -1, -1])])) }, "its column phase is damaged")
        XCTAssertEqual(refusal { _ = try map(stored(["runner_up_phase": .int32([0, 0, 0, 2])])) }, "its column phase is damaged")
        XCTAssertEqual(refusal { _ = try map(stored(["entry": .int32([0, 40, -1, -1])])) }, "its column entry is damaged")
        XCTAssertEqual(refusal { _ = try map(stored(["verdict": .uint8([0, 1, 2, 4])])) }, "its column verdict is damaged")

        // Through the window's owner and back.
        let restored = try setup(.typedZones).restored(held: []).get()
        let record = try WorkingMapCodec.runRecord(from: header, reference: restored.reference, matching: restored.matching)
        XCTAssertEqual(record.libraryKMaxInvAngstrom, 0.875)
        XCTAssertEqual(record.matrixInPlaneDegrees, 12.5)
        XCTAssertEqual(record.orientationSource, .typedZones)
        let product = PhaseMappingProduct()
        product.phases = try slots()
        product.publish(read, ranWith: record, setup: header.setup)
        let again = try XCTUnwrap(WorkingMapCodec.source(of: product, run: Self.run))
        try expectSame(written(again, header.context), stored())

        // A trial of a region stays a picture.
        var trial = record
        trial.region = PhaseMapRegion(x: 0, y: 0, width: 1, height: 1)
        product.publish(read, ranWith: trial, setup: header.setup)
        XCTAssertNil(WorkingMapCodec.source(of: product, run: Self.run))
    }

    // MARK: Phases, orientations from the structures

    /// DiffractoKit's own form travels whole: every column of its snapshot, and its header inside the map's.
    /// Mutations: the kit's header left out; a column type mapped to another; the not-a-number angle of a structures run refused by JSON.
    func testARunFromTheStructuresComesBackAsTheRun() throws {
        let run = try Self.structureRun()
        let record = PhaseMappingProduct.RunRecord(
            phaseSignature: "Al|Si", reference: PhaseReferenceSettings(), matching: PhaseVectorSettings(), libraryEntryCount: 0,
            matrixEntryIndex: -1, matrixInPlaneDegrees: .nan, worstChanceMatchPercent: 0, invAngstromPerPixel: 0.02, qScaleIsPhysical: true,
            peakCount: 5, calibration: .init(calibration: Calibration(), referenceOrigin: (32, 31)), orientationSource: .structures)
        let product = PhaseMappingProduct()
        product.phases = try slots()
        product.publish(run.map, ranWith: record, structureRun: run, setup: try setup(.structures))
        let source = try XCTUnwrap(WorkingMapCodec.source(of: product, run: nil))
        let stored = try source.stored(view: .fullExtent)
        XCTAssertEqual(stored.columns.count, run.snapshot.columns.count)

        let header = try WorkingMapCodec.phaseHeader(from: stored)
        let kit = try XCTUnwrap(header.structureRun)
        let al = StructurePhase(name: "Al", crystal: try slots()[0].model.structure), si = try slots()[1].model.structure
        let back = try WorkingMapCodec.structureRun(from: stored, header: kit, matrix: al, candidates: [StructurePhase(name: "Si", crystal: si)])
        XCTAssertEqual(back.snapshot, run.snapshot)
        XCTAssertEqual(back.map.results.map(\.verdict), [.matrix, .indexed, .notIndexed, .noData])
        XCTAssertTrue(try WorkingMapCodec.runRecord(from: header, reference: record.reference, matching: record.matching)
            .matrixInPlaneDegrees.isNaN)

        // Another structure under the same name is not the run's.
        let germanium = try XCTUnwrap(CrystalModelLibrary.models.first { $0.id != "al_fcc" && $0.id != "si_diamond" })
        XCTAssertNotNil(refusal {
            _ = try WorkingMapCodec.structureRun(from: stored, header: kit, matrix: al,
                                                 candidates: [StructurePhase(name: "Si", crystal: germanium.structure)])
        })
    }

    /// Four positions, one of each verdict, on aluminium with silicon as the candidate. Built from the snapshot of an empty scan: the
    /// matching is DiffractoKit's and tested there.
    static func structureRun() throws -> StructurePhaseMapping {
        let al = try XCTUnwrap(CrystalModelLibrary.model(id: "al_fcc")).structure
        let si = try XCTUnwrap(CrystalModelLibrary.model(id: "si_diamond")).structure
        let matrix = StructurePhase(name: "Al", crystal: al), candidate = StructurePhase(name: "Si", crystal: si)
        let empty = try XCTUnwrap(try PhaseVectorMatcher.mapFromStructures(
            scan: [[SIMD2<Double>]](repeating: [], count: 4), scanWidth: 2, scanHeight: 2, matrix: matrix, candidates: [candidate],
            settings: StructurePhaseMappingSettings(reachInvAngstrom: 0.6), originX: 32, originY: 31, invAngstromPerPixel: 0.02))
        var snapshot = empty.snapshot
        snapshot.columns["was_run"] = .uint8([1, 1, 1, 0])
        snapshot.columns["no_phase_reason"] = .uint8([1, 255, 2, 255])
        snapshot.columns["verdict.verdict"] = .uint8([0, 1, 2, 3])
        snapshot.columns["verdict.phase"] = .int32([-1, 0, -1, -1])
        snapshot.columns["verdict.score"] = .float64([0.01, 0.02, 0.03, 0.04])
        snapshot.columns["verdict.matched"] = .int32([0, 12, 1, 0])
        snapshot.columns["verdict.surviving"] = .int32([1, 13, 2, 0])
        snapshot.columns["verdict.orientation_present"] = .uint8([0, 1, 0, 0])
        snapshot.columns["verdict.orientation"] = .float64([1, 0, 0, 0, 1, 0, 0, 0, 1])
        return try StructurePhaseMapping(snapshot: snapshot, matrix: matrix, candidates: [candidate])
    }
}
