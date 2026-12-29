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
    private nonisolated static let crop = LoadSpecification(scanCrop: AxisCrop(yOffset: 0, xOffset: 0, height: 8, width: 8))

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
        Dictionary(uniqueKeysWithValues: try state.heldWorkingMaps().stored().map { ($0.kind, $0) })
    }

    /// Everything a map says about itself, without the run's time: the record and the header round it differently.
    private func words(_ map: StoredWorkingMap?) throws -> NSDictionary {
        var words = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(try XCTUnwrap(map).header.utf8)) as? [String: Any])
        var context = try XCTUnwrap(words["context"] as? [String: Any])
        var run = try XCTUnwrap(context["run"] as? [String: Any], "the map names its run")
        XCTAssertNotNil(run.removeValue(forKey: "recorded"))
        context["run"] = run
        words["context"] = context
        return words as NSDictionary
    }

    private func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), what)
    }

    /// Writes `maps` as the only maps of a fresh session file, with the record and the disks given.
    private func write(_ maps: [StoredWorkingMap], of state: AppState, disks: BraggVectors? = nil, record: Bool = false) throws {
        let d = try XCTUnwrap(state.descriptor)
        try? FileManager.default.removeItem(at: file)
        try BraggVectorEMDWriter.mergeSessionWork(
            vectors: disks, workingMaps: maps, qWidth: d.qx, qHeight: d.qy, calibration: state.sessionPixelCalibration(descriptor: d),
            to: file, loadSpecification: Self.crop, replayRecord: record ? state.replay.recordForSaving : nil,
            source: SessionSourceStamp(sourcePath: d.filePath, shape: d.shape))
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
        XCTAssertEqual(first.sessionInventory.workingMaps, [.strain, .orientation, .phase].map { KeptMap(kind: $0, view: Self.crop) })
        let before = try maps(of: first)
        XCTAssertEqual(before.count, 3)
        let modes: [AnalysisMode] = [.disks, .strain, .acom, .phaseMapping]
        XCTAssertEqual(modes.map(first.taskProductState), [.current, .current, .current, .current], "precondition: all current")

        let second = try await reopened(after: first)
        let after = try maps(of: second)
        for kind in StoredWorkingMap.Kind.allCases {
            XCTAssertEqual(after[kind]?.columns, before[kind]?.columns, "\(kind)")
            XCTAssertEqual(try words(after[kind]), try words(before[kind]), "\(kind)")
        }
        XCTAssertEqual(second.unsavedWork.notUsed, [:])
        XCTAssertEqual(modes.map(second.taskProductState), [.current, .current, .current, .current])
        XCTAssertEqual(second.unsavedResults, [], "what came from the file is saved")
        XCTAssertEqual(second.phaseMapping.phases.map(\.model.id), ["al_fcc", "si_diamond"])
        XCTAssertNotNil(second.phaseMapping.lastStructureRun, "the claims overlay and Match at This Position need the run itself")
        XCTAssertFalse(second.phaseMapping.isStale)
        XCTAssertEqual(second.acomSession.quality, .fast)
        XCTAssertEqual(second.acomSession.modelSelection, .library("al_fcc"))
        XCTAssertEqual(second.precipitateClassification.result == nil, first.precipitateClassification.result == nil)
        // Fit draws the predicted disks from the templates, which are made again beside the open.
        try await waitUntil("the templates are back") { second.acomSession.hasOrientationPlan }
        XCTAssertEqual(second.acomSession.orientationPlan?.count, second.acomSession.orientationMap?.templateCount)
        XCTAssertTrue(log(second, contains: "ready to work with"), "\(second.activityLog.messages.suffix(5))")

        // Saving the session that was just opened writes the same maps again.
        let again = await second.saveSession()
        XCTAssertTrue(again, second.statusText)
        let third = try await reopened(after: second)
        XCTAssertEqual(try maps(of: third).mapValues(\.columns), before.mapValues(\.columns))
        XCTAssertEqual(try maps(of: third).mapValues { try words($0) }, try before.mapValues { try words($0) })

        // A changed calibration reaches a restored map as it reaches one made in the window, in the sidebar and in the title line.
        third.showComputedProduct(.strain)
        XCTAssertNil(third.displayedResultOutOfDate)
        third.setManualOrigin(x: 30, y: 30)
        XCTAssertNotEqual(third.taskProductState(for: .strain), .current)
        XCTAssertEqual(third.displayedResultOutOfDate?.contains("origin calibration"), true, third.displayedStatusBadgeText ?? "no badge")
        third.showComputedProduct(.orientation)
        XCTAssertEqual(third.displayedResultOutOfDate?.contains("origin calibration"), true, third.displayedStatusBadgeText ?? "no badge")
        third.showPhaseResult(.phaseMap)
        XCTAssertEqual(third.displayedResultOutOfDate?.contains("origin calibration"), true, third.displayedStatusBadgeText ?? "no badge")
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

    /// A map made on one view is not drawn over another of the same size, and nothing saved from there replaces it: the file keeps one map
    /// of each analysis. Removing it there is possible, and then saving is. Mutations: the view not compared; `replacedMapRefusal` left
    /// out; the removal refused by the same rule.
    func testAMapOfAnotherViewStaysInTheFile() async throws {
        let first = try await opened()
        try await detected(first)
        try await strained(first)
        let saved = await first.saveSession()
        XCTAssertTrue(saved, first.statusText)
        let kept = try BraggVectorEMDWriter.loadWorkingMaps(from: file)
        let other = LoadSpecification(scanCrop: AxisCrop(yOffset: 4, xOffset: 4, height: 8, width: 8))
        let second = try await reopened(after: first, other)
        XCTAssertNil(second.strain.map)
        XCTAssertTrue(log(second, contains: "strain map is not used: it was made on another view"), "\(second.activityLog.messages.suffix(5))")
        XCTAssertEqual(second.sessionInventory.workingMaps, [KeptMap(kind: .strain, view: Self.crop)])

        XCTAssertFalse(second.maySaveSession)
        let replaced = await second.saveSession()
        XCTAssertFalse(replaced)
        XCTAssertEqual(second.errorMessage?.contains("“Strain map”, made on another view"), true, second.errorMessage ?? "nothing said")
        XCTAssertEqual(try BraggVectorEMDWriter.loadWorkingMaps(from: file), kept)

        second.errorMessage = nil
        let removed = await second.removeKeptMap(.strain)
        XCTAssertTrue(removed, second.statusText)
        XCTAssertEqual(second.sessionInventory.workingMaps, [])
        XCTAssertTrue(second.maySaveSession)
    }

    /// A map whose run the session's record does not hold is used only with the origin, the ellipse and the disks it was made with.
    /// Mutation: `checkWorkingMap` not asked - a strain map measured about another centre, or from other disks, reads as current.
    func testAMapWithoutItsRunNeedsItsOwnCalibrationAndDisks() async throws {
        let first = try await opened()
        try await detected(first)
        try await strained(first)
        let held = first.heldWorkingMaps(), disks = try XCTUnwrap(held.disks)
        guard case .strain(let map, var header)? = held.maps.first else { return XCTFail("\(held.kinds)") }
        header.context.run = nil
        func stored(_ made: BraggVectors) throws -> StoredWorkingMap {
            try WorkingMapCodec.Source.strain(map, header).stored(view: Self.crop, disks: .init(made))
        }
        try write([stored(disks)], of: first, disks: disks, record: true)
        let same = try await reopened(after: first)
        XCTAssertNotNil(same.strain.map, "\(same.activityLog.messages.suffix(5))")

        var moved = disks.peaks
        moved[0][0].x += 0.5
        try write([stored(disks)], of: first, disks: BraggVectors(scanWidth: disks.scanWidth, scanHeight: disks.scanHeight, peaks: moved,
                                                                  detectionProvenance: disks.detectionProvenance),
                  record: true)
        let others = try await reopened(after: same)
        XCTAssertNil(others.strain.map)
        XCTAssertEqual(others.unsavedWork.notUsed, [.strain: "it was made from other disks than the ones here. Run it again"])
        XCTAssertTrue(log(others, contains: "it was made from other disks"), "\(others.activityLog.messages.suffix(5))")

        header.context.madeFrom.calibration?.originX += 1
        try write([stored(disks)], of: first, disks: disks, record: true)
        let elsewhere = try await reopened(after: others)
        XCTAssertNil(elsewhere.strain.map)
        XCTAssertEqual(elsewhere.unsavedWork.notUsed, [.strain: "the origin or the ellipse is not the one it was made with. Run it again"])
    }

    /// Save Calibration to Session writes another centre beside a kept map, and a save of new disks writes those: the map comes back and
    /// reads out of date, as it did in the window it was made in. Mutation: what the file holds now compared with what made the map alone.
    func testAKeptMapOutlivesLaterSavesOfTheCalibrationAndTheDisks() async throws {
        let first = try await opened()
        try await detected(first)
        try await strained(first)
        let saved = await first.saveSession()
        XCTAssertTrue(saved, first.statusText)
        first.setManualOrigin(x: 30, y: 30)
        first.saveCalibrationToSessionSidecar()
        try await waitUntil("the calibration is saved") { !first.isBusy }
        XCTAssertNil(first.errorMessage)
        let second = try await reopened(after: first)
        XCTAssertEqual(second.unsavedWork.notUsed, [:])
        XCTAssertNotNil(second.strain.map, "\(second.activityLog.messages.suffix(5))")
        XCTAssertNotEqual(second.taskProductState(for: .strain), .current)

        // New disks, and no map in the window that the save could carry.
        second.strain.clear()
        let disks = try XCTUnwrap(second.resultPresentation.braggVectors)
        var moved = disks.peaks
        moved[0][0].x += 0.5
        second.resultPresentation.setBraggVectors(BraggVectors(scanWidth: disks.scanWidth, scanHeight: disks.scanHeight, peaks: moved,
                                                               detectionProvenance: disks.detectionProvenance))
        XCTAssertEqual(second.heldWorkingMaps().kinds, [])
        let again = await second.saveSession()
        XCTAssertTrue(again, second.statusText)
        let third = try await reopened(after: second)
        XCTAssertEqual(third.unsavedWork.notUsed, [:])
        XCTAssertNotNil(third.strain.map, "\(third.activityLog.messages.suffix(5))")
    }

    /// Reopen at Full Extent puts the record of before back after the open has restored the whole file's maps: they keep their run, so the
    /// window goes on saying whether they are current. Mutations: the runs not credited again, and the map is no longer part of the recipe;
    /// the objects made from the phase map forgotten among them.
    func testAMapThatComesBackWithTheWholeFileKeepsItsRun() async throws {
        let first = try await opened(.fullExtent)
        try await detected(first)
        try await strained(first)
        first.phaseMapping.add(try XCTUnwrap(CrystalModelLibrary.model(id: "al_fcc")))
        first.phaseMapping.add(try XCTUnwrap(CrystalModelLibrary.model(id: "si_diamond")))
        first.navigation.analysisMode = .phaseMapping
        let phases = await first.runPhaseMapping()
        XCTAssertEqual(phases, .published, first.statusText)
        let saved = await first.saveSession()
        XCTAssertTrue(saved, first.statusText)
        let kinds = ["strain", "phase_mapping", "precipitate_objects"]
        let runs = kinds.map { first.lineageProducer(ofKind: $0)?.id }
        XCTAssertFalse(runs.contains(nil), "precondition: each was made by a recorded run. \(runs)")
        let part = try await reopened(after: first)
        XCTAssertNil(part.strain.map, "precondition: the map is the whole file's")
        await part.promoteToFullExtent(runReestablishingAnalysis: false)
        XCTAssertTrue(part.loadedView.isFullExtent, part.statusText)
        XCTAssertNotNil(part.strain.map, "\(part.activityLog.messages.suffix(5))")
        XCTAssertNotNil(part.phaseMapping.map, "\(part.activityLog.messages.suffix(5))")
        XCTAssertEqual(kinds.map { part.lineageProducer(ofKind: $0)?.id }, runs)
    }

    /// A record counts its steps from s1 again for a dataset opened without its session, so a step of the map's name can be another run.
    /// Mutation: the run recognised by its name alone - the map of the old run comes back as the new run's.
    func testAnotherRunOfTheSameNameIsNotTheMaps() async throws {
        let first = try await opened()
        try await detected(first)
        try await strained(first)
        let held = first.heldWorkingMaps(), disks = try XCTUnwrap(held.disks)
        guard case .strain(let map, var header)? = held.maps.first else { return XCTFail("\(held.kinds)") }
        header.context.madeFrom.calibration?.originX += 1   // made elsewhere: only its own run in the record lets it in
        func stored() throws -> StoredWorkingMap {
            try WorkingMapCodec.Source.strain(map, header).stored(view: Self.crop, disks: .init(disks))
        }
        try write([stored()], of: first, disks: disks, record: true)
        let its = try await reopened(after: first)
        XCTAssertNotNil(its.strain.map, "precondition: the record holds the run. \(its.activityLog.messages.suffix(5))")

        header.context.run?.recorded += 60
        try write([stored()], of: first, disks: disks, record: true)
        let another = try await reopened(after: its)
        XCTAssertNil(another.strain.map)
        XCTAssertEqual(another.unsavedWork.notUsed.keys.map(\.self), [.strain])
    }

    /// The origin fitted at every position and the ellipse come back from the file as the same numbers, or no map would ever fit them.
    /// Mutation: either written in another precision.
    func testTheCalibrationAMapIsComparedWithSurvivesTheFile() async throws {
        let first = try await opened()
        try await detected(first)
        let d = try XCTUnwrap(first.descriptor), n = d.rx * d.ry
        let x = (0..<n).map { Float(d.qx) / 2 + Float($0) / 7 / Float(n) }, y = (0..<n).map { Float(d.qy) / 2 - Float($0) / 11 / Float(n) }
        first.calibrationSession.calibration.origin = OriginMaps(width: d.rx, height: d.ry, measuredX: x, measuredY: y, fittedX: x, fittedY: y)
        first.calibrationSession.calibration.originProvenance = .fitted
        first.calibrationSession.calibration.ellipseA = 1.0123456789
        first.calibrationSession.calibration.ellipseB = 0.98765432101
        first.calibrationSession.calibration.ellipseTheta = 0.1234567891
        try await strained(first)
        let made = try XCTUnwrap(first.strain.calibrationStamp)
        XCTAssertNotNil(made.originMaps)
        XCTAssertEqual(made.ellipse.count, 3)
        let saved = await first.saveSession()
        XCTAssertTrue(saved, first.statusText)
        let second = try await reopened(after: first)
        XCTAssertNotNil(second.strain.map, "\(second.activityLog.messages.suffix(5))")
        XCTAssertEqual(second.calibrationStamp(for: d), made)
    }

    // MARK: Taking one out, and trials

    /// Mutations: the removal leaving the window's map counted as saved; every map removed; the record still calling the run kept.
    func testARemovedMapIsGoneFromTheFileAndCountsAsUnsaved() async throws {
        let state = try await opened()
        try await detected(state)
        try await strained(state)
        await state.saveSession()
        func keptSteps() -> [String] { state.replay.lineage.nodes.filter { $0.kind == "strain" }.compactMap(\.product) }
        XCTAssertEqual(state.sessionInventory.workingMaps.map(\.kind), [.strain])
        XCTAssertEqual(keptSteps().count, 1)
        await state.removeKeptMap(.strain)
        XCTAssertEqual(state.sessionInventory.workingMaps, [], state.statusText)
        XCTAssertEqual(keptSteps(), [], "no step says any more that its map is in the file")
        XCTAssertNotNil(state.strain.map)
        XCTAssertEqual(state.unsavedResults, [.strain])
        XCTAssertTrue(state.sessionInventory.hasBraggVectors)
    }

    /// The map of a region is a trial: it does not count as unsaved, and the kept map of the whole scan stays in the file.
    /// Mutation: the region not asked in `WorkingMapCodec.source`.
    func testATrialOfARegionDoesNotReplaceTheKeptMap() async throws {
        let state = try await opened()
        let run = try WorkingMapCodecTests.structureRun()
        var record = PhaseMappingProduct.RunRecord(
            phaseSignature: "", reference: PhaseReferenceSettings(), matching: PhaseVectorSettings(), libraryEntryCount: 0,
            matrixEntryIndex: -1, matrixInPlaneDegrees: .nan, worstChanceMatchPercent: 0, invAngstromPerPixel: 0.02, qScaleIsPhysical: true,
            peakCount: 5, calibration: .init(calibration: Calibration(), referenceOrigin: (32, 32)), orientationSource: .structures)
        state.phaseMapping.publish(run.map, ranWith: record, structureRun: run, setup: state.phaseMappingSetupRecord)
        state.unsavedWork.landed(.phase)
        XCTAssertEqual(state.unsavedResults, [.phase])
        let whole = await state.saveSession()
        XCTAssertTrue(whole, state.statusText)
        let kept = try BraggVectorEMDWriter.loadWorkingMaps(from: file)
        XCTAssertEqual(kept.count, 1)

        record.region = PhaseMapRegion(x: 0, y: 0, width: 1, height: 1)
        state.phaseMapping.publish(run.map, ranWith: record, structureRun: run, setup: state.phaseMappingSetupRecord)
        state.unsavedWork.landed(.phase)   // the whole scan's, before the trial took its place
        XCTAssertEqual(state.unsavedResults, [])
        XCTAssertEqual(state.heldWorkingMaps().kinds, [])
        let again = await state.saveSession()
        XCTAssertTrue(again, state.statusText)
        XCTAssertEqual(try BraggVectorEMDWriter.loadWorkingMaps(from: file), kept)
        XCTAssertTrue(log(state, contains: "Not in the session file: the phase map of a region"), "\(state.activityLog.messages.suffix(5))")
    }

    /// A preview takes the place of a map of the whole scan in the window. The Output says so when no file holds that map, and only then.
    /// Mutations: nothing said; said of a map that is saved.
    func testATrialSaysWhichUnsavedMapItReplaces() async throws {
        let state = try await opened()
        try await detected(state)
        state.acomSession.modelSelection = .library("al_fcc")
        state.acomSession.quality = .fast
        state.acomSession.backend = .cpu
        state.navigation.analysisMode = .acom
        func run(_ scope: ACOMRunScope) async {
            state.acomSession.scope = scope
            let outcome = await state.runACOM()
            XCTAssertEqual(outcome, .published, state.statusText)
        }
        let line = "takes the place of the orientation map of the whole scan"
        await run(.fullScan)
        let saved = await state.saveSession()
        XCTAssertTrue(saved, state.statusText)
        await run(.preview)
        XCTAssertFalse(log(state, contains: line), "the file has it")
        await run(.fullScan)
        await run(.preview)
        XCTAssertTrue(log(state, contains: line), "\(state.activityLog.messages.suffix(5))")
    }

    /// Results and the sidebar say which kept map is not in its room, and why. Mutation: the reason dropped.
    func testAKeptMapSaysWhyItIsNotUsed() {
        let map = KeptMap(kind: .strain, view: Self.crop)
        XCTAssertEqual(KeptMapWording(map, loaded: Self.crop).title, "Strain map")
        XCTAssertFalse(KeptMapWording(map, loaded: Self.crop).needsSaying)
        let refused = KeptMapWording(map, loaded: Self.crop, notUsed: "its column exx is damaged")
        XCTAssertEqual(refused.title, "Strain map, not used")
        XCTAssertEqual(refused.help, "The session file keeps this strain map, but its column exx is damaged.")
        XCTAssertTrue(refused.needsSaying)
        let elsewhere = KeptMapWording(map, loaded: .fullExtent, notUsed: "it was made on another view of the file")
        XCTAssertEqual(elsewhere.title, "Strain map, other view")
        XCTAssertTrue(elsewhere.needsSaying)
    }
}
