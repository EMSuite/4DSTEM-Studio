//
//  PrecipitateObjectsLineageTests.swift
//  S12: the objects picture redrawn at a new minimum size is a run of its own
//  in the lineage. The minimum size is a parameter of the "precipitate_objects"
//  node; redrawing under the old node made the picture (and an export of it)
//  name a run whose recorded setting it did not use.
//

import XCTest
import DSTEMCore
import DSTEMSession
import DiffractoOrientation
@testable import FourDSTEMStudio

@MainActor
final class PrecipitateObjectsLineageTests: XCTestCase {

    /// An 8 x 8 map: matrix everywhere but a 2 x 2 candidate block (4 px) and a
    /// 1-px candidate, so the minimum size 1 -> 3 changes what is counted.
    private func classifiedState() async -> AppState {
        let state = AppState()
        state.addPhaseMappingSlot(CrystalModelLibrary.models[0])
        state.addPhaseMappingSlot(CrystalModelLibrary.models[1])
        var map = PhaseMap(width: 8, height: 8, matrixEntryIndex: 0,
                           phaseNames: state.phaseMapping.phases.map(\.model.displayName),
                           matrixPhaseIndex: 0)
        for i in map.results.indices { map.results[i].verdict = .matrix; map.results[i].phaseIndex = 0 }
        for i in [18, 19, 26, 27, 37] { map.results[i].verdict = .indexed; map.results[i].phaseIndex = 1 }
        state.phaseMapping.publish(map, ranWith: PhaseMappingProduct.RunRecord(
            phaseSignature: state.phaseMapping.phaseSignature,
            reference: state.phaseMapping.reference, matching: state.phaseMapping.matching,
            libraryEntryCount: 10, matrixEntryIndex: 0, matrixInPlaneDegrees: 0,
            worstChanceMatchPercent: 1, invAngstromPerPixel: 0.01,
            qScaleIsPhysical: true, peakCount: 10,
            calibration: PhaseMappingProduct.CalibrationStamp(calibration: Calibration(), referenceOrigin: (0, 0))))
        await state.publishPrecipitateClassificationFromPhaseMap()
        return state
    }

    private func activeObjectsNode(_ state: AppState) -> SessionLineage.Node? {
        state.replay.lineage.activeNodes().first { $0.kind == "precipitate_objects" }
    }

    /// Mutation: drop the `recordObjectsRunIfMinimumSizeChanged()` call from
    /// `publishPrecipitateObjectsProduct` -> the node keeps "1" and every
    /// assertion after the redraw goes red (the pre-S12 state); compare the
    /// recorded value with `String(report.minimumAreaPx)` inverted -> the
    /// unchanged-size half goes red (a redraw at the same size must not
    /// record a run).
    func testARedrawAtANewMinimumSizeIsRecordedAsItsOwnRun() async throws {
        let state = await classifiedState()
        let first = try XCTUnwrap(activeObjectsNode(state))
        XCTAssertEqual(first.parameters["minimum_object_area_px"], "1", "the run's own setting")
        state.publishPrecipitateObjectsProduct()
        XCTAssertEqual(state.displayedProduct?.provenance["lineage_step"], first.id)
        let nodesBefore = state.replay.lineage.nodes.count

        // A redraw at the SAME size records nothing new.
        state.publishPrecipitateObjectsProduct()
        XCTAssertEqual(state.replay.lineage.nodes.count, nodesBefore)
        XCTAssertEqual(activeObjectsNode(state)?.parameters["minimum_object_area_px"], "1")

        // A new minimum size: the run that drew the picture says so.
        state.precipitateClassification.minimumObjectAreaPx = 3
        state.refreshPrecipitateObjectsProductIfShown()
        let second = try XCTUnwrap(activeObjectsNode(state))
        XCTAssertEqual(second.parameters["minimum_object_area_px"], "3", "the node records what drew the picture")
        XCTAssertEqual(state.displayedProduct?.provenance["minimum_object_area_px"], "3")
        XCTAssertEqual(state.displayedProduct?.provenance["lineage_step"], second.id,
                       "the picture names the run that drew it")
        XCTAssertEqual(state.replay.producedStep["precipitate_objects"], second.id)
    }

    /// The same, when the earlier run is no longer replaceable in place (an
    /// export consumed it): the redraw is a NEW node, and the old one keeps
    /// the size the exported file was drawn at. Mutations: as above (no record
    /// at all -> the new-node assertions go red).
    func testARedrawAfterAnExportKeepsTheExportedRunAsItWas() async throws {
        let state = await classifiedState()
        state.publishPrecipitateObjectsProduct()
        let first = try XCTUnwrap(activeObjectsNode(state))
        state.recordExportRun(format: "png", fileName: "objects.png", productKind: "precipitate_objects",
                              productStep: first.id)
        XCTAssertTrue(state.replay.lineage.hasChildren(first.id), "precondition: the export consumed the run")

        state.precipitateClassification.minimumObjectAreaPx = 3
        state.refreshPrecipitateObjectsProductIfShown()
        let second = try XCTUnwrap(activeObjectsNode(state))
        XCTAssertNotEqual(second.id, first.id, "a new run, not the exported one rewritten")
        XCTAssertEqual(state.replay.lineage.node(id: first.id)?.parameters["minimum_object_area_px"], "1")
        XCTAssertEqual(second.parameters["minimum_object_area_px"], "3")
        XCTAssertEqual(state.displayedProduct?.provenance["lineage_step"], second.id)
    }

    // MARK: - #625: a changed setting while the phase map is off the active path

    /// The objects counted from a recorded map (d1 -> p1 -> objects), then the disks detected again: the window still shows map and
    /// objects, out of date.
    private func stateWithItsMapOffThePath() async throws -> (AppState, objects: SessionLineage.Node) {
        let state = await classifiedState()
        state.recordReplayStep(kind: "disk_detection", parameters: ["corr_power": "1"], replaying: false)
        state.recordLineageRun(kind: "phase_mapping", parameters: ["phases": "Al|Mg5Si6"])
        await state.publishPrecipitateClassificationFromPhaseMap()
        state.publishPrecipitateObjectsProduct()
        let objects = try XCTUnwrap(activeObjectsNode(state))
        XCTAssertEqual(objects.inputs?.map(\.role), ["phases"], "precondition: counted from the recorded map")
        state.recordReplayStep(kind: "disk_detection", parameters: ["corr_power": "0.8"], replaying: false)
        XCTAssertNil(activeObjectsNode(state), "precondition: map and objects left the path")
        return (state, objects)
    }

    /// Mutation: ask only whether a run made the objects, as before - each setting then records a run with no input, "made from
    /// nothing" in the record's own words.
    func testNoChangedSettingRecordsARunWithoutItsPhaseMap() async throws {
        let changes: [(String, (AppState) -> Void)] = [
            ("thickness", { $0.setPrecipitateThickness(ThicknessEntry(nanometres: 80, sigmaNanometres: 5, source: "CBED fringes")) }),
            ("variants", { $0.setPrecipitateVariantSettings(VariantSettings()) }),
            ("minimum size", { $0.precipitateClassification.minimumObjectAreaPx = 3; $0.refreshPrecipitateObjectsProductIfShown() }),
        ]
        for (name, change) in changes {
            let (state, objects) = try await stateWithItsMapOffThePath()
            let before = state.replay.lineage.nodes
            change(state)
            XCTAssertEqual(state.replay.lineage.nodes, before, "\(name): nothing is recorded")
            state.publishPrecipitateObjectsProduct()
            XCTAssertNotEqual(state.displayedProduct?.provenance["lineage_step"], objects.id,
                              "\(name): the picture does not name a run with other settings")
            XCTAssertNil(state.displayedProduct?.provenance["lineage_step"], name)
        }
    }

    /// With another map's run on the path (a rewind), the run would have named a map these objects were not counted from.
    func testAChangedSettingAfterARewindDoesNotNameTheOtherMap() async throws {
        let state = await classifiedState()
        state.recordReplayStep(kind: "disk_detection", parameters: ["corr_power": "1"], replaying: false)
        let older = try XCTUnwrap(state.recordLineageRun(kind: "phase_mapping", parameters: ["phases": "Al|Mg5Si6"]))
        await state.publishPrecipitateClassificationFromPhaseMap()
        let olderObjects = try XCTUnwrap(activeObjectsNode(state)?.id)
        state.recordReplayStep(kind: "disk_detection", parameters: ["corr_power": "0.8"], replaying: false)
        state.recordLineageRun(kind: "phase_mapping", parameters: ["phases": "Al|Mg5Si6"])
        await state.publishPrecipitateClassificationFromPhaseMap()
        state.replay.apply(try state.replay.lineage.rewindPlan(to: olderObjects).get())
        XCTAssertEqual(state.replay.lineage.activeNodes().first { $0.kind == "phase_mapping" }?.id, older, "precondition")
        XCTAssertEqual(activeObjectsNode(state)?.id, olderObjects, "precondition")
        let before = state.replay.lineage.nodes
        state.setPrecipitateThickness(ThicknessEntry(nanometres: 80, sigmaNanometres: 5, source: "CBED fringes"))
        XCTAssertEqual(state.replay.lineage.nodes, before)

        // Nor do a save and an export. Mutation: fall back to the active run of the kind, as before - both name the older map's objects.
        state.publishPrecipitateObjectsProduct()
        XCTAssertNil(state.markLineageProductSaved(productKind: "precipitate_objects"))
        let export = try XCTUnwrap(state.recordExportRun(format: "png", fileName: "objects.png", productKind: "precipitate_objects"))
        XCTAssertNil(state.replay.lineage.node(id: export)?.inputs?.first { $0.role == "product" })
    }

    /// The rewind brings the objects' own run back, without the thickness typed meanwhile. Mutation: ask for the map alone - a save
    /// and an export name a run whose record lacks the thickness.
    func testAfterARewindTheObjectsNameNoRunWithOtherSettings() async throws {
        let (state, objects) = try await stateWithItsMapOffThePath()
        state.setPrecipitateThickness(ThicknessEntry(nanometres: 80, sigmaNanometres: 5, source: "CBED fringes"))
        state.replay.apply(try state.replay.lineage.rewindPlan(to: objects.id).get())
        XCTAssertEqual(activeObjectsNode(state)?.id, objects.id, "precondition")
        XCTAssertNil(state.markLineageProductSaved(productKind: "precipitate_objects"))
        let export = try XCTUnwrap(state.recordExportRun(format: "png", fileName: "objects.png", productKind: "precipitate_objects"))
        XCTAssertNil(state.replay.lineage.node(id: export)?.inputs?.first { $0.role == "product" })
        // Cleared again, the objects are that run's.
        state.setPrecipitateThickness(nil)
        XCTAssertNotNil(state.markLineageProductSaved(productKind: "precipitate_objects"))
    }

    /// The map on the path, as in every ordinary session: a changed setting is recorded and names it.
    func testAChangedSettingOnThePathNamesItsPhaseMap() async throws {
        let state = await classifiedState()
        let map = try XCTUnwrap(state.recordLineageRun(kind: "phase_mapping", parameters: ["phases": "Al|Mg5Si6"]))
        await state.publishPrecipitateClassificationFromPhaseMap()
        state.setPrecipitateThickness(ThicknessEntry(nanometres: 80, sigmaNanometres: 5, source: "CBED fringes"))
        let node = try XCTUnwrap(activeObjectsNode(state))
        XCTAssertEqual(node.parameters["thickness_nm"], "80.0")
        XCTAssertEqual(node.inputs, [SessionLineage.Input(step: map, role: "phases")])
    }

    /// #128: a reopened session carries the phase-mapping run in its lineage (and the map's picture), but this window holds no
    /// map and often no phases, and the Phases section said nothing about it. The note names what the run was made with and what
    /// to do; with a map in hand, or no run, there is none. Mutation: `savedPhaseMappingRunNote` returning nil always - red.
    func testAReopenedSessionsPhaseRunIsNamedInThePhasesSection() async throws {
        let reopened = AppState()
        XCTAssertNil(reopened.savedPhaseMappingRunNote, "no run, no note")
        reopened.recordLineageRun(kind: "phase_mapping", parameters: ["phases": "Al|Mg5Si6|Mg5Si6", "matrix_phase": "Al"])
        let note = try XCTUnwrap(reopened.savedPhaseMappingRunNote)
        XCTAssertTrue(note.contains("Al (matrix)") && note.contains("Mg5Si6"), note)
        XCTAssertTrue(note.hasSuffix("add them again and run Map Phases to work with it."), note)
        reopened.addPhaseMappingSlot(CrystalModelLibrary.models[0])
        let withPhases = try XCTUnwrap(reopened.savedPhaseMappingRunNote)
        XCTAssertTrue(withPhases.hasSuffix("run Map Phases to work with it.") && !withPhases.contains("add them again"), withPhases)

        // Only the first phase of the matrix's name is the matrix; a run that names no phases says nothing.
        let twice = try XCTUnwrap(PhaseMappingProduct.savedRunNote(parameters: ["phases": "Al|Al", "matrix_phase": "Al"], hasPhases: false))
        XCTAssertEqual(twice.components(separatedBy: "(matrix)").count, 2, twice)
        XCTAssertNil(PhaseMappingProduct.savedRunNote(parameters: ["matrix_phase": "Al"], hasPhases: false))

        // A window that holds the map needs no note.
        let live = await classifiedState()
        XCTAssertNotNil(live.phaseMapping.map)
        XCTAssertNil(live.savedPhaseMappingRunNote)
    }
}
