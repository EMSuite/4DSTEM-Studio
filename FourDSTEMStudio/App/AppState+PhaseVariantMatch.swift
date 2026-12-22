//
//  AppState+PhaseVariantMatch.swift
//  Role: one scan position of a map made from the structures, against every variant the run looked for (#517): how much better the
//        called phase is than the next one, and than itself turned away from its fit. The kit replays the run
//        (`StructurePhaseMapping.match(at:peaks:)`), so the numbers are the map's own. It ranks and decides nothing.
//

import Foundation
import DiffractoOrientation
#if canImport(DSTEMCore)
import DSTEMCore
import DSTEMSession
#endif

/// The ranking at one position, as the inspector and the agent door show it.
nonisolated struct PhaseVariantRanking: Sendable, Equatable {
    /// One pattern of spots: a variant, with the variants of the same phase that predict the same spots folded in.
    nonisolated struct Row: Sendable, Equatable, Identifiable {
        let id: Int
        let phase: String
        /// Counted from 1, as the Output lists the learned relationships.
        let relationship: Int
        let variant: Int
        /// Other variants with the same spots here.
        let sameSpots: Int
        /// Å⁻¹, lower is better.
        let score: Double
        let rotatedAwayScore: Double?
        /// To the next row, Å⁻¹.
        let margin: Double?
        let matchedOwn: Int
    }

    let rows: [Row]
    let vectorCount: Int
    /// Disks on no matrix spot.
    let ownVectorCount: Int
    /// Candidate phases that are in no row because the run learned no relationship to the matrix for them.
    let unranked: [String]

    /// `names`: the candidate phases in the order the run had them.
    init(_ match: PhaseVariantMatch, names: [String], unranked: [String] = []) {
        var rows: [Row] = []
        var folded = Set<Int>()
        for (index, c) in match.candidates.enumerated() where !folded.contains(index) {
            folded.formUnion(c.equivalents)
            rows.append(Row(id: index, phase: names.indices.contains(c.phaseIndex) ? names[c.phaseIndex] : "phase \(c.phaseIndex + 1)",
                            relationship: c.relationshipIndex + 1, variant: c.variantIndex + 1, sameSpots: c.equivalents.count,
                            score: c.score, rotatedAwayScore: c.rotatedAwayScore, margin: c.margin, matchedOwn: c.matchedOwnCount))
        }
        self.rows = rows
        vectorCount = match.vectorCount
        ownVectorCount = match.ownVectorCount
        self.unranked = unranked
    }

    /// "Not compared: T1, S. …", or nil when every candidate phase was ranked.
    var unrankedNote: String? {
        unranked.isEmpty ? nil : "Not compared, no relationship to the matrix learned: \(unranked.joined(separator: ", "))."
    }
}

/// One position's pattern as the run was handed it, with the run: ready to be ranked on any thread.
nonisolated struct PhaseVariantRequest: Sendable {
    let run: StructurePhaseMapping
    let position: Int
    let peaks: [SIMD2<Double>]
    let names: [String]

    /// The candidate phases the run learned no relationship to the matrix for.
    static func unranked(_ names: [String], relationshipCounts: [Int]) -> [String] {
        zip(names, relationshipCounts).filter { $0.1 == 0 }.map { $0.0 }
    }

    func answer() -> PhaseVariantAnswer {
        guard let match = run.match(at: position, peaks: peaks) else {
            return .unavailable("The matrix has no orientation at this position.")
        }
        guard !match.candidates.isEmpty else {
            return .unavailable("No candidate to compare here: no phase learned a relationship to the matrix, or none predicts a spot.")
        }
        let unranked = Self.unranked(names, relationshipCounts: run.classification.relationships.map(\.count))
        return .ranking(PhaseVariantRanking(match, names: names, unranked: unranked))
    }
}

/// The ranking, or in words why there is none.
nonisolated enum PhaseVariantAnswer: Sendable, Equatable {
    case ranking(PhaseVariantRanking)
    case unavailable(String)
}

extension AppState {

    /// What the ranking at a scan position needs, or why there is none (`refusal`).
    func phaseVariantRequest(x: Int, y: Int) -> (request: PhaseVariantRequest?, refusal: String) {
        guard let map = phaseMapping.map, let run = phaseMapping.lastRun, let descriptor,
              let raw = resultPresentation.braggVectors else { return (nil, "Run Map Phases first.") }
        guard run.orientationSource == .structures, let structureRun = phaseMapping.lastStructureRun else {
            return (nil, "Only a map made from the structures can be matched again at one position.")
        }
        guard !phaseMapping.isStale else {
            return (nil, "The phases or the settings changed since the map: run Map Phases again.")
        }
        let origin = calibrationSession.calibration.referenceOrigin(detectorQX: descriptor.qx, detectorQY: descriptor.qy).point
        if let refusal = run.claimsRefusal(
            currentInvAngstromPerPixel: acomScaleSemantics.invAngstromPerPixel,
            currentCalibration: PhaseMappingProduct.CalibrationStamp(calibration: calibrationSession.calibration, referenceOrigin: origin)) {
            return (nil, refusal)
        }
        guard x >= 0, y >= 0, x < map.width, y < map.height, raw.scanWidth == map.width, raw.scanHeight == map.height else {
            return (nil, "Position (\(x), \(y)) is outside the map.")
        }
        let position = y * map.width + x
        guard structureRun.wasRun[position] else { return (nil, "The last run did not cover this position.") }
        // The peaks exactly as the run was handed them (`runPhaseMappingFromStructures`).
        let calibrated = calibratedBraggVectors(raw, descriptor: descriptor, positions: [position])
        let peaks = calibrated.vectors.peaks[position].map(\.phaseScanPosition)
        let names = phaseMapping.phases.filter { !$0.isMatrix }.map(\.model.displayName)
        return (PhaseVariantRequest(run: structureRun, position: position, peaks: peaks, names: names), "")
    }
}
