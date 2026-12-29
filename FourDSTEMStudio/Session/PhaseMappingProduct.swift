//
//  PhaseMappingProduct.swift
//  Role: owns the vector-matched phase-mapping result and its run controls —
//        the phase list, the two Core settings structs, the map, and what the
//        map was actually run with. Mirrors `DiffractionGroupsProduct`'s seam:
//        `AppState+PhaseMapping.swift` is the only writer; views read
//        `phaseMapping.…` directly, with no forwarding properties on AppState.
//
//  Method: Thronsen et al., Ultramicroscopy 255 (2024) 113861, CC BY 4.0 —
//  implemented from the published description; their repository has no licence
//  and is not used. The matcher is DiffractoKit's `DiffractoOrientation/PhaseVectorMatching.swift`.
//
//  Step 3 of archived `docs/v3-features.md#vector-matching` — scoring this
//  against their published ground truth — has not run, so
//  `quantitativeStatus` below is `exploratory`; every export names the method
//  and its citation (`method`, `method_citation`).
//

import Foundation
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
#endif
import Observation
import simd
import DiffractoOrientation

/// One phase the user put in the list: a structure model, its role, and the
/// beam direction to sample it along.
///
/// It holds a `CrystalModel` rather than a bare `Crystal` so an imported CIF
/// arrives with its id, display name, source and content fingerprint already
/// attached — the same object ACOM's phase picker uses, which is what lets one
/// import serve both rooms.
package struct PhaseMappingSlot: Identifiable, Sendable, Equatable {
    package var model: CrystalModel
    /// Exactly one slot in the list is the matrix. It is stated, never
    /// inferred: which phase is the bulk is knowledge about the specimen.
    package var isMatrix: Bool
    /// Beam direction in lattice indices. Real-space, so [001] of a monoclinic
    /// cell is not the Cartesian z — see `PhaseReferenceLibrary.cartesianZoneAxis`.
    package var u: Int, v: Int, w: Int
    /// The orientation relationship to the matrix, kept as the user typed it —
    /// one field fits the inspector, and "(002) ∥ (200)" is how a paper
    /// states an OR, not a pre-parsed pair. Empty (the default) is free: no
    /// constraint on the in-plane rotation.
    package var orientationRelationshipText: String = ""
    /// This phase's excitation slab (Å⁻¹), or nil for the library's global value.
    /// Thronsen et al. use 0.300 for θ′ and 0.030 for T1 in one run; one global
    /// field cannot hold both (B1 reproduction, 2026-09-28).
    package var excitationSlabInvAngstrom: Double?
    /// The slot's own identity. Not the CIF's: the same structure can sit in the
    /// list twice, once per zone axis (θ′ edge-on [100] and face-on [001]), and
    /// keying slots by `model.id` made the second one collide silently.
    package var slotID = UUID()

    package var id: String { slotID.uuidString }
    package var zoneAxis: SIMD3<Int> { SIMD3(u, v, w) }
    package var zoneAxisText: String { "[\(u) \(v) \(w)]" }
    /// `orientationRelationshipText` parsed, or empty when it does not parse.
    /// The caller that needs to tell "empty" from "malformed" reads the text
    /// itself; this is for the two places that only want the constraint.
    package var orientationRelationships: [OrientationRelationship] {
        Self.parseOrientationRelationships(orientationRelationshipText) ?? []
    }

    /// The structure alone — id and content fingerprint — for the checks that
    /// ask "is this still the same crystal": not the zone axis (a fit writes
    /// it), not the flags.
    package var matrixIdentity: String { "\(model.id)|\(model.contentFingerprint)" }

    /// Identity for staleness. `contentFingerprint` is what distinguishes two
    /// CIFs that share an id, which `CrystalModel` already records.
    package var signature: String {
        "\(model.id)|\(model.contentFingerprint)|\(isMatrix ? "m" : "c")|\(u),\(v),\(w)"
            + "|\(orientationRelationshipText)|\(excitationSlabInvAngstrom.map { String($0) } ?? "global")"
            // A typed relationship stands for its variants since #342: a map made before reads stale.
            + (orientationRelationshipText.isEmpty ? "" : "|variants")
    }

    package init(model: CrystalModel, isMatrix: Bool, u: Int, v: Int, w: Int,
                 orientationRelationshipText: String = "", excitationSlabInvAngstrom: Double? = nil) {
        self.model = model
        self.isMatrix = isMatrix
        self.u = u; self.v = v; self.w = w
        self.orientationRelationshipText = orientationRelationshipText
        self.excitationSlabInvAngstrom = excitationSlabInvAngstrom
    }

    /// "0 1 0", "0,1,0", "[010]" or "0 -1 2" — three integers however a
    /// crystallographer happens to write them. Nil when it is not three
    /// integers, so the caller can keep the last valid axis instead of
    /// silently becoming [0 0 0], which names no direction.
    package nonisolated static func parseZoneAxis(_ text: String) -> SIMD3<Int>? {
        let cleaned = text.replacingOccurrences(of: "[", with: " ")
            .replacingOccurrences(of: "]", with: " ")
            .replacingOccurrences(of: ",", with: " ")
        var fields = cleaned.split(whereSeparator: \.isWhitespace).map(String.init)
        // "010" and "0-12": single-token forms, one signed digit each.
        if fields.count == 1, let only = fields.first, only.count >= 3 {
            var split: [String] = []
            var current = ""
            for ch in only {
                if ch == "-" { if !current.isEmpty { split.append(current) }; current = "-" }
                else if ch.isNumber { current.append(ch); split.append(current); current = "" }
                else { return nil }
            }
            guard current.isEmpty else { return nil }
            fields = split
        }
        guard fields.count == 3 else { return nil }
        let values = fields.compactMap(Int.init)
        guard values.count == 3 else { return nil }
        return SIMD3(values[0], values[1], values[2])
    }

    /// Grammar: pairs "A ∥ B" separated by "," or ";" — ∥, ||, // or | all
    /// accepted as the parallel sign, A this phase's vector and B the
    /// matrix's, each a plane "(hkl)" (parens optional, `parseZoneAxis`
    /// rules inside) or a direction "[uvw]" (brackets required). Empty or
    /// whitespace is `[]`, not a refusal — a string field is used because one
    /// field fits the inspector and "(002) ∥ (200)" is how a paper writes it.
    package nonisolated static func parseOrientationRelationships(_ text: String) -> [OrientationRelationship]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var out: [OrientationRelationship] = []
        for rawPair in trimmed.split(whereSeparator: { $0 == "," || $0 == ";" }) {
            guard let pair = parseOneOrientationPair(String(rawPair)) else { return nil }
            out.append(pair)
        }
        return out
    }

    /// Longest signs first, so "||" is not read as a lone "|" cut short.
    private nonisolated static let orientationParallelSigns = ["∥", "||", "//", "|"]

    private nonisolated static func parseOneOrientationPair(_ text: String) -> OrientationRelationship? {
        let s = text.trimmingCharacters(in: .whitespaces)
        for sign in orientationParallelSigns {
            guard let range = s.range(of: sign) else { continue }
            let lhs = String(s[s.startIndex..<range.lowerBound])
            let rhs = String(s[range.upperBound...])
            guard let candidate = parseOrientationVector(lhs),
                  let matrix = parseOrientationVector(rhs) else { return nil }
            return OrientationRelationship(candidate: candidate, matrix: matrix)
        }
        return nil
    }

    /// "[uvw]" (brackets required) is a direction; "(hkl)", or bare "hkl"
    /// with parens optional, is a plane. Either way the three integers
    /// inside parse by `parseZoneAxis`'s own rules.
    private nonisolated static func parseOrientationVector(_ text: String) -> LatticeVector? {
        let s = text.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        if s.hasPrefix("[") {
            guard s.hasSuffix("]") else { return nil }
            guard let v = parseZoneAxis(String(s.dropFirst().dropLast())) else { return nil }
            return .direction(v)
        }
        if s.hasPrefix("(") {
            guard s.hasSuffix(")") else { return nil }
            guard let v = parseZoneAxis(String(s.dropFirst().dropLast())) else { return nil }
            return .plane(v)
        }
        guard let v = parseZoneAxis(s) else { return nil }
        return .plane(v)
    }

    package static func == (lhs: PhaseMappingSlot, rhs: PhaseMappingSlot) -> Bool {
        lhs.signature == rhs.signature && lhs.model.displayName == rhs.model.displayName
    }
}

extension PhaseMappingSlot {
    /// The matrix picker's row text for each slot, in list order. A name that
    /// occurs once stays bare (the Phases rows above already show the zone
    /// axis); a name shared by two slots — one structure at two zone axes,
    /// the Al–Mg–Si preset's two β″ — gets its zone axis appended, and a
    /// name AND axis shared (which `runRefusal` refuses to run) gets a
    /// running number, so no two rows ever read the same (drive 2026-09-30).
    package static func pickerLabels(_ slots: [PhaseMappingSlot]) -> [String] {
        let byName = Dictionary(grouping: slots, by: { $0.model.displayName })
        let withAxis = slots.map { slot -> String in
            let name = slot.model.displayName
            return (byName[name]?.count ?? 0) > 1 ? "\(name) \(slot.zoneAxisText)" : name
        }
        var seen: [String: Int] = [:]
        let totals = Dictionary(withAxis.map { ($0, 1) }, uniquingKeysWith: +)
        return withAxis.map { label in
            guard (totals[label] ?? 0) > 1 else { return label }
            seen[label, default: 0] += 1
            return "\(label) #\(seen[label]!)"
        }
    }
}

/// Which picture of the finished phase mapping fills the result pane, and the
/// one button that moves between them. The map, the objects picture and the
/// match distance are all computed by the run; each is published to the pane
/// from what is already held, so switching recomputes nothing. Before this
/// there was a way to each of the other two and no way back to the map except
/// Map Phases again (drive 2026-09-30).
package enum PhaseResultPicture: Sendable, Equatable {
    case phaseMap, objects, distance
    /// The orientation map of one phase (IPF-Z), from a run from the structures (#293) or a grains run (#252).
    case orientation
    /// A grains run's reliability map (#252): how far each position's winner is ahead of the best other phase.
    case reliability

    /// The product kind of each picture.
    package var productKind: String {
        switch self {
        case .phaseMap: "phase_map"
        case .objects: "precipitate_objects"
        case .distance: "phase_match_distance"
        case .orientation: "phase_orientation_ipf_z"
        case .reliability: "phase_reliability"
        }
    }

    package init?(productKind: String?) {
        switch productKind {
        case "phase_map": self = .phaseMap
        case "precipitate_objects": self = .objects
        case "phase_match_distance": self = .distance
        case "phase_orientation_ipf_z": self = .orientation
        case "phase_reliability": self = .reliability
        default: return nil
        }
    }

    /// What the button that owns `picture` (Show Objects, Show Match Distance)
    /// reads and does now: its own picture, or — when that picture is already
    /// the one on screen — "Show Phase Map", the way back.
    package struct Control: Sendable, Equatable {
        package let title: String
        package let systemImage: String
        package let target: PhaseResultPicture
    }

    package static func control(owning picture: PhaseResultPicture,
                                displayedKind: String?) -> Control {
        if picture != .phaseMap, PhaseResultPicture(productKind: displayedKind) == picture {
            return Control(title: "Show Phase Map",
                           systemImage: "square.grid.3x3.topleft.filled", target: .phaseMap)
        }
        switch picture {
        case .phaseMap: return Control(title: "Show Phase Map",
                                       systemImage: "square.grid.3x3.topleft.filled", target: .phaseMap)
        case .objects: return Control(title: "Show Objects",
                                      systemImage: "circle.hexagongrid", target: .objects)
        case .distance: return Control(title: "Show Match Distance",
                                       systemImage: "ruler", target: .distance)
        case .orientation: return Control(title: "Show Orientation",
                                          systemImage: "cube.transparent", target: .orientation)
        case .reliability: return Control(title: "Show Reliability",
                                          systemImage: "checkmark.seal", target: .reliability)
        }
    }
}

/// Two small pure functions the classifier picker needs
/// (`UI/PhaseMappingSettings.swift`) and `AppState+PhaseMapping.swift`'s
/// provenance writer needs — kept here, in Session, so both are testable
/// without a view or a running app
/// (archived `docs/v3-features.md#precipitate-classification` §2 step "wire").
package enum PhaseMappingRuleDefaults {
    /// What the picker sets `PhaseReferenceSettings.minimumIntensityFraction`
    /// to when the classifier rule changes — a UI DEFAULT applied once, not
    /// a constraint `PhaseReferenceLibrary` itself enforces, so the user can
    /// still edit the field afterwards. `.knownVariants` (Thronsen et al.'s
    /// own rule, `PhaseVectorMatching.swift` "The known-variants rule"):
    /// every surviving vector is scored, unranked by intensity, so a floor
    /// only discards information the argmin needs — 0. `.search`: the
    /// shipped default, read from `PhaseReferenceSettings` itself rather
    /// than copied as a literal, so the two can never drift apart.
    package static func minimumIntensityFraction(
        for rule: PhaseVectorSettings.ClassificationRule
    ) -> Double {
        switch rule {
        case .knownVariants: return 0
        case .search: return PhaseReferenceSettings().minimumIntensityFraction
        }
    }

    /// Additive sidecar-provenance keys for `matching.classificationRule`.
    /// Empty for `.search`, so `AppState+PhaseMapping.swift`'s hand-written
    /// `phaseProvenance` dictionary is BYTE-IDENTICAL to before this session
    /// for the shipped default (checked by
    /// `PhaseMapObjectsWiringTests`); `.knownVariants` contributes the three
    /// keys `PhaseVectorSettings.classificationRule`'s own doc comment named
    /// as not-yet-carried into that dictionary, plus the evidence guard's.
    package static func provenanceAdditions(for matching: PhaseVectorSettings) -> [String: String] {
        guard matching.classificationRule == .knownVariants else { return [:] }
        return [
            "classification_rule": "known_variants",
            "residual_cutoff_inv_angstrom": String(format: "%.4g", matching.residualCutoffInvAngstrom),
            "direct_matrix_maximum_vectors": String(matching.directMatrixMaximumVectors),
            // The evidence guard (Gate D 2026-09-23): a saved map records
            // whether it was guarded.
            "known_variants_minimum_specific_reflections":
                String(matching.knownVariantsMinimumSpecificReflections),
        ]
    }
}

/// Where the orientations of the phases come from (mac4DSTEM#184).
package enum PhaseOrientationSource: String, Sendable, Equatable, CaseIterable, Codable {
    /// Found from the structures alone: the matrix orientation of every position, then each candidate's orientations
    /// searched and its relationship to the matrix learned (DiffractoKit `mapFromStructures`). No zone axis is typed.
    case structures
    /// The zone axes typed in the phase list (Thronsen et al.'s vector matching against a reference library).
    case typedZones
    /// "Grains and phases (no matrix)" (mac4DSTEM#252): every position matched against each phase's templates, the best phase
    /// wins with ASTAR's reliability (DiffractoKit `BestPhaseMatching`). No phase is a matrix; for grains of several phases.
    case grains

    /// Whether the run treats one phase as the matrix (the two "Matrix with precipitates" sources).
    package var hasMatrix: Bool { self != .grains }

    /// The sources the window, the door and a reopened session offer: grains only while its method is offered.
    package static var offered: [PhaseOrientationSource] {
        allCases.filter { $0 != .grains || PhaseMappingMethod.offered.contains(.grainsAndPhases) }
    }
}

/// The method the Phases section offers (mac4DSTEM#252): a matrix with precipitates in it, or grains of several phases.
package enum PhaseMappingMethod: String, Sendable, Equatable, CaseIterable {
    case matrixWithPrecipitates
    case grainsAndPhases

    package var title: String {
        switch self {
        case .matrixWithPrecipitates: "Matrix with precipitates"
        case .grainsAndPhases: "Grains and phases (no matrix)"
        }
    }

    /// The methods the Phases section offers. Grains and phases is held back in 5.4.0: on Thronsen A it left 95.8 % not
    /// indexed and found no Al (mac4DSTEM#468). The code and its tests stay; add it back here when #468 is fixed.
    package static let offered: [PhaseMappingMethod] = [.matrixWithPrecipitates]
}

/// A rectangle of the scan, in scan pixels from the top left, that a structures run is restricted to (#332): a setting is tried on
/// a few hundred positions before the whole scan is mapped. DiffractoKit gives those positions the numbers of the scan cut to it.
package struct PhaseMapRegion: Sendable, Equatable {
    package let x: Int, y: Int, width: Int, height: Int

    package init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }

    package var positionCount: Int { width * height }
    package var text: String { "x \(x), y \(y), \(width) × \(height) positions" }

    /// Which positions of a scan it holds, row-major; nil when it is empty or reaches outside the scan.
    package func positions(scanWidth: Int, scanHeight: Int) -> [Bool]? {
        guard x >= 0, y >= 0, width > 0, height > 0, width <= scanWidth - x, height <= scanHeight - y else { return nil }
        var chosen = [Bool](repeating: false, count: scanWidth * scanHeight)
        for row in y..<(y + height) { for column in x..<(x + width) { chosen[row * scanWidth + column] = true } }
        return chosen
    }
}

@Observable
@MainActor
package final class PhaseMappingProduct {

    // Explicit so the default initializer is `package` (synthesized ones are internal).
    package nonisolated init() {}

    // MARK: Run controls (another dataset resets them: `resetSettingsForNewDataset`)

    /// The phase list. Empty is the honest starting state: this method cannot
    /// guess a specimen's phases, and a pre-seeded aluminium would be a guess
    /// wearing the look of a default.
    package var phases: [PhaseMappingSlot] = []
    package var reference = PhaseReferenceSettings()
    package var matching = PhaseVectorSettings()
    /// Where the orientations come from. Found from the structures unless the user types zone axes.
    package var orientationSource: PhaseOrientationSource = .structures
    /// The method the Phases section shows: grains for the grains source, else a matrix with precipitates. Choosing the matrix
    /// method from grains goes back to the orientations found from the structures (the typed zones are its Advanced switch).
    package var method: PhaseMappingMethod {
        get { orientationSource == .grains ? .grainsAndPhases : .matrixWithPrecipitates }
        set {
            switch newValue {
            case .grainsAndPhases: orientationSource = .grains
            case .matrixWithPrecipitates: if orientationSource == .grains { orientationSource = .structures }
            }
        }
    }
    /// A grains run: the reliability (0 to 100, ASTAR's) a position's winner needs to be drawn as that phase; below it the
    /// position is not indexed. A reading of the held run, not a setting of it: moving it redraws without matching again.
    package var grainsReliableAbove: Double = GrainsPhaseRun.defaultReliableAbove {
        didSet { if grainsReliableAbove != oldValue { applyGrainsReliability() } }
    }
    /// A structures run: the excitation slab (Å⁻¹) of a candidate phase that has none of its own. One default for every
    /// phase; a thin plate or needle needs more, and that is the phase's own field (the measurements behind the
    /// value are on mac4DSTEM#184).
    /// py4DSTEM's own value for orientation matching: `sigma_excitation_error` 0.02 Å⁻¹ counted out to
    /// `tol_excitation_error_mult` 3 (py4DSTEM 0.14.19, `crystal_ACOM.py`, `orientation_plan` and `match_orientations`).
    package nonisolated static let structuresExcitationSlabDefault = 0.06
    /// A structures run: fit the detector's stretch and scale on the matrix disks and take them out of the disk positions before
    /// the matrix disks are removed (DiffractoKit#282). Off, as in the kit, until it is measured on real scans.
    package var fitsMatrixDistortion = false

    // MARK: Result

    package private(set) var map: PhaseMap?
    /// The top few zone-axis fits from the last `findMatrixZoneAxis`, one per
    /// symmetry-equivalent family (#341), so the panel can show the
    /// runners-up. Cleared with the dataset, like the map.
    package private(set) var zoneAxisFits: [PhaseVectorMatcher.ZoneAxisFit] = []
    /// The Q scale and calibration `zoneAxisFits` were computed under, written
    /// with them and cleared with them (S4: the list used to outlive a
    /// calibration change and read as current).
    package private(set) var zoneAxisRun: ZoneAxisRun?

    package func setZoneAxisFits(_ fits: [PhaseVectorMatcher.ZoneAxisFit], ranWith run: ZoneAxisRun) {
        zoneAxisFits = fits
        zoneAxisRun = run
    }

    /// The structure of the phase marked as the matrix now, or "" when none is
    /// (`PhaseMappingSlot.matrixIdentity`).
    package var matrixIdentity: String {
        phases.first(where: \.isMatrix)?.matrixIdentity ?? ""
    }

    /// What a typed run ignores of this phase's relationship to the matrix, or nil (#357).
    package func relationshipWarning(for slot: PhaseMappingSlot) -> String? {
        guard orientationSource == .typedZones, !slot.isMatrix, let matrix = phases.first(where: \.isMatrix) else { return nil }
        return OrientationRelationshipVariants.unusedPairsWarning(
            slot.orientationRelationships, candidate: slot.model.structure, candidateZone: slot.zoneAxis,
            matrix: matrix.model.structure, matrixZone: matrix.zoneAxis)
    }

    /// Why the shown zone-axis list must not be offered against the live
    /// calibration, or nil. The list is dropped, not recomputed: only a rerun
    /// answers for the new scale.
    package func zoneAxisStaleness(currentInvAngstromPerPixel q: Double,
                                   currentCalibration: CalibrationStamp) -> String? {
        guard !zoneAxisFits.isEmpty else { return nil }
        return zoneAxisRun?.staleness(
            currentInvAngstromPerPixel: q, currentCalibration: currentCalibration,
            currentMatrixPhase: matrixIdentity,
            currentMatrixToleranceInvAngstrom: matching.matrixToleranceInvAngstrom)
    }
    /// Everything needed to say what produced `map`, and to tell whether the
    /// live controls have moved since.
    package private(set) var lastRun: RunRecord?
    /// The reference library `lastRun` was made with, kept so the claimed-disks
    /// overlay does not rebuild it (seconds) every time its layer is created.
    /// One pair: it dies with the run (`publish` replaces it, `clear` drops
    /// it). nil when a run was published without one.
    package private(set) var lastLibrary: PhaseReferenceLibrary?
    /// What a run from the structures found beside the map: the matrix orientations, the learned relationships, the
    /// free-search verdicts. nil for a typed-zones run. It dies with the run, as the library does.
    package private(set) var lastStructureRun: StructurePhaseMapping?
    /// Which positions the structures run looked at and why it called no phase; nil for the other sources.
    package var runDetail: PhaseMapPresentation.RunDetail? { lastStructureRun.map { PhaseMapPresentation.RunDetail($0) } }
    /// What a grains run found (#252): every position's best phase, its reliability and orientation. The map is read from it at
    /// `grainsReliableAbove`. nil for the other sources; it dies with the run.
    package private(set) var lastGrainsRun: GrainsPhaseRun?
    /// The phase list and settings of the run behind `map`, with the text of its CIFs, whatever the controls say now: what the session
    /// file keeps beside the map (#576).
    @ObservationIgnored package private(set) var lastSetup: PhaseSetupRecord?
    /// The phase whose orientation map "Show Orientation" draws (an index into the phase list); nil is the first candidate.
    /// A display choice, not a setting of the run: it is not part of the run's identity and survives a new run while the
    /// phase stays in the list.
    package var orientationPhase: Int?

    package struct RunRecord: Sendable, Equatable {
        package init(phaseSignature: String, reference: PhaseReferenceSettings,
                     matching: PhaseVectorSettings, libraryEntryCount: Int,
                     matrixEntryIndex: Int, matrixInPlaneDegrees: Double,
                     worstChanceMatchPercent: Double, invAngstromPerPixel: Double,
                     qScaleIsPhysical: Bool, peakCount: Int,
                     calibration: CalibrationStamp, libraryKMaxInvAngstrom: Double? = nil,
                     orientationSource: PhaseOrientationSource = .typedZones, learnedRelationships: [String] = [],
                     excitationSlabs: [String] = [], region: PhaseMapRegion? = nil,
                     fitsMatrixDistortion: Bool = false, matrixDistortion: String? = nil) {
            self.region = region
            self.fitsMatrixDistortion = fitsMatrixDistortion
            self.matrixDistortion = matrixDistortion
            self.orientationSource = orientationSource
            self.learnedRelationships = learnedRelationships
            self.excitationSlabs = excitationSlabs
            self.phaseSignature = phaseSignature
            self.reference = reference
            self.libraryKMaxInvAngstrom = libraryKMaxInvAngstrom ?? reference.kMaxInvAngstrom
            self.matching = matching
            self.libraryEntryCount = libraryEntryCount
            self.matrixEntryIndex = matrixEntryIndex
            self.matrixInPlaneDegrees = matrixInPlaneDegrees
            self.worstChanceMatchPercent = worstChanceMatchPercent
            self.invAngstromPerPixel = invAngstromPerPixel
            self.qScaleIsPhysical = qScaleIsPhysical
            self.peakCount = peakCount
            self.calibration = calibration
        }

        package var phaseSignature: String
        /// Where the run's orientations came from.
        package var orientationSource: PhaseOrientationSource
        /// A structures run: one line per candidate phase on the relationship it learned (or that it learned none).
        package var learnedRelationships: [String]
        /// A structures run: each candidate phase with the excitation slab it was searched with, Å⁻¹ ("name: 0.05").
        package var excitationSlabs: [String]
        /// The rectangle of the scan the run covered; nil for the whole scan. Outside it the map says nothing.
        package var region: PhaseMapRegion?
        /// A structures run: whether it took the fitted detector distortion out of the disk positions, and what it fitted
        /// (`matrixDistortionText`; nil when nothing could be fitted or it was off).
        package var fitsMatrixDistortion: Bool
        package var matrixDistortion: String?
        /// The reference settings as the panel held them; `isStale` compares these with the live ones.
        package var reference: PhaseReferenceSettings
        /// The k range (Å⁻¹) the library was built to: the detector's reach from the reference origin, at most
        /// `reference.kMaxInvAngstrom` (`AppState.phaseLibraryKMax`).
        package var libraryKMaxInvAngstrom: Double
        package var matching: PhaseVectorSettings
        package var libraryEntryCount: Int
        package var matrixEntryIndex: Int
        package var matrixInPlaneDegrees: Double
        /// Chance-match fraction of the densest candidate entry, as a
        /// percentage. The number that says whether a match carries
        /// information — see `PhaseOrientationReference.chanceMatchFraction`.
        package var worstChanceMatchPercent: Double
        package var invAngstromPerPixel: Double
        package var qScaleIsPhysical: Bool
        package var peakCount: Int
        /// The origin and ellipse the run calibrated its Bragg vectors with.
        /// Always recorded: `lastRun` is memory-only and cleared on every load,
        /// so no run exists that predates the stamp.
        package var calibration: CalibrationStamp

        /// Why the claimed-disks overlay must not be drawn against this run,
        /// or nil. The overlay re-calibrates the raw peaks with the CURRENT
        /// calibration and replays the matcher's pairing against this run's
        /// entry; if the Q scale, the origin or the ellipse differs from what
        /// the run used, the rings would answer a different question than the
        /// map's colours (Fable review of aa920d0, 2026-09-30: only Q was
        /// compared). Pure, so the comparison is unit-tested.
        package func claimsRefusal(currentInvAngstromPerPixel q: Double,
                                   currentCalibration: CalibrationStamp) -> String? {
            guard abs(q - invAngstromPerPixel) <= 1e-12 * max(1, abs(invAngstromPerPixel)) else {
                return "Q calibration changed since the map — run again"
            }
            guard calibration == currentCalibration else {
                return "Origin or ellipse changed since the map — run again"
            }
            return nil
        }
    }

    /// The claimed-disks overlay's task key for the calibration. The quick
    /// stamp cannot tell two origin fits apart that share a mean origin and map
    /// dimensions (Measure Origin again, Constant then Plane, no Clear in
    /// between), yet `BraggVectors.calibrated` re-centres every position on
    /// `fittedX/Y`. The arrays themselves join the key: Swift compares equal
    /// buffers by identity first, so an unchanged calibration costs O(1) per
    /// SwiftUI body pass where a digest would walk both maps.
    package struct CalibrationKey: Equatable {
        package var quick: CalibrationStamp
        package var fittedX: [Float]?
        package var fittedY: [Float]?

        package nonisolated init(calibration: Calibration, referenceOrigin: (x: Float, y: Float)) {
            quick = CalibrationStamp(calibration: calibration, referenceOrigin: referenceOrigin,
                                     includeMapDigest: false)
            fittedX = calibration.origin?.fittedX
            fittedY = calibration.origin?.fittedY
        }
    }

    /// What a Find Matrix Zone Axis ranking was computed under.
    package struct ZoneAxisRun: Sendable, Equatable {
        package var invAngstromPerPixel: Double
        package var calibration: CalibrationStamp
        /// The matrix phase the axes were fitted for (`PhaseMappingSlot.matrixIdentity`:
        /// the structure, not its zone axis — the fit itself writes the winner
        /// into the slot's axis, which must not read as "changed").
        package var matrixPhase: String
        /// The tolerance the sweep scored with (`fitZoneAxis`: `matrixToleranceInvAngstrom`).
        package var matrixToleranceInvAngstrom: Double

        package init(invAngstromPerPixel: Double, calibration: CalibrationStamp,
                     matrixPhase: String, matrixToleranceInvAngstrom: Double) {
            self.invAngstromPerPixel = invAngstromPerPixel
            self.calibration = calibration
            self.matrixPhase = matrixPhase
            self.matrixToleranceInvAngstrom = matrixToleranceInvAngstrom
        }

        package func staleness(currentInvAngstromPerPixel q: Double,
                               currentCalibration: CalibrationStamp,
                               currentMatrixPhase: String,
                               currentMatrixToleranceInvAngstrom tolerance: Double) -> String? {
            guard abs(q - invAngstromPerPixel) <= 1e-12 * max(1, abs(invAngstromPerPixel)) else {
                return "The Q scale changed since this ranking — fit again"
            }
            guard calibration == currentCalibration else {
                return "The origin or ellipse changed since this ranking — fit again"
            }
            guard matrixPhase == currentMatrixPhase else {
                return "The matrix phase changed since this ranking — fit again"
            }
            guard abs(tolerance - matrixToleranceInvAngstrom) <= 1e-12 * max(1, abs(matrixToleranceInvAngstrom)) else {
                return "The matrix removal tolerance changed since this ranking — fit again"
            }
            return nil
        }
    }

    /// The part of `Calibration` that moves Bragg-vector positions before
    /// matching (`BraggVectors.calibrated`): the reference origin, the ellipse
    /// and, when they are used, the per-position origin maps. Q is compared
    /// separately (`RunRecord.invAngstromPerPixel`). There was no such
    /// fingerprint in the code to reuse.
    package nonisolated struct CalibrationStamp: Sendable, Equatable, Codable {
        package var originX: Float
        package var originY: Float
        /// a, b, theta — empty when the calibration has no valid ellipse.
        package var ellipse: [Double]
        /// Size and FNV-1a digest of the fitted origin maps; nil when there are none.
        package var originMaps: OriginMapsStamp?

        package nonisolated struct OriginMapsStamp: Sendable, Equatable, Codable {
            package var width: Int, height: Int, count: Int
            package var digest: UInt64
        }

        /// `includeMapDigest: false` is for a SwiftUI task key, which is
        /// evaluated on every body pass; the digest walks both maps.
        package nonisolated init(calibration: Calibration, referenceOrigin: (x: Float, y: Float),
                                 includeMapDigest: Bool = true) {
            originX = referenceOrigin.x
            originY = referenceOrigin.y
            ellipse = calibration.hasEllipse
                ? [calibration.ellipseA ?? 0, calibration.ellipseB ?? 0, calibration.ellipseTheta ?? 0] : []
            if let maps = calibration.origin {
                var hash: UInt64 = 0xcbf29ce484222325
                if includeMapDigest {
                    for value in maps.fittedX + maps.fittedY {
                        hash = (hash ^ UInt64(value.bitPattern)) &* 0x100000001b3
                    }
                }
                originMaps = OriginMapsStamp(width: maps.width, height: maps.height,
                                             count: maps.fittedX.count, digest: hash)
            } else {
                originMaps = nil
            }
        }
    }

    /// Identity of the current phase list, ORDER-DEPENDENT. The science does
    /// not depend on the order, but the colour a phase is drawn in does:
    /// `PhaseMapPresentation.color` is by list position, the legend keeps the
    /// positions of the run and the phase list shows the current ones. With a
    /// sorted signature, removing a phase and adding it back at the end left
    /// `isStale` false while the list swatch and the legend swatch for that
    /// phase disagreed. A moved phase now reads as stale, which is the
    /// truthful state: the list no longer reads as the legend.
    package var phaseSignature: String {
        // Typed zones keep the signature they always had; a structures run is told apart by its prefix.
        // A grains run has no matrix: the slots' matrix marks are not part of what it ran with.
        switch orientationSource {
        case .typedZones: phases.map(\.signature).joined(separator: ";")
        case .structures: "structures;" + phases.map(\.signature).joined(separator: ";")
        case .grains: "grains;" + phases.map { "\($0.model.id)|\($0.model.contentFingerprint)" }.joined(separator: ";")
        }
    }

    package var isStale: Bool {
        guard let lastRun else { return false }
        return lastRun.phaseSignature != phaseSignature
            || lastRun.reference != reference
            || lastRun.matching != matching
            || (orientationSource == .structures && lastRun.fitsMatrixDistortion != fitsMatrixDistortion)
    }

    /// Why the run button is not available, in one sentence, or nil.
    /// Stated here rather than in the view so the same words reach the
    /// keyboard path and the toolbar button.
    package var runRefusal: String? {
        if orientationSource == .grains { return grainsRunRefusal }
        let matrices = phases.filter(\.isMatrix).count
        if phases.isEmpty { return "Add the matrix phase and at least one precipitate phase." }
        if matrices == 0 { return "Mark one phase as the matrix." }
        if matrices > 1 { return "Exactly one phase can be the matrix; \(matrices) are marked." }
        if phases.count < 2 { return "Add a candidate phase to look for." }
        for slot in phases where !slot.model.isUsable {
            return "\(slot.model.displayName) has validation issues and cannot be used."
        }
        if orientationSource == .structures {
            // A structure is looked for once, at every orientation: a second copy has nothing to add.
            for (i, slot) in phases.enumerated() {
                if phases[..<i].contains(where: { $0.model.id == slot.model.id
                    && $0.model.contentFingerprint == slot.model.contentFingerprint }) {
                    return "\(slot.model.displayName) is in the list twice; its orientations are found from the structure, so one copy is enough."
                }
            }
            return nil
        }
        if phases.contains(where: { $0.zoneAxis == SIMD3(0, 0, 0) }) {
            return "A zone axis of [0 0 0] names no direction."
        }
        // The same structure twice is allowed (one slot per zone axis); twice at the
        // same zone axis is the same reference twice, which can only split its votes.
        for (i, slot) in phases.enumerated() {
            if phases[..<i].contains(where: { $0.model.id == slot.model.id
                && $0.model.contentFingerprint == slot.model.contentFingerprint && $0.zoneAxis == slot.zoneAxis }) {
                return "\(slot.model.displayName) is in the list twice at \(slot.zoneAxisText); give each copy its own zone axis."
            }
        }
        return nil
    }

    /// A grains run's refusal: two phases or more, each usable and each structure once. A matrix mark is ignored.
    private var grainsRunRefusal: String? {
        if phases.count < 2 { return "Add at least two phases; with one, the Orientation room maps its grains." }
        for slot in phases where !slot.model.isUsable {
            return "\(slot.model.displayName) has validation issues and cannot be used."
        }
        for (i, slot) in phases.enumerated() {
            if phases[..<i].contains(where: { $0.model.id == slot.model.id
                && $0.model.contentFingerprint == slot.model.contentFingerprint }) {
                return "\(slot.model.displayName) is in the list twice; every orientation of a phase is matched, so one copy is enough."
            }
        }
        return nil
    }

    /// Change the phase with this id, if it is still in the list. Deferred
    /// writes (`PendingEdits` flushes a field's closure as it was at the last
    /// keystroke) must name a phase by its stable id: a list position captured
    /// then names a different phase once an earlier one has been removed.
    /// Returns whether the phase was found.
    @discardableResult
    package func updatePhase(id: String, _ change: (inout PhaseMappingSlot) -> Void) -> Bool {
        guard let i = phases.firstIndex(where: { $0.id == id }) else { return false }
        change(&phases[i])
        return true
    }

    /// The one rule for adding a phase (moved out of AppState 2026-09-28): the first
    /// phase in an empty list becomes the matrix, since a list with phases and no
    /// matrix cannot run. A structure already in the list is added again, because
    /// one structure seen along two zone axes is two phases (θ′ edge-on [100] and
    /// face-on [001]); until its zone axis differs, `runRefusal` says so. Before
    /// 2026-09-28 the second add was skipped without a word. Returns whether the
    /// structure was already in the list.
    @discardableResult
    package func add(_ model: CrystalModel) -> Bool {
        let repeated = phases.contains(where: { $0.model.id == model.id })
        phases.append(PhaseMappingSlot(model: model, isMatrix: phases.isEmpty, u: 0, v: 0, w: 1))
        return repeated
    }

    // MARK: Undo (UI audit 2026-10-14): what the minus button takes away can be put back

    /// A phase taken out of the list, with where it stood.
    package struct Removal {
        package let slot: PhaseMappingSlot
        package let index: Int
    }

    /// The minus button. Removing the matrix must not leave a list with phases and no matrix, so the first
    /// remaining phase becomes it (as before). Nil when no phase has that slot id.
    @discardableResult
    package func removePhase(slotID: UUID) -> Removal? {
        guard let index = phases.firstIndex(where: { $0.slotID == slotID }) else { return nil }
        let slot = phases.remove(at: index)
        if !phases.contains(where: \.isMatrix), !phases.isEmpty {
            phases[0].isMatrix = true
        }
        return Removal(slot: slot, index: index)
    }

    /// Puts a removed phase back where it stood. A removed matrix is the matrix again (and the phase that was
    /// promoted in its place stops being one: exactly one slot is the matrix). False when the slot is already
    /// back. Other edits made since stay: this is the inverse of the removal, not a restore of the list.
    @discardableResult
    package func reinsert(_ removal: Removal) -> Bool {
        guard !phases.contains(where: { $0.slotID == removal.slot.slotID }) else { return false }
        if removal.slot.isMatrix {
            for index in phases.indices { phases[index].isMatrix = false }
        }
        phases.insert(removal.slot, at: min(removal.index, phases.count))
        return true
    }

    /// The library this list and these settings would build, before building
    /// it — so the panel can show the size and the refusal without work.
    package var projectedEntryCount: Int {
        let steps = PhaseReferenceLibrary.inPlaneSteps(reference).count
        return phases.count * steps
    }

    /// Counts every publish and every clear of a map: the Spectroscopy room's pools (E1) are built from the map, and
    /// a pool built from an older generation is never shown (H8).
    package private(set) var generation = 0
    /// Called after the map changed (a publish or a clear). The window sets it; the product holds nothing of the room.
    @ObservationIgnored package var onChange: (@MainActor () -> Void)?

    package func publish(_ newMap: PhaseMap, ranWith record: RunRecord,
                         library: PhaseReferenceLibrary? = nil, structureRun: StructurePhaseMapping? = nil,
                         setup: PhaseSetupRecord? = nil) {
        map = newMap
        lastSetup = setup
        lastRun = record
        lastLibrary = library
        lastStructureRun = structureRun
        lastGrainsRun = nil
        generation += 1
        onChange?()
    }

    /// A grains run (#252): its map is read at the current `grainsReliableAbove`.
    package func publish(grains run: GrainsPhaseRun, ranWith record: RunRecord) {
        map = run.phaseMap(reliableAbove: grainsReliableAbove)
        lastSetup = nil
        lastRun = record
        lastLibrary = nil
        lastStructureRun = nil
        lastGrainsRun = run
        generation += 1
        onChange?()
    }

    /// Whether the claims overlay has anything to show: a matrix-with-precipitates map. Grains and phases picks one phase per
    /// position; nothing claims disks away from a matrix, so the overlay is not offered rather than asking for a new run.
    package var offersClaims: Bool { map != nil && lastRun?.orientationSource != .grains }

    /// The held grains run read again at a moved threshold: a new map, nothing matched again.
    private func applyGrainsReliability() {
        guard let lastGrainsRun, map != nil else { return }
        map = lastGrainsRun.phaseMap(reliableAbove: grainsReliableAbove)
        generation += 1
        onChange?()
    }

    /// A structures run's claims (`StructurePhaseMapping.claims(at:peaks:)`, the kit's phase indices: 0 the matrix, k + 1 the
    /// k-th candidate) with each phase moved to its position in the list, as `mapInListOrder` moves the map's. nil when an
    /// index does not fit.
    package nonisolated static func claimsInListOrder(_ claims: [PhaseDiskClaim], matrixSlot: Int,
                                                      candidateSlots: [Int]) -> [PhaseDiskClaim]? {
        var out: [PhaseDiskClaim] = []
        out.reserveCapacity(claims.count)
        for claim in claims {
            guard case .phase(let kitIndex) = claim else { out.append(claim); continue }
            if kitIndex == 0 { out.append(.phase(matrixSlot)); continue }
            guard candidateSlots.indices.contains(kitIndex - 1) else { return nil }
            out.append(.phase(candidateSlots[kitIndex - 1]))
        }
        return out
    }

    /// A structures run's map (phase 0 the matrix, then the candidates in `candidateSlots` order) with its phase indices
    /// moved to the positions the phases have in the list, so colours, legend and objects read as for a typed run.
    /// `slotNames` are the list's display names, `matrixSlot` the matrix's position, `candidateSlots[k]` the position of
    /// the k-th candidate handed to the kit. Pure index bookkeeping; nil when an index does not fit.
    package nonisolated static func mapInListOrder(_ kitMap: PhaseMap, slotNames: [String], matrixSlot: Int,
                                                   candidateSlots: [Int]) -> PhaseMap? {
        guard slotNames.indices.contains(matrixSlot), candidateSlots.allSatisfy(slotNames.indices.contains),
              kitMap.phaseNames.count == candidateSlots.count + 1 else { return nil }
        func slot(_ kitIndex: Int32) -> Int32 {
            if kitIndex == 0 { return Int32(matrixSlot) }
            let k = Int(kitIndex) - 1
            return candidateSlots.indices.contains(k) ? Int32(candidateSlots[k]) : -1
        }
        var out = PhaseMap(width: kitMap.width, height: kitMap.height, matrixEntryIndex: -1,
                           phaseNames: slotNames, matrixPhaseIndex: matrixSlot)
        guard out.results.count == kitMap.results.count else { return nil }
        for (i, r) in kitMap.results.enumerated() {
            var moved = r
            if r.phaseIndex >= 0 { moved.phaseIndex = slot(r.phaseIndex) }
            if r.runnerUpPhaseIndex >= 0 { moved.runnerUpPhaseIndex = slot(r.runnerUpPhaseIndex) }
            out.results[i] = moved
        }
        return out
    }

    /// The published map's display name. The phase count is in it for the same
    /// reason k is in the diffraction-groups name: two runs over different
    /// phase lists are otherwise indistinguishable in Results and in the
    /// sidecar (`drive-groups` defect 2).
    package nonisolated static func mapDisplayName(candidatePhases: Int, partOfScan: Bool = false) -> String {
        "Phase map (\(candidatePhases) candidate\(candidatePhases == 1 ? "" : "s")\(partOfScan ? ", part of the scan" : ""))"
    }

    /// The fitted distortion in words: the scale error (above 1 when the Å⁻¹ per pixel in use is too large), the stretch of the long
    /// axis over the short one and its direction, and the fit's residual.
    package nonisolated static func matrixDistortionText(_ d: MatrixSpotDistortion) -> String {
        String(format: "scale ×%.4f, stretch ×%.4f along %.0f°, residual %.4f Å⁻¹ from %d disks",
               d.meanScale, d.stretchRatio, d.stretchAxisRad * 180 / .pi, d.residualInvAngstrom, d.pairCount)
    }

    package nonisolated static let distanceDisplayName = "Phase match distance"
    package nonisolated static let reliabilityDisplayName = "Phase reliability"

    /// What the Phases section says when a reopened session carries a phase-mapping run but this window holds no map (#128): a
    /// session keeps the map's picture and the run's words, not the per-position map or the phase structures, so the panel
    /// would otherwise read as if nothing had been mapped. From the run's lineage parameters (`phases`, joined by `|`, and
    /// `matrix_phase`); nil when the run names no phases. Pure, so it is tested without a window.
    package nonisolated static func savedRunNote(parameters: [String: String], hasPhases: Bool) -> String? {
        let names = (parameters["phases"] ?? "").split(separator: "|").map(String.init)
        guard !names.isEmpty else { return nil }
        var matrixNamed = false
        let listed = names.map { name -> String in
            guard !matrixNamed, name == parameters["matrix_phase"] else { return name }
            matrixNamed = true
            return name + " (matrix)"
        }
        let made = "The session's phase map was made with " + SentenceList.and(listed) + "."
        return made + (hasPhases
            ? " The session keeps its picture, not the map behind it: run Map Phases to work with it."
            : " The session keeps its picture, not the phases: add them again and run Map Phases to work with it.")
    }

    /// Dataset activation: the map dies with the dataset, the controls do not.
    /// A phase list is about the specimen the user is studying and survives
    /// switching between cubes of the same alloy, which is the whole workflow
    /// the multi-dataset density needs.
    package func clear() {
        let hadMap = map != nil
        map = nil
        lastSetup = nil
        lastRun = nil
        lastLibrary = nil
        lastStructureRun = nil
        lastGrainsRun = nil
        zoneAxisFits = []
        zoneAxisRun = nil
        if hadMap { generation += 1; onChange?() }
    }

    /// Another dataset opened (#538): the run controls back to their defaults. The phase list is emptied by every
    /// activation (#294), not here.
    package func resetSettingsForNewDataset() {
        let fresh = PhaseMappingProduct()
        reference = fresh.reference
        matching = fresh.matching
        orientationSource = fresh.orientationSource
        grainsReliableAbove = fresh.grainsReliableAbove
        fitsMatrixDistortion = fresh.fitsMatrixDistortion
        orientationPhase = fresh.orientationPhase
    }
}
