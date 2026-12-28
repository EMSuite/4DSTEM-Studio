//
//  WorkingMapCodec.swift
//  Role: the strain, orientation and phase maps as the session file keeps them (#576), and back. `WorkingMapStore` keeps names, types
//        and counts; what they mean is written and read here and nowhere else.
//
//  Per map: a header (JSON) with what the map was made with, and one column per quantity, in the type the map holds it in, so that a
//  restored map equals the saved one bit for bit. The header always says what the map belongs to: the run of the session's record that
//  made it, and the disks and the calibration of that run. Those and the view of the file, which the store keeps, decide on a reopen
//  whether the map is used (`refusal(_:now:runIsRecorded:)`).
//
//  Only maps of the whole scan are kept. A preview, a map of a region (a trial, #332) and a grains run (not offered, #468) stay
//  pictures: a trial must not replace the saved map it was tried beside.
//
//  A header field added later is optional, so that a session saved before it is still read.
//

import Foundation
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
#endif
import DiffractoOrientation

package nonisolated enum WorkingMapCodec {

    /// Why a stored map is not used, in a sentence's second half ("the saved strain map is not used: …").
    package nonisolated struct Refusal: Error, Equatable, CustomStringConvertible {
        package let reason: String
        package init(_ reason: String) { self.reason = reason }
        package var description: String { reason }
    }

    // MARK: Headers

    /// The disks a map was made from: how many there are, and a digest of where each one sits and how strong it is. The session file
    /// keeps disks bit for bit, so equal stamps are the same disks.
    package nonisolated struct DisksStamp: Codable, Equatable, Sendable {
        package var positions: Int
        package var disks: Int
        package var digest: UInt64

        package init(_ vectors: BraggVectors) {
            var hash: UInt64 = 0xcbf2_9ce4_8422_2325, count = 0
            func mix(_ value: UInt64) { hash = (hash ^ value) &* 0x100_0000_01b3 }
            for pattern in vectors.peaks {
                mix(UInt64(pattern.count))
                count += pattern.count
                for disk in pattern {
                    mix(UInt64(disk.x.bitPattern))
                    mix(UInt64(disk.y.bitPattern))
                    mix(UInt64(disk.intensity.bitPattern))
                }
            }
            (positions, disks, digest) = (vectors.peaks.count, count, hash)
        }
    }

    /// The disks and the calibration a map stands on, or a window or file holds.
    package nonisolated struct Basis: Codable, Equatable, Sendable {
        /// Nil: none, or not known.
        package var disks: DisksStamp?
        package var calibration: PhaseMappingProduct.CalibrationStamp?

        package init(disks: DisksStamp?, calibration: PhaseMappingProduct.CalibrationStamp?) {
            self.disks = disks
            self.calibration = calibration
        }
    }

    /// The run in the session's record that made a map. A record counts its steps from s1 for every dataset opened without its session,
    /// so the name alone could be another run's: the time makes it this one.
    package nonisolated struct Run: Codable, Equatable, Sendable {
        package var step: String
        package var recorded: Date

        package init(step: String, recorded: Date) {
            self.step = step
            self.recorded = recorded
        }

        package init(_ node: SessionLineage.Node) { self.init(step: node.id, recorded: node.recorded) }

        /// Two formats keep the time (this header's and the record's), and a thousandth of a second is far more than they differ by.
        package func isRecorded(as node: SessionLineage.Node) -> Bool {
            node.id == step && abs(node.recorded.timeIntervalSince(recorded)) < 0.001
        }
    }

    /// What a map belongs to.
    package nonisolated struct Context: Codable, Equatable, Sendable {
        /// Nil when the map was made by a run the record does not hold (a replay).
        package var run: Run?
        /// What the map was made from. Its disks are nil when the window had others by the time of the save.
        package var madeFrom: Basis
        /// What the session file held beside the map when the map was written.
        package var savedBeside: Basis?

        package init(run: Run?, calibration: PhaseMappingProduct.CalibrationStamp?) {
            self.run = run
            madeFrom = Basis(disks: nil, calibration: calibration)
        }
    }

    /// Why a map of the loaded scan and view is not used with what the window holds `now`; nil when it is.
    ///
    /// A map is used with the disks and the calibration it was made from. When the session's record still holds its run
    /// (`runIsRecorded`), it is also used with those the file was written with: the record then says that the map is out of date, and
    /// the window shows it so, as it did before it was closed. In any other case nothing could say that the map is another one's.
    package nonisolated static func refusal(_ context: Context, now: Basis, runIsRecorded: Bool) -> Refusal? {
        let saved = runIsRecorded ? context.savedBeside : nil
        // A window without disks holds nothing that contradicts the map.
        guard now.disks == nil || now.disks == context.madeFrom.disks || saved != nil && now.disks == saved?.disks else {
            return Refusal("it was made from other disks than the ones here. Run it again")
        }
        guard now.calibration == context.madeFrom.calibration || saved != nil && now.calibration == saved?.calibration else {
            return Refusal("the origin or the ellipse is not the one it was made with. Run it again")
        }
        return nil
    }

    package nonisolated struct LatticeVectors: Codable, Equatable, Sendable {
        package var g1x: Float, g1y: Float, g2x: Float, g2y: Float
    }

    package nonisolated struct StrainHeader: Codable, Equatable, Sendable {
        package var context: Context
        package var reference: LatticeVectors
        package var referencePositionCount: Int
        package var indexedFraction: Float
        package var diagnostics: StrainFitDiagnostics
        /// The basis a manual run indexed with.
        package var inputBasis: LatticeVectors?
        package var originProvenance: [String: String]
        package var computedWithoutEllipse: Bool
        package var qualityReasons: [String]
    }

    package nonisolated struct OrientationHeader: Codable, Equatable, Sendable {
        /// `ACOMRunSemantics`, field for field.
        package nonisolated struct Semantics: Codable, Equatable, Sendable {
            package var materialModelID: String
            package var materialDescription: String
            package var invAngstromPerPixel: Double
            /// `ACOMQScaleProvenance.rawValue`.
            package var scaleProvenance: String
            package var materialProvenance: [String: String]
            package var originProvenance: [String: String]
            package var qualityReasons: [String]
        }
        /// The custom cubic crystal, whose id does not hold its lattice constant.
        package nonisolated struct CustomCubic: Codable, Equatable, Sendable {
            package var structure: String
            package var latticeA: Double
            package var atomicNumber: Int
        }

        package var context: Context
        /// `ACOMMatchingBackend.rawValue`, `ACOMCrystalSymmetry.rawValue`.
        package var matchingBackend: String
        package var symmetry: String
        package var templateCount: Int
        package var matchedPositionCount: Int
        package var semantics: Semantics
        /// The run's settings in the recipe's own words (`ACOMReplayPlan.recordedParameters`).
        package var settings: [String: String]
        package var customCubic: CustomCubic?
        /// An imported phase, with the text of its CIF.
        package var importedPhase: PhaseSetupRecord.Slot?
        package var reliabilityThreshold: Float?
    }

    package nonisolated struct PhaseHeader: Codable, Sendable {
        /// `PhaseMappingProduct.RunRecord` without its settings (they are the setup's) and its calibration (the context's).
        package nonisolated struct Run: Codable, Equatable, Sendable {
            package var phaseSignature: String
            package var libraryEntryCount: Int
            package var matrixEntryIndex: Int
            package var matrixInPlaneDegrees: Double
            package var worstChanceMatchPercent: Double
            package var invAngstromPerPixel: Double
            package var qScaleIsPhysical: Bool
            package var peakCount: Int
            package var libraryKMaxInvAngstrom: Double
            package var learnedRelationships: [String]
            package var excitationSlabs: [String]
            package var matrixDistortion: String?
        }

        package var context: Context
        /// The phase list, its structures and the settings of the run that made the map, whatever the controls say now.
        package var setup: PhaseSetupRecord
        package var run: Run
        /// A run from the structures: DiffractoKit's own header. The columns are its snapshot's then, and the map follows from them.
        package var structureRun: StructurePhaseMapping.Snapshot.Header?
    }

    // MARK: What a save hands over

    /// A held map with its header: made on the main actor, turned into columns off it (`stored`).
    package nonisolated enum Source: Sendable {
        case strain(StrainMap, StrainHeader)
        case orientation(OrientationMap, OrientationHeader)
        /// `structures` is nil for a run with typed zone axes.
        case phase(PhaseMap, structures: StructurePhaseMapping?, PhaseHeader)

        package var kind: StoredWorkingMap.Kind {
            switch self {
            case .strain: .strain
            case .orientation: .orientation
            case .phase: .phase
            }
        }

        package var run: Run? {
            switch self {
            case .strain(_, let header): header.context.run
            case .orientation(_, let header): header.context.run
            case .phase(_, _, let header): header.context.run
            }
        }

        /// `disks` are the ones the map was made from, when they are known; `savedBeside` is what the file is written with.
        package func stored(view: LoadSpecification, disks: DisksStamp? = nil, savedBeside: Basis? = nil) throws -> StoredWorkingMap {
            func placed(_ context: Context) -> Context {
                var context = context
                context.madeFrom.disks = disks
                context.savedBeside = savedBeside
                return context
            }
            switch self {
            case .strain(let map, var header):
                header.context = placed(header.context)
                return StoredWorkingMap(kind: .strain, view: view, width: map.width, height: map.height, header: try json(header), columns: [
                    "exx": .float32(map.exx), "eyy": .float32(map.eyy), "exy": .float32(map.exy), "theta": .float32(map.theta),
                    "indexed": .uint8(map.mask.map { $0 ? 1 : 0 }),
                    "g1x": .float32(map.localG1x), "g1y": .float32(map.localG1y),
                    "g2x": .float32(map.localG2x), "g2y": .float32(map.localG2y),
                    "residual_px": .float32(map.localResidualPixels),
                ])
            case .orientation(let map, var header):
                header.context = placed(header.context)
                let r = map.results
                return StoredWorkingMap(kind: .orientation, view: view, width: map.width, height: map.height, header: try json(header), columns: [
                    "template": .int32(r.map { Int32(clamping: $0.templateIndex) }),
                    "euler": .float32(r.flatMap { [$0.euler.phi1, $0.euler.Phi, $0.euler.phi2] }),
                    "in_plane_angle": .float32(r.map(\.inPlaneAngle)),
                    "score": .float32(r.map(\.score)), "second_score": .float32(r.map(\.secondScore)),
                    "phase_id": .int32(r.map { Int32(clamping: $0.phaseID) }),
                    "symmetry_disorientation": .float32(r.map(\.symmetryDisorientationRad)),
                    "mirrored": .uint8(r.map { $0.mirrored ? 1 : 0 }),
                ])
            case .phase(let map, let structures, var header):
                header.context = placed(header.context)
                if let structures {
                    let snapshot = structures.snapshot
                    header.structureRun = snapshot.header
                    return StoredWorkingMap(kind: .phase, view: view, width: map.width, height: map.height, header: try json(header),
                                            columns: snapshot.columns.mapValues(StoredWorkingMap.Column.init))
                }
                let r = map.results
                return StoredWorkingMap(kind: .phase, view: view, width: map.width, height: map.height, header: try json(header), columns: [
                    "verdict": .uint8(r.map(\.verdict.rawValue)), "phase": .int32(r.map(\.phaseIndex)),
                    "entry": .int32(r.map(\.entryIndex)), "score": .float32(r.map(\.score)),
                    "matched": .int32(r.map(\.matchedCount)), "surviving": .int32(r.map(\.survivingCount)),
                    "removed": .int32(r.map(\.removedCount)), "runner_up_phase": .int32(r.map(\.runnerUpPhaseIndex)),
                    "runner_up_score": .float32(r.map(\.runnerUpScore)),
                ])
            }
        }
    }

    /// The maps a save carries, with the disks and the calibration it writes beside them: taken on the main actor, turned into columns
    /// off it.
    package nonisolated struct Held: Sendable {
        package let maps: [Source]
        package let view: LoadSpecification
        /// The maps that were made from `disks`; another one is older than they are.
        package let madeFromDisks: Set<StoredWorkingMap.Kind>
        package let disks: BraggVectors?
        package let calibration: PhaseMappingProduct.CalibrationStamp?

        package static let none = Held(maps: [], view: .fullExtent, madeFromDisks: [], disks: nil, calibration: nil)

        package init(maps: [Source], view: LoadSpecification, madeFromDisks: Set<StoredWorkingMap.Kind>, disks: BraggVectors?,
                     calibration: PhaseMappingProduct.CalibrationStamp?) {
            self.maps = maps
            self.view = view
            self.madeFromDisks = madeFromDisks
            self.disks = disks
            self.calibration = calibration
        }

        package var kinds: [StoredWorkingMap.Kind] { maps.map(\.kind) }

        package func stored() throws -> [StoredWorkingMap] {
            guard !maps.isEmpty else { return [] }
            let beside = Basis(disks: disks.map(DisksStamp.init), calibration: calibration)
            return try maps.map { try $0.stored(view: view, disks: madeFromDisks.contains($0.kind) ? beside.disks : nil, savedBeside: beside) }
        }
    }

    // MARK: Reading

    package static func strain(from stored: StoredWorkingMap) throws -> (map: StrainMap, header: StrainHeader) {
        let header = try decoded(StrainHeader.self, stored)
        let read = Reader(stored)
        let map = StrainMap(
            width: stored.width, height: stored.height,
            exx: try read.floats("exx"), eyy: try read.floats("eyy"), exy: try read.floats("exy"), theta: try read.floats("theta"),
            mask: try read.flags("indexed"),
            localG1x: try read.floats("g1x"), localG1y: try read.floats("g1y"),
            localG2x: try read.floats("g2x"), localG2y: try read.floats("g2y"),
            localResidualPixels: try read.floats("residual_px"),
            refG1: (x: header.reference.g1x, y: header.reference.g1y), refG2: (x: header.reference.g2x, y: header.reference.g2y),
            referencePositionCount: header.referencePositionCount, indexedFraction: header.indexedFraction,
            diagnostics: header.diagnostics)
        return (map, header)
    }

    package static func orientation(from stored: StoredWorkingMap) throws -> (map: OrientationMap, header: OrientationHeader) {
        let header = try decoded(OrientationHeader.self, stored)
        guard let backend = ACOMMatchingBackend(rawValue: header.matchingBackend),
              let symmetry = ACOMCrystalSymmetry(rawValue: header.symmetry) else {
            throw Refusal("it was made with a setting this version does not know")
        }
        let read = Reader(stored)
        let template = try read.integers("template"), euler = try read.floats("euler", perPosition: 3)
        let angle = try read.floats("in_plane_angle"), score = try read.floats("score"), second = try read.floats("second_score")
        let phase = try read.integers("phase_id"), disorientation = try read.floats("symmetry_disorientation")
        let mirrored = try read.flags("mirrored")
        guard template.allSatisfy({ $0 >= -1 && $0 < header.templateCount }) else { throw damaged("template") }
        var map = OrientationMap(width: stored.width, height: stored.height, matchingBackend: backend, symmetry: symmetry,
                                 templateCount: header.templateCount)
        map.results = template.indices.map { i in
            var result = OrientationResult.empty
            result.templateIndex = Int(template[i])
            result.euler = EulerAngles(phi1: euler[3 * i], Phi: euler[3 * i + 1], phi2: euler[3 * i + 2])
            result.inPlaneAngle = angle[i]
            result.score = score[i]
            result.secondScore = second[i]
            result.phaseID = Int(phase[i])
            result.symmetryDisorientationRad = disorientation[i]
            result.mirrored = mirrored[i]
            return result
        }
        return (map, header)
    }

    package static func phaseHeader(from stored: StoredWorkingMap) throws -> PhaseHeader {
        let header = try decoded(PhaseHeader.self, stored)
        guard header.setup.version == PhaseSetupRecord.currentVersion else { throw Refusal("it was saved by a newer \(AppName.display)") }
        guard header.context.madeFrom.calibration != nil else { throw Refusal("its header cannot be read") }
        return header
    }

    /// The map of a run with typed zone axes. `phaseNames` are the phase definitions' names, in the list's order.
    package static func typedPhaseMap(from stored: StoredWorkingMap, header: PhaseHeader, phaseNames: [String],
                                      matrixPhaseIndex: Int) throws -> PhaseMap {
        let read = Reader(stored)
        let verdict = try read.bytes("verdict"), phase = try read.integers("phase"), entry = try read.integers("entry")
        let score = try read.floats("score"), matched = try read.integers("matched"), surviving = try read.integers("surviving")
        let removed = try read.integers("removed"), other = try read.integers("runner_up_phase"), otherScore = try read.floats("runner_up_score")
        var map = PhaseMap(width: stored.width, height: stored.height, matrixEntryIndex: header.run.matrixEntryIndex,
                           phaseNames: phaseNames, matrixPhaseIndex: matrixPhaseIndex)
        guard map.results.count == verdict.count else { throw damaged("verdict") }
        let phases = Int32(-1)..<Int32(phaseNames.count), entries = Int32(-1)..<Int32(clamping: max(0, header.run.libraryEntryCount))
        for i in verdict.indices {
            guard let kind = PhaseVerdict(rawValue: verdict[i]) else { throw damaged("verdict") }
            guard phases.contains(phase[i]), phases.contains(other[i]) else { throw damaged("phase") }
            guard entries.contains(entry[i]) else { throw damaged("entry") }
            var result = PhaseVectorResult()
            result.verdict = kind
            result.phaseIndex = phase[i]
            result.entryIndex = entry[i]
            result.score = score[i]
            result.matchedCount = matched[i]
            result.survivingCount = surviving[i]
            result.removedCount = removed[i]
            result.runnerUpPhaseIndex = other[i]
            result.runnerUpScore = otherScore[i]
            map.results[i] = result
        }
        return map
    }

    /// The run from the structures behind a stored phase map, rebuilt by DiffractoKit without matching anything again.
    package static func structureRun(from stored: StoredWorkingMap, header: StructurePhaseMapping.Snapshot.Header,
                                     matrix: StructurePhase, candidates: [StructurePhase]) throws -> StructurePhaseMapping {
        guard header.width == stored.width, header.height == stored.height else { throw Refusal("its header cannot be read") }
        do {
            return try StructurePhaseMapping(
                snapshot: .init(header: header, columns: stored.columns.mapValues(StructurePhaseMapping.Snapshot.Column.init)),
                matrix: matrix, candidates: candidates)
        } catch {
            throw Refusal("\(error)")
        }
    }

    // MARK: Helpers

    private static func coder() -> (JSONEncoder, JSONDecoder) {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.outputFormatting = [.sortedKeys]
        // JSON has no NaN; a structures run has one (`matrixInPlaneDegrees`).
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return (encoder, decoder)
    }

    private static func json(_ header: some Encodable) throws -> String {
        String(decoding: try coder().0.encode(header), as: UTF8.self)
    }

    private static func decoded<T: Decodable>(_ type: T.Type, _ stored: StoredWorkingMap) throws -> T {
        do {
            return try coder().1.decode(type, from: Data(stored.header.utf8))
        } catch let refusal as StructurePhaseMapping.Snapshot.RestoreError {
            throw Refusal("\(refusal)")
        } catch {
            throw Refusal("its header cannot be read")
        }
    }

    private static func damaged(_ column: String) -> Refusal { Refusal("its column \(column) is damaged") }

    /// Columns of one value (or `perPosition` values) per scan position.
    private nonisolated struct Reader {
        let stored: StoredWorkingMap
        init(_ stored: StoredWorkingMap) { self.stored = stored }

        private func column(_ name: String, _ perPosition: Int = 1) throws -> StoredWorkingMap.Column {
            let (positions, overflow) = stored.width.multipliedReportingOverflow(by: stored.height)
            guard !overflow, let found = stored.columns[name], found.count % perPosition == 0,
                  found.count / perPosition == positions else { throw damaged(name) }
            return found
        }

        func floats(_ name: String, perPosition: Int = 1) throws -> [Float] {
            guard case .float32(let values) = try column(name, perPosition) else { throw damaged(name) }
            return values
        }

        func integers(_ name: String) throws -> [Int32] {
            guard case .int32(let values) = try column(name) else { throw damaged(name) }
            return values
        }

        func bytes(_ name: String) throws -> [UInt8] {
            guard case .uint8(let values) = try column(name) else { throw damaged(name) }
            return values
        }

        func flags(_ name: String) throws -> [Bool] { try bytes(name).map { $0 != 0 } }
    }
}

// The kit's column and the store's are the same four types; neither knows the other.
extension StoredWorkingMap.Column {
    nonisolated init(_ column: StructurePhaseMapping.Snapshot.Column) {
        switch column {
        case .uint8(let v): self = .uint8(v)
        case .int32(let v): self = .int32(v)
        case .float32(let v): self = .float32(v)
        case .float64(let v): self = .float64(v)
        }
    }
}

extension StructurePhaseMapping.Snapshot.Column {
    nonisolated init(_ column: StoredWorkingMap.Column) {
        switch column {
        case .uint8(let v): self = .uint8(v)
        case .int32(let v): self = .int32(v)
        case .float32(let v): self = .float32(v)
        case .float64(let v): self = .float64(v)
        }
    }
}
