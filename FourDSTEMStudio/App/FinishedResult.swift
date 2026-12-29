//
//  FinishedResult.swift
//  Role: What one line of the list of finished results is: one RUN, not one picture. The map a window holds and every
//        picture saved of that same run are one result; a saved picture of another run is its own. Plain values, made
//        fresh from what the window holds and what the session file names (`FinishedResultList.results`); nothing here is
//        stored, computed or drawn. `AppState+FinishedResults` gathers the ingredients, `FinishedResultPicture` draws.
//
//  WHAT IS A RESULT: a virtual image, diffraction groups, strain, orientation, phases, DPC, parallax, ptychography, and any
//  picture saved in the session file. Detected disks are what the maps are made from, not a result of their own; a SAVED
//  Bragg map is a picture in the file and is listed. Precipitate objects are a view of their phase map and join its result.
//
//  THE STATE is judged by the run's node in the lineage, never by what is on screen, so a map in the window and the same
//  map after save and reopen give the same answer. A picture that names no run gets no claim (`isRecorded` false).
//

import Foundation
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

/// One finished run of the session.
struct FinishedResult: Identifiable, Equatable, Sendable {

    /// How much of the file's scan the run covered; every map of a view loaded with a scan crop is a region. A preview and a
    /// region are trials: listed as what they are.
    enum Extent: Equatable, Sendable {
        case wholeScan, preview, region
    }

    /// What is different now from what the run (or the saved picture) was made with.
    enum Change: Hashable, Sendable {
        enum Calibration: Int, Hashable, Sendable, CaseIterable { case origin, ellipse, qScale }
        /// The run stood on another one, and another is in force.
        case replaced(Calibration)
        /// The run stood on one, and none is in force.
        case cleared(Calibration)
        /// The run had none, and one is in force.
        case added(Calibration)
        /// The scan step, Q scale, voltage, rotation or origin a reconstruction resolved is not the one in force.
        case imagingConditions
        /// The run's peaks are not the active ones.
        case disksDetectedAgain
        /// A held DPC map: a new run would be measured about another point, though no other origin is known to have come.
        case dpcPoint
        /// The task's own settings are not the ones the run used (a held map only: a file does not put them back).
        case settings
        /// Nothing the run stood on is known to have changed, but it is not the run the recipe holds.
        case notInRecipe
        /// A saved picture: drawn in another scan rotation or transpose than the one in force.
        case pictureRotation
        /// A saved picture: drawn with another Q scale than the one in force.
        case pictureQScale
        /// A saved picture: the precipitates in it were counted from another smallest size.
        case pictureObjectSize
        /// A saved picture of a parallax alignment that went further afterwards.
        case pictureAlignment
        /// A saved picture: its scale is another scan step than the one in force.
        case pictureScanStep
    }

    /// A picture of the run in the session file.
    struct SavedPicture: Identifiable, Equatable, Sendable {
        let descriptor: SessionResultDescriptor
        /// What changed about the picture alone; what changed about its run is the result's `changes`.
        let changes: [Change]
        /// Why a change of what the picture was drawn with cannot be told, nil when it can.
        let untold: String?
        var id: String { descriptor.id }
    }

    let id: String
    /// The task the result belongs to; nil for a saved picture no task owns.
    let mode: AnalysisMode?
    let title: String
    /// What its picture shows ("Strain · ε_xx").
    let caption: String
    let extent: Extent
    /// The run in the lineage, nil when no recorded run is known to have made it.
    let step: String?
    let finished: Date?
    /// The window holds the values; otherwise only the session file's pictures are left.
    let isHeld: Bool
    let savedPictures: [SavedPicture]
    let changes: [Change]
    /// Why a change of what the result stands on cannot be told, nil when all of it is on record and can be compared now.
    let untold: String?
    /// The dataset the window had open when the list was made (`DatasetSession.epoch`); ids repeat from one to the next.
    let dataset: Int

    /// Whether every change of what the result stands on would be in `changes`.
    var isRecorded: Bool { untold == nil }
    var isCurrent: Bool { changes.isEmpty }
    /// The state in words; nil when there is nothing to say.
    var stateSentence: String? {
        Self.stateSentence(changes: changes, untold: untold)
    }
}

// MARK: - The words

extension FinishedResult {

    /// What changed and what cannot be told. Once the run itself is out of date, what else may have changed adds nothing.
    static func stateSentence(changes: [Change], untold: String?) -> String? {
        let isRunOutOfDate = changes.contains { change in
            switch change {
            case .replaced, .cleared, .added, .imagingConditions, .disksDetectedAgain, .dpcPoint, .settings: true
            case .notInRecipe, .pictureRotation, .pictureQScale, .pictureObjectSize, .pictureAlignment, .pictureScanStep: false
            }
        }
        let sentences = [sentence(for: changes), isRunOutOfDate ? nil : untold].compactMap(\.self)
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }

    /// "Computed before the origin and the ellipse changed and the disks were detected again. Run it again to bring it up to
    /// date.", nil without a change.
    static func sentence(for changes: [Change]) -> String? {
        func named(_ parts: [Change.Calibration]) -> String {
            joined(Change.Calibration.allCases.filter(parts.contains).map(\.words))
        }
        var replaced: [Change.Calibration] = [], cleared: [Change.Calibration] = [], added: [Change.Calibration] = []
        for change in changes {
            switch change {
            case .replaced(let part): replaced.append(part)
            case .cleared(let part): cleared.append(part)
            case .added(let part): added.append(part)
            default: break
            }
        }
        var events: [String] = []
        if !replaced.isEmpty { events.append(named(replaced) + " changed") }
        if !cleared.isEmpty { events.append(named(cleared) + (cleared.count == 1 ? " was cleared" : " were cleared")) }
        if !added.isEmpty { events.append(named(added) + (added.count == 1 ? " was set" : " were set")) }
        if changes.contains(.imagingConditions) { events.append("the scan step, Q scale, voltage, rotation or origin changed") }
        if changes.contains(.disksDetectedAgain) { events.append("the disks were detected again") }
        if changes.contains(.settings) { events.append("the settings changed") }

        var sentences: [String] = []
        if !events.isEmpty {
            sentences.append("Computed before \(joined(events)). Run it again to bring it up to date.")
        }
        if changes.contains(.dpcPoint) { sentences.append(ProductWorkflow.otherDPCPointReason) }
        if changes.contains(.notInRecipe) { sentences.append("This run is not the one in the recipe now.") }
        var picture: [String] = []
        if changes.contains(.pictureRotation) { picture.append("the scan rotation or transpose changed") }
        if changes.contains(.pictureQScale) { picture.append("the Q scale changed") }
        if changes.contains(.pictureObjectSize) { picture.append("the smallest precipitate size changed") }
        if changes.contains(.pictureAlignment) { picture.append("the alignment went further") }
        if changes.contains(.pictureScanStep) { picture.append("the scan step changed") }
        if !picture.isEmpty { sentences.append("The picture was saved before \(joined(picture)).") }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }

    /// The app's sentences are English whatever the Mac's language, so not `ListFormatter`.
    private static func joined(_ parts: [String]) -> String {
        guard let last = parts.last, parts.count > 1 else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " and " + last
    }
}

extension FinishedResult.Change.Calibration {
    var words: String {
        switch self {
        case .origin: "the origin"
        case .ellipse: "the ellipse"
        case .qScale: "the Q scale"
        }
    }

    init?(lineageKind: String) {
        switch lineageKind {
        case "calibration_origin": self = .origin
        case "calibration_ellipse": self = .ellipse
        case "calibration_q": self = .qScale
        default: return nil
        }
    }
}

// MARK: - The list

/// Puts the list together. Pure: the same ingredients give the same list, before a save and after a reopen.
enum FinishedResultList {

    /// A map the window holds.
    struct Held: Sendable {
        let mode: AnalysisMode
        let caption: String
        let extent: FinishedResult.Extent
        /// The run that made it (`AppState.lineageProducer`), nil when none is recorded.
        let step: String?
        /// Of a map that records no run (part of the scan): what a picture saved of it carries, to know it by.
        var unrecordedProvenance: [String: String] = [:]
        /// Where the run took its Q scale from, where its record does not say (orientation): "exploratory" is none in force.
        var qScaleProvenance: String?
        /// The recorded settings that differ in the task's controls now, by their keys in the recipe.
        var changedSettings: [String] = []
        /// Without a recorded run, whether the recipe still holds a run of the task.
        var isInRecipe = true
    }

    /// Settings a run records that are a calibration in truth: the change is told as that, once.
    private static let calibrationSettings: [String: FinishedResult.Change.Calibration] = [
        "origin_reference": .origin, "scale_inv_angstrom_per_pixel": .qScale,
    ]

    /// What a saved picture or a reconstruction is compared with.
    struct InForce {
        /// The frame a strain or DPC picture saved now would record (`strainFrameProvenance`, `dpcFrameProvenance`).
        var strainFrame: [String: String] = [:]
        var dpcFrame: [String: String] = [:]
        var scanStep: Double?
        var scanStepUnits: String?
        /// The Q scale in Å⁻¹ per detector pixel, nil without one.
        var qStep: Double?
        /// The Q scale is in mrad and no voltage is set, so `qStep` is nil although there is one.
        var qStepNeedsVoltage = false
        /// The session file's pictures were made on another view of the data than the one loaded (Reopen at Full Extent).
        var isSavedOnAnotherView = false
        /// The view they were made on was a part of the scan.
        var isSavedOnPartOfScan = false
        /// The detector view loaded now, nil when it is not compared.
        var frame: SessionLineage.Frame?
        var dataset = 0
        /// How the calibration a parallax or ptychography run resolved compares with the one in force.
        var imagingConditions: (SessionLineage.Node) -> Comparison = { _ in .same }
    }

    enum Comparison {
        case same, different
        /// They cannot be compared; the sentence says why.
        case untold(String)
    }

    /// Newest run first; results whose run is not recorded after them, in the order of the rooms.
    static func results(held: [Held], saved: [SessionResultDescriptor], lineage: SessionLineage,
                        inForce: InForce) -> [FinishedResult] {
        let active = Set(lineage.activeNodes().map(\.id))
        var picturesOfRun: [String: [SessionResultDescriptor]] = [:]
        var runs: [String] = []
        var unnamed: [SessionResultDescriptor] = []
        for picture in saved {
            guard let step = run(of: picture, in: lineage, active: active) else { unnamed.append(picture); continue }
            if picturesOfRun[step] == nil { runs.append(step) }
            picturesOfRun[step, default: []].append(picture)
        }

        var results: [FinishedResult] = held.map { map in
            let node = map.step.flatMap(lineage.node(id:))
            var pictures = node.flatMap { picturesOfRun.removeValue(forKey: $0.id) } ?? []
            if node == nil, !map.unrecordedProvenance.isEmpty {
                func isOfThisMap(_ picture: SessionResultDescriptor) -> Bool {
                    AnalysisMode.owningResult(productKind: picture.kind) == map.mode
                        && map.unrecordedProvenance.allSatisfy { picture.provenance[$0.key] == $0.value }
                }
                pictures = unnamed.filter(isOfThisMap)
                unnamed.removeAll(where: isOfThisMap)
            }
            var (changes, untold) = node.map {
                state(since: $0, held: map, pictures, in: lineage, active: active, inForce: inForce) }
                ?? (map.isInRecipe ? [] : [.notInRecipe], noRun)
            for key in map.changedSettings where !DPCReference.pointKeys.contains(key) {
                guard let part = calibrationSettings[key] else {
                    if !changes.contains(.settings) { changes.append(.settings) }
                    continue
                }
                if !changes.contains(where: { [.replaced(part), .cleared(part), .added(part)].contains($0) }) {
                    changes.append(.replaced(part))
                }
            }
            if !DPCReference.pointKeys.isDisjoint(with: map.changedSettings),
               !changes.contains(where: { [.replaced(.origin), .cleared(.origin), .added(.origin)].contains($0) }) {
                changes.append(.dpcPoint)
            }
            return FinishedResult(
                id: node.map { "run-" + $0.id } ?? "held-" + (map.mode.replayKind ?? map.mode.rawValue),
                mode: map.mode, title: map.mode.resultTitle, caption: map.caption, extent: map.extent,
                step: node?.id, finished: node?.recorded, isHeld: true,
                savedPictures: pictures.map { savedPicture($0, in: lineage, active: active, inForce: inForce) },
                changes: changes, untold: untold, dataset: inForce.dataset)
        }
        func onlySaved(_ pictures: [SessionResultDescriptor], id: String, node: SessionLineage.Node?) -> FinishedResult {
            let saved = pictures.map { savedPicture($0, in: lineage, active: active, inForce: inForce) }
            let first = pictures[0]
            let mode = AnalysisMode.owningResult(productKind: first.kind)
            let run = node.map {
                state(since: $0, held: nil, pictures, in: lineage, active: active, inForce: inForce) } ?? ([], noRun)
            return FinishedResult(
                id: id, mode: mode, title: mode?.resultTitle ?? first.displayName, caption: first.displayName,
                extent: extent(of: first, inForce: inForce), step: node?.id, finished: node?.recorded, isHeld: false,
                savedPictures: saved,
                // Its first picture is all there is to see, so what is known about that picture is said with the run's state.
                changes: run.changes + saved[0].changes, untold: run.untold ?? saved[0].untold, dataset: inForce.dataset)
        }
        for step in runs {
            guard let node = lineage.node(id: step), let pictures = picturesOfRun[step] else { continue }
            results.append(onlySaved(pictures, id: "run-" + step, node: node))
        }
        results += unnamed.map { onlySaved([$0], id: "saved-" + $0.id, node: nil) }

        return results.enumerated().sorted { a, b in
            switch (a.element.finished, b.element.finished) {
            case let (x?, y?) where x != y: x > y
            case (_?, nil): true
            case (nil, _?): false
            default:
                a.element.roomOrder != b.element.roomOrder
                    ? a.element.roomOrder < b.element.roomOrder : a.offset < b.offset
            }
        }.map(\.element)
    }

    private static let noRun = "The session does not say which run made this, so a later change of calibration cannot be told."
    static let otherView = "It was made on another view of the data, so a later change of calibration cannot be told."
    static let noVoltage = "No voltage is set, so whether it changed since this was made cannot be told."

    /// What changed since a run, and why more may have. Of the run's saved `pictures` only what its node leaves out is read.
    private static func state(since node: SessionLineage.Node, held: Held?, _ pictures: [SessionResultDescriptor],
                              in lineage: SessionLineage, active: Set<String>, inForce: InForce)
        -> (changes: [FinishedResult.Change], untold: String?) {
        /// A cleared calibration is none.
        func present(_ id: String?) -> String? {
            id.flatMap(lineage.node(id:)).flatMap { SessionLineage.isClearedCalibration($0) ? nil : $0.id }
        }
        var changes: [FinishedResult.Change] = []
        /// Off the path because the disks were detected again, not because a rewind put older ones back.
        func offPath() -> [FinishedResult.Change] {
            let disksInForce = lineage.nodes.last { $0.kind == "disk_detection" && active.contains($0.id) }
            if (node.inputs ?? []).contains(where: { $0.role == "peaks" && !active.contains($0.step) }),
               let disksInForce, disksInForce.recorded > node.recorded { return [.disksDetectedAgain] }
            return !active.contains(node.id) && changes.isEmpty ? [.notInRecipe] : []
        }
        var usedQNode = false
        for use in lineage.calibrationUses(of: node) {
            guard let part = FinishedResult.Change.Calibration(lineageKind: use.kind) else { continue }
            if part == .qScale { usedQNode = present(use.used) != nil }
            switch (present(use.used), present(use.active)) {
            case let (used?, now?) where used != now: changes.append(.replaced(part))
            case (_?, nil): changes.append(.cleared(part))
            case (nil, _?): changes.append(.added(part))
            default: break
            }
        }
        // On another view a detector pixel is another size and the session's calibration may not have been taken over, so no
        // number of the run is compared with one in force; the runs it stood on still are.
        if (held == nil && inForce.isSavedOnAnotherView) || (inForce.frame != nil && node.frame != inForce.frame) {
            return (changes + offPath(), otherView)
        }
        var untold: String?
        switch inForce.imagingConditions(node) {
        case .same: break
        case .different: if changes.isEmpty { changes.append(.imagingConditions) }
        case .untold(let reason): untold = reason
        }
        // Not every change of the Q scale is a run: one typed away is not, nor a voltage that moves a scale in mrad.
        if let then = qScaleKeys[node.kind].flatMap({ node.parameters[$0] }).flatMap(Double.init),
           !changes.contains(where: { [.replaced(.qScale), .cleared(.qScale), .added(.qScale)].contains($0) }) {
            let provenance = held?.qScaleProvenance
                ?? ([node.parameters] + pictures.map(\.provenance)).lazy.compactMap { $0["q_scale_provenance"] }.first
            // An exploratory scale is the run's own, taken because there was none.
            let isExploratory = provenance == "exploratory"
            if let now = inForce.qStep {
                if abs(now - then) > 1e-4 * abs(then) { changes.append(isExploratory ? .added(.qScale) : .replaced(.qScale)) }
            } else if inForce.qStepNeedsVoltage {
                untold = untold ?? noVoltage
            } else if !isExploratory, usedQNode || provenance != nil {
                changes.append(.cleared(.qScale))
            }
        }
        return (changes + offPath(), untold)
    }

    /// Where a run records its Q scale in Å⁻¹ per detector pixel. The tolerance is the replay's (`scaleRelativeTolerance`).
    private static let qScaleKeys = ["acom": "scale_inv_angstrom_per_pixel", "phase_mapping": "q_scale_inv_angstrom_per_pixel"]

    /// The run a saved picture names, as `AppState.lineageNode` accepts it: a recorded node of the picture's own kind. A
    /// picture of precipitate objects belongs to the phase map they were read from.
    static func run(of picture: SessionResultDescriptor, in lineage: SessionLineage, active: Set<String>) -> String? {
        guard let node = ownNode(of: picture, in: lineage) else { return nil }
        switch node.kind {
        case "precipitate_objects":
            return (node.inputs ?? []).first { $0.role == "phases" }.flatMap { lineage.node(id: $0.step)?.id } ?? node.id
        case "parallax":
            // Each stage rewrites the run's step; a picture saved between two stages keeps the earlier one as a step of its own.
            // After a rewind the earlier one is the run again.
            let further = lineage.nodes.filter { $0.kind == node.kind && isEarlierStage(node, of: $0) }
            return (further.last { active.contains($0.id) } ?? further.last ?? node).id
        default:
            return node.id
        }
    }

    private static func ownNode(of picture: SessionResultDescriptor, in lineage: SessionLineage) -> SessionLineage.Node? {
        guard let kind = SessionLineage.lineageKind(forProductKind: picture.kind),
              let node = picture.provenance["lineage_step"].flatMap(lineage.node(id:)),
              node.kind == kind, node.source != "v1" else { return nil }
        return node
    }

    /// Whether parallax step `later` is `earlier` taken further: the same calibration, at least as far aligned, and every
    /// setting of the earlier one's stages unchanged. Aligning further drops the stages after the alignment (upsampling,
    /// corrected phase, depth), so a step that has one is only the same run at the same alignment.
    private static func isEarlierStage(_ earlier: SessionLineage.Node, of later: SessionLineage.Node) -> Bool {
        let alignment: Set<String> = ["alignment_levels", "alignment_complete", "alignment_bin", "alignment_bin_passes"]
        let calibration: Set<String> = ["scan_sampling_angstrom", "reciprocal_sampling_inv_angstrom_per_pixel", "energy_ev",
                                        "rotation_rad", "transpose"]
        let fit = "aberration_fit"
        let isOnlyAligned = earlier.parameters.keys.allSatisfy { alignment.contains($0) || calibration.contains($0) || $0 == fit }
        let progress = isOnlyAligned ? alignment.union([fit]) : [fit]
        return later.recorded >= earlier.recorded && later.frame == earlier.frame
            && alignmentLevels(later) >= alignmentLevels(earlier)
            && earlier.parameters.allSatisfy { progress.contains($0.key) || later.parameters[$0.key] == $0.value }
    }

    private static func alignmentLevels(_ node: SessionLineage.Node) -> Int {
        node.parameters["alignment_levels"].flatMap(Int.init) ?? 0
    }

    private static func extent(of picture: SessionResultDescriptor, inForce: InForce) -> FinishedResult.Extent {
        if picture.provenance["scan_region"] != nil { return .region }
        for scope in ACOMRunScope.allCases where picture.kind.hasPrefix("acom_\(scope.resultQualifier)_") {
            if scope != .fullScan { return FinishedResult.Extent(scope) }
        }
        return inForce.isSavedOnPartOfScan ? .region : .wholeScan
    }

    private static func savedPicture(_ picture: SessionResultDescriptor, in lineage: SessionLineage, active: Set<String>,
                                     inForce: InForce) -> FinishedResult.SavedPicture {
        // Compared within one view only: on another the session's calibration may not have been taken over.
        var changes = inForce.isSavedOnAnotherView ? [] : drawingChanges(of: picture, inForce: inForce)
        // The objects join their phase map's result, so a count from another smallest size is said here.
        if let own = ownNode(of: picture, in: lineage), own.kind == "precipitate_objects",
           let now = lineage.nodes.last(where: { $0.kind == own.kind && active.contains($0.id) }),
           ["minimum_object_area_px", "connectivity"].contains(where: { own.parameters[$0] != now.parameters[$0] }) {
            changes.append(.pictureObjectSize)
        }
        // So does an earlier stage of a parallax run. The preview it starts from stays what it was.
        if picture.kind != "parallax_preprocess", let own = ownNode(of: picture, in: lineage), own.kind == "parallax",
           let joined = run(of: picture, in: lineage, active: active).flatMap(lineage.node(id:)),
           alignmentLevels(own) < alignmentLevels(joined) {
            changes.append(.pictureAlignment)
        }
        return FinishedResult.SavedPicture(descriptor: picture, changes: changes, untold: untold(about: picture, inForce: inForce))
    }

    /// What changed of what the picture was drawn with, as far as it records that.
    private static func drawingChanges(of picture: SessionResultDescriptor, inForce: InForce) -> [FinishedResult.Change] {
        var changes: [FinishedResult.Change] = []
        // Only what turns with the frame: ε_xx, ε_yy and ε_xy, and the direction of a deflection. A residual and a magnitude are
        // the same in every frame, a lattice rotation in every one that is not transposed; iDPC records no frame (`untold`).
        let frame: (now: [String: String], keys: [String])? = switch picture.kind {
        case "strain_exx", "strain_eyy", "strain_exy":
            (inForce.strainFrame, ["strain_frame", "qr_rotation_deg", "qr_transposed"])
        case "dpc_angle", "dpc_color":
            (inForce.dpcFrame, ["dpc_frame", "qr_rotation_deg", "qr_transposed"])
        default: nil
        }
        // A picture that records no frame, or its angle in another convention, is not compared.
        if let frame, picture.provenance[frame.keys[0]] != nil,
           picture.provenance["qr_rotation_convention"] == frame.now["qr_rotation_convention"]
            || picture.provenance[frame.keys[0]] != frame.now[frame.keys[0]],
           frame.keys.contains(where: { key in
               let (then, now) = (picture.provenance[key], frame.now[key])
               // A strain tensor is the same half a turn round, a deflection is not.
               if key == "qr_rotation_deg", picture.kind.hasPrefix("strain_"),
                  let then = then.flatMap(Double.init), let now = now.flatMap(Double.init) {
                   return abs((then - now).remainder(dividingBy: 180)) > 0.05
               }
               return then != now
           }) {
            changes.append(.pictureRotation)
        }
        func isTransposed(_ frame: [String: String]) -> Bool {
            frame["strain_frame"] == "scan" && frame["qr_transposed"] == "true"
        }
        if picture.kind == "strain_theta", picture.provenance["strain_frame"] != nil,
           isTransposed(picture.provenance) != isTransposed(inForce.strainFrame) {
            changes.append(.pictureRotation)   // its sign
        }
        if let then = picture.provenance[qStepKey].flatMap(Double.init), let now = inForce.qStep,
           abs(then - now) > 1e-6 * abs(then) {
            changes.append(.pictureQScale)
        }
        // A reconstruction has its own pixel size; a scan map has one pixel per scan position.
        if picture.provenance["display_domain"] == ProductDomain.scan.rawValue,
           let then = picture.pixelSizeRow.flatMap({
               CalibrationUnitConversion.realAngstromPerPixel(value: $0, units: picture.pixelUnits)
           }),
           let now = inForce.scanStep.flatMap({
               CalibrationUnitConversion.realAngstromPerPixel(value: $0, units: inForce.scanStepUnits)
           }),
           abs(then - now) > 1e-6 * abs(then) {
            changes.append(.pictureScanStep)
        }
        return changes
    }

    /// The Q scale an iDPC phase was integrated with, in Å⁻¹ per detector pixel.
    private static let qStepKey = "reciprocal_angstrom_per_detector_pixel"

    /// What a picture was made with beyond what its run or its own record says. A DPC run is judged by its origin alone and
    /// detected disks by none, and their pictures apply more than that when they are drawn.
    private static func untold(about picture: SessionResultDescriptor, inForce: InForce) -> String? {
        func notSaid(_ calibration: String) -> String {
            "The file does not say which \(calibration) this picture was drawn with, so a later change of it cannot be told."
        }
        if inForce.isSavedOnAnotherView { return otherView }
        switch picture.kind {
        case let kind where kind.hasPrefix("acom_"): return notSaid("voltage")   // its templates are drawn at the wavelength
        case "idpc_phase":   // integrated after the rotation, in rad
            if picture.provenance[qStepKey] == nil { return notSaid("scan rotation, Q scale or voltage") }
            return notSaid("scan rotation")
                + (inForce.qStep == nil ? " There is no complete Q scale now to compare with the picture's." : "")
        case "idpc_qualitative": return notSaid("scan rotation")
        case "dpc_magnitude_mrad": return notSaid("Q scale or voltage")
        case "bragg_vector_map": return notSaid("origin or ellipse")
        default: return nil
        }
    }
}

extension FinishedResult {
    fileprivate var roomOrder: Int {
        mode.flatMap { mode in WorkspaceArea.allCases.flatMap(\.analysisModes).firstIndex(of: mode) } ?? .max
    }
}

extension FinishedResult.Extent {
    init(_ scope: ACOMRunScope) {
        self = switch scope {
        case .fullScan: .wholeScan
        case .preview: .preview
        case .selectedRegion: .region
        }
    }
}

extension AnalysisMode {
    /// The name of what the task makes, where `productTitle` names the task.
    var resultTitle: String {
        switch self {
        case .virtualDetector: "Virtual image"
        case .dpc: "DPC"
        case .disks: "Bragg disks"
        case .phaseMapping: "Phase map"
        case .strain, .acom, .ptychography, .singleslicePtychography, .diffractionGroups: productTitle
        }
    }

    /// `owning(productKind:)`, which leaves out the virtual image (no room clears it) and the phase reliability map.
    static func owningResult(productKind kind: String) -> AnalysisMode? {
        if kind.hasPrefix("virtual_") { return .virtualDetector }
        return kind == PhaseResultPicture.reliability.productKind ? .phaseMapping : owning(productKind: kind)
    }
}
