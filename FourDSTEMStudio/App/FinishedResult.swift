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

    /// How much of the scan the run covered. A preview and a region are trials: listed as what they are.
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
        /// The scan step, Q scale, voltage or rotation a reconstruction resolved is not the one in force.
        case imagingConditions
        /// The run's peaks are not the active ones.
        case disksDetectedAgain
        /// The task's own settings are not the ones the run used (a held map only: a file does not put them back).
        case settings
        /// Nothing the run stood on is known to have changed, but it is not the run the recipe holds.
        case notInRecipe
        /// A saved picture: drawn in another scan rotation than the one in force.
        case pictureRotation
        /// A saved picture: its scale is another scan step than the one in force.
        case pictureScanStep
    }

    /// A picture of the run in the session file.
    struct SavedPicture: Identifiable, Equatable, Sendable {
        let descriptor: SessionResultDescriptor
        /// What changed about the picture alone; what changed about its run is the result's `changes`.
        let changes: [Change]
        /// A calibration the picture was drawn with and the file does not say ("the scan rotation"), nil when there is none.
        let unrecordedCalibration: String?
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

    /// Whether everything the result stands on is recorded, so a later change of it can be told.
    var isRecorded: Bool { step != nil && unrecordedCalibration == nil }
    /// Only the picture is left of a result that is not held, so what the file does not say about it counts for the result.
    private var unrecordedCalibration: String? { isHeld ? nil : savedPictures.first?.unrecordedCalibration }
    var isCurrent: Bool { changes.isEmpty }
    /// The state in words; nil when there is nothing to say.
    var stateSentence: String? {
        if let sentence = Self.sentence(for: changes) { return sentence }
        if step == nil { return "The session does not say which run made this, so a later change of calibration cannot be told." }
        return unrecordedCalibration.map(Self.sentence(forUnrecorded:))
    }
}

// MARK: - The words

extension FinishedResult {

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
        if changes.contains(.imagingConditions) { events.append("the scan step, Q scale, voltage or rotation changed") }
        if changes.contains(.disksDetectedAgain) { events.append("the disks were detected again") }
        if changes.contains(.settings) { events.append("the settings changed") }

        var sentences: [String] = []
        if !events.isEmpty {
            sentences.append("Computed before \(joined(events)). Run it again to bring it up to date.")
        }
        if changes.contains(.notInRecipe) { sentences.append("This run is not the one in the recipe now.") }
        var picture: [String] = []
        if changes.contains(.pictureRotation) { picture.append("the scan rotation changed") }
        if changes.contains(.pictureScanStep) { picture.append("the scan step changed") }
        if !picture.isEmpty { sentences.append("The picture was saved before \(joined(picture)).") }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }

    nonisolated static func sentence(forUnrecorded calibration: String) -> String {
        "The file does not say which \(calibration) this picture was drawn with, so a later change of it cannot be told."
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
        /// Whether a parallax or ptychography run resolved another calibration than the one in force.
        var imagingConditionsDiffer: (SessionLineage.Node) -> Bool = { _ in false }
    }

    /// Newest run first; results whose run is not recorded after them, in the order of the rooms.
    static func results(held: [Held], saved: [SessionResultDescriptor], lineage: SessionLineage,
                        inForce: InForce) -> [FinishedResult] {
        let active = Set(lineage.activeNodes().map(\.id))
        var picturesOfRun: [String: [SessionResultDescriptor]] = [:]
        var runs: [String] = []
        var unnamed: [SessionResultDescriptor] = []
        for picture in saved {
            guard let step = run(of: picture, in: lineage) else { unnamed.append(picture); continue }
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
            var changes = node.map { self.changes(since: $0, in: lineage, active: active, inForce: inForce) }
                ?? (map.isInRecipe ? [] : [.notInRecipe])
            for key in map.changedSettings {
                guard let part = calibrationSettings[key] else {
                    if !changes.contains(.settings) { changes.append(.settings) }
                    continue
                }
                if !changes.contains(where: { [.replaced(part), .cleared(part), .added(part)].contains($0) }) {
                    changes.append(.replaced(part))
                }
            }
            return FinishedResult(
                id: node.map { "run-" + $0.id } ?? "held-" + (map.mode.replayKind ?? map.mode.rawValue),
                mode: map.mode, title: map.mode.resultTitle, caption: map.caption, extent: map.extent,
                step: node?.id, finished: node?.recorded, isHeld: true,
                savedPictures: pictures.map { savedPicture($0, inForce: inForce) }, changes: changes)
        }
        for step in runs {
            guard let node = lineage.node(id: step), let pictures = picturesOfRun[step] else { continue }
            results.append(onlySaved(pictures, id: "run-" + step, node: node, inForce: inForce,
                                     changes: changes(since: node, in: lineage, active: active, inForce: inForce)))
        }
        results += unnamed.map { onlySaved([$0], id: "saved-" + $0.id, node: nil, inForce: inForce, changes: []) }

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

    /// What changed since a run, by its node alone.
    static func changes(since node: SessionLineage.Node, in lineage: SessionLineage, active: Set<String>,
                        inForce: InForce) -> [FinishedResult.Change] {
        /// A cleared calibration is none.
        func present(_ id: String?) -> String? {
            id.flatMap(lineage.node(id:)).flatMap { SessionLineage.isClearedCalibration($0) ? nil : $0.id }
        }
        var changes: [FinishedResult.Change] = []
        for use in lineage.calibrationUses(of: node) {
            guard let part = FinishedResult.Change.Calibration(lineageKind: use.kind) else { continue }
            switch (present(use.used), present(use.active)) {
            case let (used?, now?) where used != now: changes.append(.replaced(part))
            case (_?, nil): changes.append(.cleared(part))
            case (nil, _?): changes.append(.added(part))
            default: break
            }
        }
        if changes.isEmpty, inForce.imagingConditionsDiffer(node) { changes.append(.imagingConditions) }
        // Off the path because the disks were detected again, not because a rewind put older ones back.
        let disksInForce = lineage.nodes.last { $0.kind == "disk_detection" && active.contains($0.id) }
        if (node.inputs ?? []).contains(where: { $0.role == "peaks" && !active.contains($0.step) }),
           let disksInForce, disksInForce.recorded > node.recorded {
            changes.append(.disksDetectedAgain)
        } else if !active.contains(node.id), changes.isEmpty {
            changes.append(.notInRecipe)
        }
        return changes
    }

    /// The run a saved picture names, as `AppState.lineageNode` accepts it: a recorded node of the picture's own kind. A
    /// picture of precipitate objects belongs to the phase map they were read from.
    static func run(of picture: SessionResultDescriptor, in lineage: SessionLineage) -> String? {
        guard let kind = SessionLineage.lineageKind(forProductKind: picture.kind),
              let node = picture.provenance["lineage_step"].flatMap(lineage.node(id:)),
              node.kind == kind, node.source != "v1" else { return nil }
        switch kind {
        case "precipitate_objects":
            return (node.inputs ?? []).first { $0.role == "phases" }.flatMap { lineage.node(id: $0.step)?.id } ?? node.id
        case "parallax":
            // Each stage rewrites the run's step; a picture saved between two stages keeps the earlier one as a step of its own.
            return lineage.nodes.last { $0.kind == kind && isEarlierStage(node, of: $0) }?.id ?? node.id
        default:
            return node.id
        }
    }

    /// Whether parallax step `later` is `earlier` taken further: the same calibration, at least as far aligned, and every
    /// setting of the earlier one's stages unchanged.
    private static func isEarlierStage(_ earlier: SessionLineage.Node, of later: SessionLineage.Node) -> Bool {
        let progress: Set<String> = [
            "alignment_levels", "alignment_complete", "alignment_bin", "alignment_bin_passes", "aberration_fit"]
        func levels(_ node: SessionLineage.Node) -> Int { node.parameters["alignment_levels"].flatMap(Int.init) ?? 0 }
        return later.recorded >= earlier.recorded && later.frame == earlier.frame && levels(later) >= levels(earlier)
            && earlier.parameters.allSatisfy { progress.contains($0.key) || later.parameters[$0.key] == $0.value }
    }

    private static func onlySaved(_ pictures: [SessionResultDescriptor], id: String, node: SessionLineage.Node?,
                                  inForce: InForce, changes: [FinishedResult.Change]) -> FinishedResult {
        let saved = pictures.map { savedPicture($0, inForce: inForce) }
        let first = pictures[0]
        let mode = AnalysisMode.owningResult(productKind: first.kind)
        return FinishedResult(
            id: id, mode: mode, title: mode?.resultTitle ?? first.displayName, caption: first.displayName,
            extent: extent(of: first), step: node?.id, finished: node?.recorded, isHeld: false, savedPictures: saved,
            // Its first picture is all there is to see, so what changed about that picture is said with the run's changes.
            changes: changes + saved[0].changes)
    }

    static func extent(of picture: SessionResultDescriptor) -> FinishedResult.Extent {
        if picture.provenance["scan_region"] != nil { return .region }
        for scope in ACOMRunScope.allCases where picture.kind.hasPrefix("acom_\(scope.resultQualifier)_") {
            return FinishedResult.Extent(scope)
        }
        return .wholeScan
    }

    static func savedPicture(_ picture: SessionResultDescriptor, inForce: InForce) -> FinishedResult.SavedPicture {
        var changes: [FinishedResult.Change] = []
        // Only what turns with the frame: ε_xx, ε_yy and ε_xy, and the direction of a deflection. A lattice rotation, a residual
        // and a magnitude are the same in every frame; iDPC is not, and records none (`unrecordedCalibration`).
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
           frame.keys.contains(where: { picture.provenance[$0] != frame.now[$0] }) {
            changes.append(.pictureRotation)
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
        return FinishedResult.SavedPicture(descriptor: picture, changes: changes,
                                           unrecordedCalibration: unrecordedCalibration(ofKind: picture.kind))
    }

    /// What a picture of this kind is drawn with beyond what its run or its own record says. Its run is judged by the origin
    /// alone (DPC) or by none (detected disks), and these pictures apply more than that when they are drawn.
    private static func unrecordedCalibration(ofKind kind: String) -> String? {
        switch kind {
        case "idpc_phase": "scan rotation, Q scale or voltage"   // integrated after the rotation, in rad
        case "idpc_qualitative": "scan rotation"
        case "dpc_magnitude_mrad": "Q scale or voltage"
        case "bragg_vector_map": "origin or ellipse"
        default: nil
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
