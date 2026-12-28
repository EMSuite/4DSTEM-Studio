//
//  SessionWorkingMapsTests.swift
//  #576 through the real window: analyses run on the demo scan, Save Session, the dataset opened again in another window. The maps are
//  there to work with, as current as they were, and a session from before this opens as it did. Each test names its mutation.
//

import XCTest
import DiffractoOrientation
import DSTEMCore
import DSTEMSession
@testable import FourDSTEMStudio

@MainActor
final class SessionWorkingMapsTests: XCTestCase {

    private var folder: URL!
    private var locator: SessionSidecarLocator!
    private var file: URL { folder.appendingPathComponent("demo.mac4dstem.h5") }
    private static let crop = LoadSpecification(scanCrop: AxisCrop(yOffset: 0, xOffset: 0, height: 8, width: 8))

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SessionWorkingMaps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "mac4dstem.tests.\(UUID().uuidString)"
        locator = SessionSidecarLocator(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        locator.adopt(file, for: DemoFourDDataSource.descriptor)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func opened(_ specification: LoadSpecification = SessionWorkingMapsTests.crop) async throws -> AppState {
        let state = AppState(sessionSidecar: locator)
        state.recoveryRecord = nil
        await state.openDemoFixture(specification: specification)
        XCTAssertEqual(state.descriptor?.rx, specification.scanCrop?.width ?? 12, state.statusText)
        addTeardownBlock { @MainActor in OpenDatasetRegistry.withdraw(state) }
        return state
    }

    /// Detects the disks (the run the record and the staleness check read), then puts aluminium's {200} and {220} disks down <001> at
    /// every position, one position strained and one empty.
    private func detected(_ state: AppState) async throws {
        let d = try XCTUnwrap(state.descriptor)
        state.navigation.analysisMode = .disks
        let outcome = await state.runDiskDetection()
        XCTAssertEqual(outcome, .published, state.statusText)
        let found = try XCTUnwrap(state.resultPresentation.braggVectors)
        let origin = state.calibratedBraggVectors(found, descriptor: d).origin.point
        let r = Float(2 / 4.0495 / state.acomScaleSemantics.invAngstromPerPixel)
        func pattern(_ stretch: Float) -> [BraggPeak] {
            [BraggPeak(x: origin.x, y: origin.y, intensity: 10)] + [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)]
                .map { BraggPeak(x: origin.x + Float($0.0) * r * stretch, y: origin.y + Float($0.1) * r, intensity: 1) }
        }
        var peaks = [[BraggPeak]](repeating: pattern(1), count: d.rx * d.ry)
        peaks[9] = pattern(1.02)
        peaks[10] = []
        state.resultPresentation.setBraggVectors(BraggVectors(scanWidth: d.rx, scanHeight: d.ry, peaks: peaks,
                                                              detectionProvenance: found.detectionProvenance))
    }

    private func strained(_ state: AppState) async throws {
        state.navigation.analysisMode = .strain
        let outcome = await state.runStrainMapping()
        XCTAssertEqual(outcome, .published, state.statusText)
    }

    private func reopened(after state: AppState, _ specification: LoadSpecification = SessionWorkingMapsTests.crop) async throws -> AppState {
        OpenDatasetRegistry.withdraw(state)
        return try await opened(specification)
    }

    private func maps(of state: AppState) throws -> [StoredWorkingMap.Kind: StoredWorkingMap] {
        Dictionary(uniqueKeysWithValues: try state.heldWorkingMaps().map { ($0.kind, try $0.stored()) })
    }

    private func log(_ state: AppState, contains text: String) -> Bool { state.activityLog.messages.contains { $0.contains(text) } }

    // MARK: The whole way

    /// Strain, orientations and phases run, saved with one command and opened again: every number, the settings of each run, the phase
    /// list, the objects made from the phase map, and the same verdict on whether each map is current.
    /// Mutations: `restoreWorkingMaps` not called on open; the maps left out of Save Session; the restored map not credited to its run
    /// (it then reads "no longer part of the recipe").
    func testASavedSessionOpensWithItsMapsToWorkWith() async throws {
        let first = try await opened()
        XCTAssertEqual(first.unsavedResults, [])
        try await detected(first)
        try await strained(first)
        first.acomSession.modelSelection = .library("al_fcc")
        first.acomSession.quality = .fast
        first.acomSession.backend = .cpu
        first.acomSession.scope = .fullScan
        first.navigation.analysisMode = .acom
        let orientations = await first.runACOM()
        XCTAssertEqual(orientations, .published, first.statusText)
        first.phaseMapping.add(try XCTUnwrap(CrystalModelLibrary.model(id: "al_fcc")))
        first.phaseMapping.add(try XCTUnwrap(CrystalModelLibrary.model(id: "si_diamond")))
        first.navigation.analysisMode = .phaseMapping
        let phases = await first.runPhaseMapping()
        XCTAssertEqual(phases, .published, first.statusText)
        XCTAssertEqual(first.unsavedResults, [.disks, .strain, .orientation, .phase])

        let saved = await first.saveSession()
        XCTAssertTrue(saved, first.statusText)
        XCTAssertEqual(first.unsavedResults, [])
        XCTAssertEqual(first.sessionInventory.workingMaps, [.strain, .orientation, .phase])
        let before = try maps(of: first)
        XCTAssertEqual(before.count, 3)
        let modes: [AnalysisMode] = [.disks, .strain, .acom, .phaseMapping]
        XCTAssertEqual(modes.map(first.taskProductState), [.current, .current, .current, .current], "precondition: all current")

        let second = try await reopened(after: first)
        let after = try maps(of: second)
        for kind in StoredWorkingMap.Kind.allCases {
            XCTAssertEqual(after[kind]?.columns, before[kind]?.columns, "\(kind)")
        }
        XCTAssertEqual(modes.map(second.taskProductState), [.current, .current, .current, .current])
        XCTAssertEqual(second.unsavedResults, [], "what came from the file is saved")
        XCTAssertEqual(second.phaseMapping.phases.map(\.model.id), ["al_fcc", "si_diamond"])
        XCTAssertNotNil(second.phaseMapping.lastStructureRun, "the claims overlay and Match at This Position need the run itself")
        XCTAssertFalse(second.phaseMapping.isStale)
        XCTAssertEqual(second.acomSession.quality, .fast)
        XCTAssertEqual(second.acomSession.modelSelection, .library("al_fcc"))
        XCTAssertEqual(second.precipitateClassification.result == nil, first.precipitateClassification.result == nil)
        XCTAssertTrue(log(second, contains: "ready to work with"), "\(second.activityLog.messages.suffix(5))")

        // Saving the session that was just opened writes the same maps again.
        let again = await second.saveSession()
        XCTAssertTrue(again, second.statusText)
        let third = try await reopened(after: second)
        XCTAssertEqual(try maps(of: third).mapValues(\.columns), before.mapValues(\.columns))

        // A changed calibration reaches a restored map as it reaches one made in the window.
        third.setManualOrigin(x: 30, y: 30)
        XCTAssertNotEqual(third.taskProductState(for: .strain), .current)
    }

    // MARK: When there is nothing, or nothing that fits

    /// A session saved before this holds disks and no maps. It opens with its disks, says nothing about maps and offers nothing to save.
    /// Mutation: the missing group read as an error.
    func testASessionFromBeforeOpensAsItDid() async throws {
        let first = try await opened()
        try await detected(first)
        let d = try XCTUnwrap(first.descriptor)
        try BraggVectorEMDWriter.mergeSessionWork(
            vectors: first.resultPresentation.braggVectors, workingMaps: [], qWidth: d.qx, qHeight: d.qy, calibration: PixelCalibration(),
            to: file, loadSpecification: Self.crop, replayRecord: first.replay.recordForSaving,
            source: SessionSourceStamp(sourcePath: d.filePath, shape: d.shape))
        let second = try await reopened(after: first)
        XCTAssertNotNil(second.resultPresentation.braggVectors, second.statusText)
        XCTAssertNil(second.strain.map)
        XCTAssertEqual(second.unsavedResults, [])
        XCTAssertFalse(log(second, contains: "is not used"), "\(second.activityLog.messages)")
        XCTAssertNil(second.errorMessage)
    }

    /// A map made on one view is not drawn over another of the same size, and a save from there leaves it in the file.
    /// Mutations: the view not compared; the unused map dropped by the next save.
    func testAMapOfAnotherViewStaysInTheFile() async throws {
        let first = try await opened()
        try await detected(first)
        try await strained(first)
        let saved = await first.saveSession()
        XCTAssertTrue(saved, first.statusText)
        let other = LoadSpecification(scanCrop: AxisCrop(yOffset: 4, xOffset: 4, height: 8, width: 8))
        let second = try await reopened(after: first, other)
        XCTAssertNil(second.strain.map)
        XCTAssertTrue(log(second, contains: "strain map is not used: it was made on another view"), "\(second.activityLog.messages.suffix(5))")
        await second.saveSession()
        let third = try await reopened(after: second)
        XCTAssertEqual(try maps(of: third)[.strain]?.columns, try maps(of: first)[.strain]?.columns)
    }

    /// A map whose run the session's record does not hold is used only under the origin and ellipse it was made with.
    /// Mutation: `calibrationRefusal` not asked - a strain map measured about another centre reads as current.
    func testAMapWithoutItsRunNeedsItsOwnCalibration() async throws {
        let first = try await opened()
        try await detected(first)
        try await strained(first)
        let d = try XCTUnwrap(first.descriptor)
        let source = try XCTUnwrap(first.heldWorkingMaps().first)
        guard case .strain(let map, var header) = source else { return XCTFail("\(source.kind)") }
        header.context.lineageStep = nil
        func write(_ header: WorkingMapCodec.StrainHeader) throws {
            try? FileManager.default.removeItem(at: file)
            try BraggVectorEMDWriter.mergeSessionWork(
                vectors: nil, workingMaps: [WorkingMapCodec.Source.strain(map, header).stored()], qWidth: d.qx, qHeight: d.qy,
                calibration: first.sessionPixelCalibration(descriptor: d), to: file, loadSpecification: Self.crop,
                source: SessionSourceStamp(sourcePath: d.filePath, shape: d.shape))
        }
        try write(header)
        let same = try await reopened(after: first)
        XCTAssertNotNil(same.strain.map, "\(same.activityLog.messages.suffix(5))")

        header.context.calibration?.originX += 1
        try write(header)
        let moved = try await reopened(after: same)
        XCTAssertNil(moved.strain.map)
        XCTAssertTrue(log(moved, contains: "the origin or the ellipse is not the one it was made with"), "\(moved.activityLog.messages.suffix(5))")
    }

    // MARK: Taking one out, and trials

    /// Mutations: the removal leaving the window's map counted as saved; every map removed.
    func testARemovedMapIsGoneFromTheFileAndCountsAsUnsaved() async throws {
        let state = try await opened()
        try await detected(state)
        try await strained(state)
        await state.saveSession()
        XCTAssertEqual(state.sessionInventory.workingMaps, [.strain])
        await state.removeKeptMap(.strain)
        XCTAssertEqual(state.sessionInventory.workingMaps, [], state.statusText)
        XCTAssertNotNil(state.strain.map)
        XCTAssertEqual(state.unsavedResults, [.strain])
        XCTAssertTrue(state.sessionInventory.hasBraggVectors)
    }

    /// The map of a region is a trial: it does not count as unsaved, and the kept map of the whole scan stays in the file.
    /// Mutation: the region not asked in `WorkingMapCodec.source`.
    func testATrialOfARegionDoesNotReplaceTheKeptMap() async throws {
        let state = try await opened()
        let run = try WorkingMapCodecTests.structureRun()
        let record = PhaseMappingProduct.RunRecord(
            phaseSignature: "", reference: PhaseReferenceSettings(), matching: PhaseVectorSettings(), libraryEntryCount: 0,
            matrixEntryIndex: -1, matrixInPlaneDegrees: .nan, worstChanceMatchPercent: 0, invAngstromPerPixel: 0.02, qScaleIsPhysical: true,
            peakCount: 5, calibration: .init(calibration: Calibration(), referenceOrigin: (32, 32)), orientationSource: .structures,
            region: PhaseMapRegion(x: 0, y: 0, width: 1, height: 1))
        state.phaseMapping.publish(run.map, ranWith: record, structureRun: run, setup: state.phaseMappingSetupRecord)
        state.unsavedWork.landed(.phase)   // the whole scan's, before the trial took its place
        XCTAssertEqual(state.unsavedResults, [])
        XCTAssertTrue(state.heldWorkingMaps().isEmpty)
        let saved = await state.saveSession()
        XCTAssertTrue(saved, state.statusText)
        XCTAssertEqual(state.sessionInventory.workingMaps, [])
        XCTAssertTrue(log(state, contains: "Not in the session file: the phase map of a region"), "\(state.activityLog.messages.suffix(5))")
    }
}
