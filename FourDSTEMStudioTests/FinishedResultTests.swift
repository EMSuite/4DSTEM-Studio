//
//  FinishedResultTests.swift
//  The list of finished results: one entry per run, its state by the run's own calibration, the same answer before a save and
//  after a reopen, and its small picture. Each test names the mutation it catches.
//

import XCTest
import DSTEMCore
import DSTEMSession
import ShellMetal
@testable import FourDSTEMStudio

@MainActor
final class FinishedResultTests: XCTestCase {

    private typealias List = FinishedResultList
    private typealias Change = FinishedResult.Change

    private func date(_ seconds: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(seconds)) }

    private func record(_ kind: String, _ parameters: [String: String] = [:], at seconds: Int,
                        in lineage: inout SessionLineage) -> String {
        lineage.recordRun(kind: kind, parameters: parameters, frame: SessionLineage.Frame(), at: date(seconds))
    }

    private func picture(_ kind: String, step: String?, id: String? = nil, pixelSize: Double? = nil, units: String? = nil,
                         _ provenance: [String: String] = [:]) -> SessionResultDescriptor {
        var provenance = provenance
        provenance["lineage_step"] = step
        return SessionResultDescriptor(
            id: id ?? "result_\(kind)", kind: kind, displayName: kind, valueUnits: "", width: 2, height: 2,
            storage: .scalarFloat32, pixelSizeRow: pixelSize, pixelSizeColumn: pixelSize, pixelUnits: units, provenance: provenance)
    }

    /// Groups, an origin, an ellipse, a Q scale, disks, strain, orientation and phases, in turn.
    private struct Session {
        var lineage = SessionLineage()
        var groups = "", strain = "", orientation = "", phases = ""
    }

    private func session() -> Session {
        var s = Session()
        s.groups = record("diffraction_groups", at: 1, in: &s.lineage)
        _ = record("calibration_origin", ["method": "fit"], at: 2, in: &s.lineage)
        _ = record("calibration_ellipse", ["a_px": "10"], at: 3, in: &s.lineage)
        _ = record("disk_detection", at: 4, in: &s.lineage)
        _ = record("calibration_q", ["q_pixel_size": "0.01"], at: 5, in: &s.lineage)
        s.strain = record("strain", at: 6, in: &s.lineage)
        s.orientation = record("acom", at: 7, in: &s.lineage)
        s.phases = record("phase_mapping", at: 8, in: &s.lineage)
        return s
    }

    private func held(_ s: Session) -> [List.Held] {
        [.init(mode: .diffractionGroups, caption: "", extent: .wholeScan, step: s.groups),
         .init(mode: .strain, caption: "", extent: .wholeScan, step: s.strain),
         .init(mode: .acom, caption: "", extent: .wholeScan, step: s.orientation),
         .init(mode: .phaseMapping, caption: "", extent: .wholeScan, step: s.phases)]
    }

    private func saved(_ s: Session) -> [SessionResultDescriptor] {
        [picture("diffraction_groups", step: s.groups), picture("strain_exx", step: s.strain),
         picture("acom_full_ipf_z", step: s.orientation), picture("phase_map", step: s.phases)]
    }

    private func results(held: [List.Held] = [], saved: [SessionResultDescriptor] = [], _ lineage: SessionLineage,
                         _ inForce: List.InForce = .init()) -> [FinishedResult] {
        List.results(held: held, saved: saved, lineage: lineage, inForce: inForce)
    }

    // MARK: What is one result

    /// The plan's check. Mutation: disks listed as a result, or oldest first - red.
    func testFourRunsAreFourCurrentResultsNewestFirst() {
        let s = session()
        let list = results(held: held(s), s.lineage)
        XCTAssertEqual(list.map(\.mode), [.phaseMapping, .acom, .strain, .diffractionGroups])
        XCTAssertEqual(list.map(\.title), ["Phase map", "Orientation", "Strain", "Diffraction groups"])
        XCTAssertTrue(list.allSatisfy { $0.isCurrent && $0.isRecorded && $0.isHeld && $0.stateSentence == nil })
        XCTAssertEqual(Set(list.map(\.id)).count, 4)
    }

    /// Mutation: a saved picture of the held map listed beside it - red.
    func testPicturesOfOneRunJoinItsResult() {
        let s = session()
        let pictures = saved(s) + [picture("strain_eyy", step: s.strain)]
        let list = results(held: held(s), saved: pictures, s.lineage)
        XCTAssertEqual(list.count, 4)
        XCTAssertEqual(list.first { $0.mode == .strain }?.savedPictures.map(\.descriptor.kind), ["strain_exx", "strain_eyy"])
    }

    /// An earlier strain run's saved picture beside the map in memory. Mutation: pictures joined by kind instead of run - red.
    func testASavedPictureOfAnotherRunIsItsOwnResult() {
        var s = session()
        s.lineage.markProduct(step: s.strain, as: "result_strain_exx")   // saved, so the next run is a new one
        let again = record("strain", ["reference_mode": "selected-region"], at: 9, in: &s.lineage)
        XCTAssertNotEqual(again, s.strain, "precondition: a saved run is not overwritten")
        let list = results(held: [.init(mode: .strain, caption: "", extent: .wholeScan, step: again)],
                           saved: [picture("strain_exx", step: s.strain)], s.lineage)
        XCTAssertEqual(list.map(\.step), [again, s.strain])
        XCTAssertEqual(list.map(\.changes), [[], [.notInRecipe]])
        XCTAssertEqual(list[1].stateSentence, "This run is not the one in the recipe now.")
    }

    /// Mutation: the objects' picture listed as a result of its own - red.
    func testPrecipitateObjectsJoinThePhaseMapTheyCameFrom() {
        var s = session()
        let objects = record("precipitate_objects", at: 9, in: &s.lineage)
        let list = results(saved: [picture("phase_map", step: s.phases), picture("precipitate_objects", step: objects)], s.lineage)
        XCTAssertEqual(list.map(\.step), [s.phases])
        XCTAssertEqual(list.first?.savedPictures.count, 2)
    }

    /// Mutation: a picture counted from another smallest size shown as the current one, or a typed thickness read as a new
    /// count - red.
    func testAPictureOfPrecipitatesCountedOtherwiseSaysSo() {
        func changes(_ now: [String: String]) -> [Change] {
            var s = session()
            let old = record("precipitate_objects", ["minimum_object_area_px": "4", "connectivity": "8"], at: 9, in: &s.lineage)
            s.lineage.markProduct(step: old, as: "result_precipitate_objects")
            XCTAssertNotEqual(record("precipitate_objects", now, at: 10, in: &s.lineage), old, "precondition")
            let list = results(saved: [picture("precipitate_objects", step: old)], s.lineage)
            XCTAssertEqual(list.map(\.step), [s.phases])
            return list[0].changes
        }
        XCTAssertEqual(changes(["minimum_object_area_px": "9", "connectivity": "8"]), [.pictureObjectSize])
        XCTAssertEqual(changes(["minimum_object_area_px": "4", "connectivity": "8", "thickness_nm": "50"]), [])
    }

    /// A phase map of part of the scan records no run: a picture saved of it is known by what it carries, and one of another
    /// region is not it. Mutation: joined by the task alone, or not at all - red.
    func testAMapOfPartOfTheScanKnowsItsPictures() {
        let own = ["scan_region": "a", "peaks_matched": "7"]
        let map = List.Held(mode: .phaseMapping, caption: "", extent: .region, step: nil, unrecordedProvenance: own)
        let list = results(held: [map], saved: [
            picture("phase_map", step: nil, own.merging(["display_domain": "scan"]) { a, _ in a }),
            picture("phase_match_distance", step: nil, ["scan_region": "b", "peaks_matched": "7"]),
        ], SessionLineage())
        XCTAssertEqual(list.map(\.isHeld), [true, false])
        XCTAssertEqual(list.map { $0.savedPictures.map(\.descriptor.kind) }, [["phase_map"], ["phase_match_distance"]])
    }

    /// Every picture a phase run or a grouping draws names that run. Mutation: a kind missing from the lineage's table - red.
    func testEveryPictureOfARunNamesTheSameKindOfRun() {
        for picture in [PhaseResultPicture.phaseMap, .distance, .orientation, .reliability] {
            XCTAssertEqual(SessionLineage.lineageKind(forProductKind: picture.productKind), "phase_mapping", picture.productKind)
        }
        XCTAssertEqual(SessionLineage.lineageKind(forProductKind: "diffraction_similarity"), "diffraction_groups")
    }

    /// A picture that names no run, a run of another kind, or an id an older record was given on opening: listed, with no
    /// claim about its state. Mutation: `lineage_step` trusted whatever it names - red.
    func testAPictureWithoutItsRunMakesNoClaim() {
        let s = session()
        let record = SessionReplayRecord(steps: [.init(kind: "strain", parameters: [:], recorded: date(1))])
        let old = SessionLineage.synthesized(from: record, frame: nil)
        let cases: [(SessionLineage, String?)] = [
            (s.lineage, nil), (s.lineage, s.orientation), (s.lineage, "s99"), (old, old.nodes[0].id)]
        for (lineage, step) in cases {
            let list = results(saved: [picture("strain_exx", step: step)], lineage)
            XCTAssertEqual(list.map(\.step), [nil], step ?? "no step")
            XCTAssertEqual(list.first?.changes, [])
            XCTAssertEqual(list.first?.isRecorded, false)
            XCTAssertNotNil(list.first?.stateSentence)
        }
    }

    /// Mutation: a preview listed as a whole map - red.
    func testATrialSaysSo() {
        let extents = ["acom_preview_ipf_z", "acom_region_ipf_z", "acom_full_ipf_z"].map {
            results(saved: [picture($0, step: nil)], SessionLineage())[0].extent
        }
        XCTAssertEqual(extents, [.preview, .region, .wholeScan])
        XCTAssertEqual(results(saved: [picture("phase_map", step: nil, ["scan_region": "1,1,2,2"])], SessionLineage())[0].extent, .region)
    }

    // MARK: The state

    /// The plan's check: a changed origin is said on what read it and not on the groups, and a saved picture gives the same
    /// answer as the map in memory did. Mutation: the state read from what is held - red.
    func testAChangedOriginIsSaidOnWhatReadItBeforeAndAfterAReopen() throws {
        var s = session()
        _ = record("calibration_origin", ["method": "manual"], at: 9, in: &s.lineage)
        let before = results(held: held(s), s.lineage)
        XCTAssertEqual(before.map(\.changes), [[.replaced(.origin)], [.replaced(.origin)], [.replaced(.origin)], []])
        XCTAssertEqual(before[2].stateSentence, "Computed before the origin changed. Run it again to bring it up to date.")

        let reopened = try JSONDecoder().decode(SessionLineage.self, from: JSONEncoder().encode(s.lineage))
        let after = results(saved: saved(s), reopened)
        XCTAssertEqual(after.map(\.changes), before.map(\.changes))
        XCTAssertEqual(after.map(\.id), before.map(\.id))
        XCTAssertEqual(after.map(\.stateSentence), before.map(\.stateSentence))
    }

    /// Cleared, and set where there was none; cleared where there was none is no change. Mutation: node ids compared alone - red.
    func testClearedAndAddedCalibrationsAreToldApart() {
        var lineage = SessionLineage()
        _ = record("calibration_origin", ["method": "fit"], at: 1, in: &lineage)
        _ = record("disk_detection", at: 2, in: &lineage)
        let step = record("acom", at: 3, in: &lineage)
        let acom = [List.Held(mode: .acom, caption: "", extent: .wholeScan, step: step)]
        _ = record("calibration_origin", ["method": "cleared"], at: 4, in: &lineage)
        _ = record("calibration_ellipse", ["source": "cleared"], at: 5, in: &lineage)
        XCTAssertEqual(results(held: acom, lineage)[0].changes, [.cleared(.origin)])
        _ = record("calibration_q", ["source": "manual"], at: 6, in: &lineage)
        XCTAssertEqual(results(held: acom, lineage)[0].stateSentence,
                       "Computed before the origin was cleared and the Q scale was set. Run it again to bring it up to date.")
    }

    /// Mutation: the run's peaks not looked at, so it only reads as another run - red.
    func testDetectingTheDisksAgainIsSaidOnTheMapsMadeFromThem() {
        var s = session()
        _ = record("disk_detection", ["max_peaks": "10"], at: 9, in: &s.lineage)
        XCTAssertEqual(results(held: held(s), s.lineage).map(\.changes),
                       [[.disksDetectedAgain], [.disksDetectedAgain], [.disksDetectedAgain], []])
    }

    /// A rewind puts older disks back: nobody detected anything again. Mutation: every off-path detection called a new one - red.
    func testARewindToOlderDisksDoesNotSayTheyWereDetectedAgain() throws {
        var lineage = SessionLineage()
        let first = record("disk_detection", ["max_peaks": "10"], at: 1, in: &lineage)
        _ = record("strain", at: 2, in: &lineage)
        _ = record("disk_detection", ["max_peaks": "20"], at: 3, in: &lineage)
        let step = record("strain", at: 4, in: &lineage)
        lineage.apply(try lineage.rewindPlan(to: first).get())
        XCTAssertFalse(lineage.activeNodes().contains { $0.id == step }, "precondition: the later strain is off the path")
        XCTAssertEqual(results(held: [.init(mode: .strain, caption: "", extent: .wholeScan, step: step)], lineage)[0].changes,
                       [.notInRecipe])
    }

    /// The Q scale is one of orientation's recorded settings too. Mutation: it is said twice, or an exploratory scale the
    /// lineage has no run of is lost - red.
    func testACalibrationAmongTheSettingsIsSaidOnce() {
        var s = session()
        func orientation(_ keys: [String]) -> [List.Held] {
            [.init(mode: .acom, caption: "", extent: .wholeScan, step: s.orientation, changedSettings: keys)]
        }
        XCTAssertEqual(results(held: orientation(["scale_inv_angstrom_per_pixel"]), s.lineage)[0].changes, [.replaced(.qScale)])
        _ = record("calibration_q", ["q_pixel_size": "0.02"], at: 9, in: &s.lineage)
        XCTAssertEqual(results(held: orientation(["quality", "scale_inv_angstrom_per_pixel", "scope"]), s.lineage)[0].changes,
                       [.replaced(.qScale), .settings])
    }

    /// Mutation: the check of a reconstruction's scan step, voltage and rotation not asked, or asked of every map - red.
    func testAReconstructionSaysWhenItsImagingConditionsChanged() {
        var lineage = SessionLineage()
        let step = record("parallax", at: 1, in: &lineage)
        var inForce = List.InForce()
        inForce.imagingConditions = { $0.kind == "parallax" ? .different : .same }
        let map = List.Held(mode: .ptychography, caption: "", extent: .wholeScan, step: step)
        XCTAssertEqual(results(held: [map], lineage, inForce)[0].changes, [.imagingConditions])
        inForce.imagingConditions = { _ in .untold("Why.") }
        for result in [results(held: [map], lineage, inForce)[0],
                       results(saved: [picture("parallax_alignment", step: step)], lineage, inForce)[0]] {
            XCTAssertEqual(result.changes, [])
            XCTAssertFalse(result.isRecorded)
            XCTAssertEqual(result.stateSentence, "Why.")
        }
    }

    /// Typing the Q scale away, or another voltage under a scale in mrad, records no run. Mutation: only the runs asked, or the
    /// scale a run took because there was none read as a lost one - red.
    func testAQScaleThatChangedWithoutARunIsSaid() {
        func changes(_ kind: String, _ now: Double?, _ provenance: String, needsVoltage: Bool = false) -> [FinishedResult] {
            var lineage = SessionLineage()
            let isPhases = kind == "phase_mapping"
            var parameters = [isPhases ? "q_scale_inv_angstrom_per_pixel" : "scale_inv_angstrom_per_pixel": "0.02"]
            if isPhases { parameters["q_scale_provenance"] = provenance }
            let step = record(kind, parameters, at: 1, in: &lineage)
            var inForce = List.InForce(); inForce.qStep = now; inForce.qStepNeedsVoltage = needsVoltage
            return results(saved: [picture(isPhases ? "phase_map" : "acom_full_ipf_z", step: step, ["q_scale_provenance": provenance])],
                           lineage, inForce)
        }
        for (kind, physical) in [("phase_mapping", "physical"), ("acom", "manual")] {
            XCTAssertEqual(changes(kind, 0.02, physical)[0].changes, [], kind)
            XCTAssertEqual(changes(kind, 0.04, physical)[0].changes, [.replaced(.qScale)], kind)
            XCTAssertEqual(changes(kind, nil, physical)[0].changes, [.cleared(.qScale)], kind)
            XCTAssertEqual(changes(kind, nil, "exploratory")[0].changes, [], kind)
            XCTAssertEqual(changes(kind, 0.04, "exploratory")[0].changes, [.added(.qScale)], kind)
            let unknown = changes(kind, nil, physical, needsVoltage: true)[0]
            XCTAssertEqual(unknown.changes, [], kind)
            XCTAssertEqual(unknown.untold, List.noVoltage, kind)
        }
        var lineage = SessionLineage()
        _ = record("calibration_q", ["q_pixel_size": "0.02"], at: 1, in: &lineage)
        let step = record("acom", ["scale_inv_angstrom_per_pixel": "0.02"], at: 2, in: &lineage)
        XCTAssertEqual(results(held: [.init(mode: .acom, caption: "", extent: .wholeScan, step: step)], lineage)[0].changes,
                       [.cleared(.qScale)], "the run it stood on is known, the scale is gone")
        XCTAssertEqual(results(held: [.init(mode: .acom, caption: "", extent: .wholeScan, step: step, qScaleProvenance: "exploratory")],
                               lineage)[0].changes, [], "made after the scale was typed away")
    }

    /// Orientation templates are drawn at the voltage's wavelength, and no file names it. Mutation: no word about it - red.
    func testASavedOrientationMapSaysItsVoltageIsNotOnRecord() {
        let s = session()
        let result = results(saved: [picture("acom_full_ipf_z", step: s.orientation)], s.lineage)[0]
        XCTAssertFalse(result.isRecorded)
        XCTAssertEqual(result.stateSentence,
                       "The file does not say which voltage this picture was drawn with, so a later change of it cannot be told.")
        XCTAssertTrue(results(held: held(s), s.lineage).allSatisfy(\.isRecorded), "another voltage takes the held map away")
    }

    /// After Reopen at Full Extent the file's results are those of the smaller view. Mutation: called current maps of the whole
    /// scan - red.
    func testResultsSavedOnAnotherViewSaySo() {
        let s = session()
        var inForce = List.InForce(); inForce.isSavedOnAnotherView = true
        XCTAssertEqual(results(saved: saved(s), s.lineage, inForce).map(\.untold), Array(repeating: List.otherView, count: 4))
        XCTAssertEqual(results(saved: saved(s), s.lineage, inForce)[2].extent, .wholeScan, "a binned detector is the whole scan")
        inForce.isSavedOnPartOfScan = true
        XCTAssertTrue(results(saved: saved(s), s.lineage, inForce).allSatisfy { $0.extent == .region })
        XCTAssertTrue(results(held: held(s), s.lineage, inForce).allSatisfy { $0.isRecorded && $0.extent == .wholeScan })
    }

    /// A detector pixel of a binned view is another size, and the file's calibration may not be taken over: nothing about the run
    /// changed. Mutation: its numbers compared all the same - red.
    func testNumbersOfAnotherViewAreNotCompared() {
        var lineage = SessionLineage()
        _ = record("calibration_q", ["q_pixel_size": "0.02"], at: 1, in: &lineage)
        let binned = lineage.recordRun(kind: "acom", parameters: ["scale_inv_angstrom_per_pixel": "0.02"],
                                       frame: SessionLineage.Frame(bin: 2), at: date(2))
        let pictures = [picture("acom_full_ipf_z", step: binned, ["q_scale_provenance": "manual"])]
        let frame = ["strain_frame": "scan", "qr_rotation_deg": "10.0", "qr_transposed": "false"]
        let strain = [picture("strain_exx", step: nil, pixelSize: 1, units: "nm", frame.merging(["display_domain": "scan"]) { $1 })]
        for qStep in [0.01, nil] {
            var inForce = List.InForce(); inForce.qStep = qStep; inForce.frame = SessionLineage.Frame()
            inForce.strainFrame = ["strain_frame": "detector"]; inForce.scanStep = 2; inForce.scanStepUnits = "nm"
            inForce.isSavedOnAnotherView = true
            let result = results(saved: pictures, lineage, inForce)[0]
            XCTAssertEqual(result.changes, [])
            XCTAssertEqual(result.stateSentence, List.otherView)
            XCTAssertEqual(results(saved: strain, lineage, inForce)[0].changes, [])
            inForce.isSavedOnAnotherView = false
            XCTAssertEqual(results(saved: pictures, lineage, inForce)[0].untold, List.otherView, "the run's own view")
        }
    }

    /// Only what turns with the frame is compared, and only in one convention. Mutation: every strain picture compared, or a
    /// missing convention read as a change - red.
    func testASavedPictureInAnotherRotationSaysSo() {
        let s = session()
        let then = ["strain_frame": "scan", "qr_rotation_deg": "10.0", "qr_transposed": "false", "qr_rotation_convention": "c"]
        var now = then; now["qr_rotation_deg"] = "12.0"
        func changes(_ kind: String, _ provenance: [String: String], _ frame: [String: String]) -> [Change] {
            var inForce = List.InForce(); inForce.strainFrame = frame
            return results(saved: [picture(kind, step: s.strain, provenance)], s.lineage, inForce)[0].changes
        }
        XCTAssertEqual(changes("strain_exx", then, then), [])
        XCTAssertEqual(changes("strain_exx", then, now), [.pictureRotation])
        var turned = then; turned["qr_rotation_deg"] = "-170.0"
        XCTAssertEqual(changes("strain_exx", then, turned), [], "a tensor is the same half a turn round")
        XCTAssertEqual(changes("strain_theta", then, now), [], "a lattice rotation does not turn with the frame")
        now["qr_transposed"] = "true"
        XCTAssertEqual(changes("strain_theta", then, now), [.pictureRotation], "but a transpose turns its sign")
        XCTAssertEqual(changes("strain_theta", ["strain_frame": "detector"], now), [.pictureRotation])
        XCTAssertEqual(changes("strain_theta", ["strain_frame": "detector"], then), [])
        XCTAssertEqual(changes("strain_exx", ["strain_frame": "detector"], now), [.pictureRotation])
        XCTAssertEqual(changes("strain_exx", [:], now), [], "an older picture records no frame")
        var older = then; older["qr_rotation_convention"] = nil
        XCTAssertEqual(changes("strain_exx", older, now), [], "an angle in an unknown convention is not compared")
    }

    /// iDPC turns with the rotation, milliradians and radians with the Q scale, the Bragg map with the origin, and the file says
    /// none of it. Mutation: such a picture called current without a word - red.
    func testAPictureDrawnWithACalibrationTheFileDoesNotNameSaysSo() {
        var lineage = SessionLineage()
        let dpc = record("dpc", at: 1, in: &lineage), disks = record("disk_detection", at: 2, in: &lineage)
        for (kind, step) in [("idpc_phase", dpc), ("idpc_qualitative", dpc), ("dpc_magnitude_mrad", dpc), ("bragg_vector_map", disks)] {
            let result = results(saved: [picture(kind, step: step)], lineage)[0]
            XCTAssertEqual(result.step, step)
            XCTAssertFalse(result.isRecorded, kind)
            XCTAssertTrue(result.stateSentence?.hasPrefix("The file does not say which") == true, kind)
        }
        // The Q scale of an iDPC phase is in the file and compared.
        let phase = picture("idpc_phase", step: dpc, ["reciprocal_angstrom_per_detector_pixel": "0.01"])
        var inForce = List.InForce(); inForce.qStep = 0.01
        let same = results(saved: [phase], lineage, inForce)[0]
        XCTAssertEqual(same.changes, [])
        XCTAssertEqual(same.stateSentence,
                       "The file does not say which scan rotation this picture was drawn with, so a later change of it cannot be told.")
        inForce.qStep = 0.02
        XCTAssertEqual(results(saved: [phase], lineage, inForce)[0].changes, [.pictureQScale])
        XCTAssertTrue(results(saved: [picture("dpc_magnitude", step: dpc)], lineage)[0].isRecorded)
        XCTAssertTrue(results(held: [.init(mode: .dpc, caption: "", extent: .wholeScan, step: dpc)],
                              saved: [picture("idpc_phase", step: dpc)], lineage)[0].isRecorded, "the window holds the field")
    }

    /// A stage saved on the way is the same reconstruction; one with another calibration, or started again, is not. Mutation:
    /// each step a result, or every parallax step the same one - red.
    func testStagesOfOneParallaxRunAreOneResult() {
        func parallax(_ levels: Int, rotation: String = "0.2", kde: String? = nil) -> [String: String] {
            var p = ["rotation_rad": rotation, "alignment_levels": String(levels), "alignment_complete": String(levels == 3)]
            p["kde_sigma_px"] = kde
            return p
        }
        func list(_ steps: [[String: String]]) -> [FinishedResult] {
            var lineage = SessionLineage()
            var saved: [SessionResultDescriptor] = []
            for (index, parameters) in steps.enumerated() {
                let step = record("parallax", parameters, at: index, in: &lineage)
                lineage.markProduct(step: step, as: "p\(index)")
                saved.append(picture("parallax_alignment", step: step, id: "p\(index)"))
            }
            return results(saved: saved, lineage)
        }
        let one = list([parallax(0), parallax(1), parallax(3, kde: "0.25")])
        XCTAssertEqual(one.first?.savedPictures.map(\.changes), [[.pictureAlignment], [.pictureAlignment], []])
        XCTAssertEqual(list([parallax(1), parallax(1, rotation: "0.4")]).count, 2, "another calibration")
        XCTAssertEqual(list([parallax(3), parallax(0)]).count, 2, "started again")
        XCTAssertEqual(list([parallax(3, kde: "0.25"), parallax(3, kde: "0.5")]).count, 2, "another setting")
        func corrected(_ levels: Int) -> [String: String] {
            parallax(levels).merging(["q_lowpass_inv_angstrom": "0", "aberration_fit": "true"]) { $1 }
        }
        XCTAssertEqual(list([corrected(1), corrected(2)]).count, 2, "corrected from a coarser alignment")
        XCTAssertEqual(list([parallax(1), corrected(1)]).count, 1)
    }

    /// Mutation: the picture given to the later stage that the rewind left - red.
    func testAfterARewindAnEarlierParallaxStageIsTheRunAgain() throws {
        var lineage = SessionLineage()
        let one = record("parallax", ["alignment_levels": "1"], at: 1, in: &lineage)
        lineage.markProduct(step: one, as: "p1")
        let two = record("parallax", ["alignment_levels": "2"], at: 2, in: &lineage)
        let pictures = [picture("parallax_alignment", step: one, id: "p1")]
        XCTAssertEqual(results(saved: pictures, lineage).map(\.step), [two])
        XCTAssertEqual(results(saved: pictures, lineage)[0].stateSentence, "The picture was saved before the alignment went further.")
        XCTAssertEqual(results(saved: [picture("parallax_preprocess", step: one)], lineage)[0].changes, [])
        lineage.apply(try lineage.rewindPlan(to: one).get())
        let list = results(saved: pictures, lineage)
        XCTAssertEqual(list.map(\.step), [one])
        XCTAssertEqual(list.first?.changes, [])
    }

    /// The units may differ, the length may not. Mutation: the numbers compared without their units - red.
    func testASavedPictureWithAnotherScanStepSaysSo() {
        let s = session()
        func changes(_ size: Double, _ units: String, domain: String = "scan") -> [Change] {
            var inForce = List.InForce(); inForce.scanStep = 2; inForce.scanStepUnits = "nm"
            let saved = picture("strain_exx", step: s.strain, pixelSize: size, units: units, ["display_domain": domain])
            return results(saved: [saved], s.lineage, inForce)[0].changes
        }
        XCTAssertEqual(changes(20, "A"), [])
        XCTAssertEqual(changes(2, "A"), [.pictureScanStep])
        XCTAssertEqual(changes(2, "A", domain: "reconstruction"), [])
    }

    // MARK: The picture

    /// Mutation: averaged when thinned, the range of the thinned pixels, or no-data drawn as a value - red.
    func testALargeMapIsThinnedToItsOwnColours() throws {
        var pixels = [Float](repeating: 0, count: 8 * 4)
        pixels[1] = 1          // not a pixel the thinned picture shows: it still sets the range
        pixels[2] = .nan
        pixels[4] = 0.5
        let small = try XCTUnwrap(FinishedResultPicture.picture(
            of: .scalar(FloatImage(width: 8, height: 4, pixels: pixels), .viridis), longestSide: 4))
        XCTAssertEqual([small.width, small.height], [4, 2])
        func colour(_ x: Int) -> [UInt8] { Array(small.rgba[(4 * x)..<(4 * x + 4)]) }
        let lut = Colormaps.lutRGBA(.viridis, count: 256)
        func expected(_ value: Double) -> [UInt8] { let (r, g, b) = Colormaps.sampleRGB(lut, value); return [r, g, b, 255] }
        XCTAssertEqual(colour(0), expected(0))
        XCTAssertEqual(colour(1), [82, 82, 87, 255], "no data is no value")
        XCTAssertEqual(colour(2), expected(0.5))
    }

    /// Zero strain is white, not the middle of the range. Mutation: a signed map not centred - red.
    func testASignedMapIsCentredOnZero() throws {
        let picture = try XCTUnwrap(FinishedResultPicture.picture(
            of: .scalar(FloatImage(width: 3, height: 1, pixels: [-0.01, 0, 0.04]),
                        FinishedResultPicture.colormap(forProductKind: "strain_exx"))))
        let (r, g, b) = Colormaps.sampleRGB(Colormaps.lutRGBA(.rdbu, count: 256), 0.5)
        XCTAssertEqual(Array(picture.rgba[4..<7]), [r, g, b])
    }

    func testAnEmptyMapHasNoPicture() {
        XCTAssertNil(FinishedResultPicture.picture(of: .scalar(FloatImage(width: 0, height: 0, pixels: []), .viridis)))
        XCTAssertNil(FinishedResultPicture.picture(of: .rgba(RGBAImage(width: 4, height: 4, rgba: [0, 0, 0, 0]))))
    }
}
