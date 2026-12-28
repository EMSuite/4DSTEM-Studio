//
//  PhaseClaimOverlay.swift
//  Role: on the diffraction pane in the phase-mapping task, ring every detected
//        Bragg disk of the selected scan position in the colour of whoever
//        CLAIMED it — the matrix, a precipitate phase, or nobody.
//
//  The question it answers is the one a phase map's colour cannot: "which of
//  the disks I can see made this pixel that colour?" (owner request
//  2026-09-25; design delegated 2026-09-30).
//
//  Rendering only. The claims come from `PhaseVectorMatcher.claims`, a replay
//  of the matcher's own pairing against the entry the map recorded for this
//  position, so the rings cannot disagree with the map. This file adds the
//  two things Core does not hold: the reference library (kept by
//  `PhaseMappingProduct` beside the run it was built for) and the position's
//  calibrated peaks.
//
//  Visual vocabulary, colour on the marks only:
//    coloured solid ring = claimed by that phase (the map's own class colour)
//    light grey ring     = removed as the matrix's
//    dashed white ring   = unexplained: detected, offered, claimed by nothing.
//                          Not in the orange EMSuiteUI has for it: here the
//                          colours are the map's, and its first phase is orange
//    faint thin ring     = never offered (direct beam / out of range)
//  With no probe kernel there is no disk radius to draw (`PatternMarks.outline`),
//  so the same classes are drawn as crosses, with shorter dashes: an arm is
//  hardly longer than one dash of a ring.
//

import ShellControls
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
import DiffractoOrientation
#endif

// MARK: - Style

/// The look of one claim class. One definition for the rings and the key.
nonisolated struct ClaimMark: Equatable, Sendable {
    let color: Color
    var width: CGFloat = PictureLook.markWidth
    var dash: [CGFloat] = []
    /// Without the dark edge a mark stays behind the others: for the disks the map never judged.
    var edged = true

    static let matrix = ClaimMark(color: Color(.sRGB, white: 0.85))
    static let unexplained = ClaimMark(color: .white, dash: SpotMark.unexplained.dash)
    /// The dashes of a cross: two on each arm.
    static let crossDash: [CGFloat] = [1.8, 1.4]
    static let notMatched = ClaimMark(color: .white.opacity(0.4), width: 1, edged: false)

    /// A phase's rings are the broadest, in the colour the phase has in the map.
    @MainActor static func phase(_ phaseIndex: Int, matrixPhaseIndex: Int) -> ClaimMark {
        let rgb = PhaseMapPresentation.color(phaseIndex: phaseIndex,
                                             matrixPhaseIndex: matrixPhaseIndex)
        return ClaimMark(color: Color(.sRGB, red: Double(rgb.r) / 255, green: Double(rgb.g) / 255,
                                      blue: Double(rgb.b) / 255),
                         width: PictureLook.selectedMarkWidth)
    }

    @MainActor static func mark(for claim: PhaseDiskClaim, matrixPhaseIndex: Int) -> ClaimMark {
        switch claim {
        case .notMatched: .notMatched
        case .matrix: .matrix
        case .phase(let index): .phase(index, matrixPhaseIndex: matrixPhaseIndex)
        case .unexplained: .unexplained
        }
    }
}

extension GraphicsContext {
    /// The disks of one claim class: rings at `radius`, or crosses where there is none to draw.
    func drawClaim(_ mark: ClaimMark, at points: [CGPoint], radius: CGFloat?, reach: CGFloat = PatternMarks.centreReach) {
        let path = PatternMarks.outline(at: points, radius: radius, reach: reach)
        if mark.edged {
            strokeOnPicture(path, with: mark.color, width: mark.width, dash: radius == nil && !mark.dash.isEmpty ? ClaimMark.crossDash : mark.dash)
        } else {
            stroke(path, with: .color(mark.color), lineWidth: mark.width)
        }
    }
}

// MARK: - Drawing

/// The rings. Pure drawing over values.
struct PhaseClaimRings: View {
    let peaks: [BraggPeak]
    /// One per peak, same order (`PhaseVectorMatcher.claims`).
    let claims: [PhaseDiskClaim]
    let matrixPhaseIndex: Int
    /// nil when no probe kernel exists: the claims are then drawn as crosses.
    let probeRadius: Float?
    let placement: PatternPlacement

    var body: some View {
        let ring = PatternMarks.ring(placement.radius(probeRadius))
        Canvas { context, _ in
            // Least informative first, so a claimed ring is never hidden
            // under a neighbour's.
            for rank in 0..<4 {
                for (peak, claim) in zip(peaks, claims) where Self.drawRank(claim) == rank {
                    context.drawClaim(ClaimMark.mark(for: claim, matrixPhaseIndex: matrixPhaseIndex),
                                      at: [placement.point(peak.x, peak.y)], radius: ring)
                }
            }
        }
        .pictureMarks()
        .allowsHitTesting(false)
        // The key carries the label and value for the whole overlay.
        .accessibilityHidden(true)
    }

    private static func drawRank(_ claim: PhaseDiskClaim) -> Int {
        switch claim {
        case .notMatched: 0
        case .matrix: 1
        case .unexplained: 2
        case .phase: 3
        }
    }
}

/// The words of the claims: which class each ring stands for, and how many there are.
enum PhaseClaimKey {
    /// Only the classes present, phases first, then matrix, unexplained.
    static func entries(claims: [PhaseDiskClaim], phaseNames: [String], matrixPhaseIndex: Int, ringed: Bool = true) -> [PatternKeyEntry] {
        var phaseCounts: [Int: Int] = [:]
        var matrix = 0, unexplained = 0, notMatched = 0
        for claim in claims {
            switch claim {
            case .phase(let p): phaseCounts[p, default: 0] += 1
            case .matrix: matrix += 1
            case .unexplained: unexplained += 1
            case .notMatched: notMatched += 1
            }
        }
        func entry(_ mark: ClaimMark, _ name: String, _ count: Int) -> PatternKeyEntry {
            PatternKeyEntry(sample: .claim(mark, ringed: ringed), text: "\(name) · \(count)")
        }
        var out = phaseCounts.keys.sorted().map { p in
            entry(.phase(p, matrixPhaseIndex: matrixPhaseIndex), phaseNames.indices.contains(p) ? phaseNames[p] : "Phase \(p)", phaseCounts[p] ?? 0)
        }
        if matrix > 0 {
            let name = phaseNames.indices.contains(matrixPhaseIndex) ? "\(phaseNames[matrixPhaseIndex]) (matrix)" : "Matrix"
            out.append(entry(.matrix, name, matrix))
        }
        if unexplained > 0 { out.append(entry(.unexplained, "Unexplained", unexplained)) }
        if notMatched > 0 { out.append(entry(.notMatched, "Not matched (direct beam / range)", notMatched)) }
        return out
    }

    /// The most the key of a map can say: every class, with two-digit counts. The pane keeps the room for it, so that the next scan position,
    /// where other phases claim disks, moves nothing.
    static func longest(phaseNames: [String], matrixPhaseIndex: Int, ringed: Bool) -> [PatternKeyEntry] {
        let phases = phaseNames.indices.filter { $0 != matrixPhaseIndex }.map(PhaseDiskClaim.phase)
        return entries(claims: (phases + [.matrix, .unexplained, .notMatched]).flatMap { Array(repeating: $0, count: 88) },
                       phaseNames: phaseNames, matrixPhaseIndex: matrixPhaseIndex, ringed: ringed)
    }
}

// MARK: - The layer that feeds it

/// Reads the selected position from the app, rebuilds what Core needs, and
/// hands the rings and the key the claims. Shown only while the map is current
/// (`!isStale`, same Q scale) — otherwise the rings would be of a different
/// question than the map's.
struct PhaseClaimLayer: View {
    /// The rings stand on the pattern; the key (and the note when there is nothing to ring) where the pane keeps its key.
    enum Part: Equatable { case rings, key(onPicture: Bool) }

    @Environment(AppState.self) private var appState
    let placement: PatternPlacement
    let part: Part

    @State private var claims: [PhaseDiskClaim] = []
    /// What `claims` were found for. They are drawn only while it is still what is on screen, so they never colour another position's disks.
    @State private var claimedKey: Key?
    @State private var note: String?

    private struct Key: Equatable {
        var run: PhaseMappingProduct.RunRecord?
        var stale: Bool
        var x: Int, y: Int
        var scale: Double
        var peakCount: Int
        /// Origin, ellipse and the fitted maps themselves (`CalibrationKey`:
        /// read on every body pass, so no digest); `refresh` compares the full stamp.
        var calibration: PhaseMappingProduct.CalibrationKey
    }

    private var key: Key {
        Key(run: appState.phaseMapping.lastRun, stale: appState.phaseMapping.isStale,
            x: appState.selectedScan.x, y: appState.selectedScan.y,
            scale: appState.acomScaleSemantics.invAngstromPerPixel,
            peakCount: appState.fitOverlays.storedPeaksAtSelection.count,
            calibration: PhaseMappingProduct.CalibrationKey(
                calibration: appState.calibrationSession.calibration, referenceOrigin: currentReferenceOrigin))
    }

    private var currentReferenceOrigin: (x: Float, y: Float) {
        let calibration = appState.calibrationSession.calibration
        return appState.descriptor.map {
            calibration.referenceOrigin(
                detectorQX: $0.qx, detectorQY: $0.qy).point
        } ?? (x: 0, y: 0)
    }

    var body: some View {
        let fit = appState.fitOverlays
        let peaks = fit.storedPeaksAtSelection
        ZStack(alignment: .topLeading) {
            // Always there, so the task below runs while there is nothing to draw yet.
            Color.clear.frame(width: 0, height: 0)
            if let map = appState.phaseMapping.map,
               !peaks.isEmpty, claims.count == peaks.count, claimedKey == key {
                switch part {
                case .rings:
                    PhaseClaimRings(peaks: peaks, claims: claims, matrixPhaseIndex: map.matrixPhaseIndex,
                                    probeRadius: appState.probeKernel?.probeRadius, placement: placement)
                case .key(let onPicture):
                    let entries = PhaseClaimKey.entries(
                        claims: claims, phaseNames: map.phaseNames, matrixPhaseIndex: map.matrixPhaseIndex,
                        ringed: PatternMarks.ring(placement.radius(appState.probeKernel?.probeRadius)) != nil)
                    PatternKey(entries: entries, onPicture: onPicture)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Claimed disks")
                        .accessibilityValue(PatternKeyEntry.spoken(entries))
                }
            } else if case .key(let onPicture) = part,
                      let message = displayedNote(patternShowsPosition: fit.patternShowsSelectedPosition,
                                                  hasPeaks: !peaks.isEmpty) {
                note(message, onPicture: onPicture)
            }
        }
        .task(id: key) { await refresh() }
    }

    /// Whole at any width: it says why there are no rings, and what to do.
    @ViewBuilder
    private func note(_ message: String, onPicture: Bool) -> some View {
        let words = Text(message).fixedSize(horizontal: false, vertical: true)
        if onPicture {
            words.picturePlate().allowsHitTesting(false)
        } else {
            words.font(.callout).foregroundStyle(.secondary)
        }
    }

    private func displayedNote(patternShowsPosition: Bool, hasPeaks: Bool) -> String? {
        if !patternShowsPosition {
            return "Claimed disks: single scan position, current pattern only"
        }
        if let note { return note }
        return hasPeaks ? nil : "No detected disks at this position"
    }

    private func refresh() async {
        claims = []; claimedKey = nil; note = nil
        let key = self.key
        let phaseMapping = appState.phaseMapping
        guard let map = phaseMapping.map, let run = phaseMapping.lastRun,
              let descriptor = appState.descriptor,
              let raw = appState.resultPresentation.braggVectors else { return }
        guard !phaseMapping.isStale else {
            note = "Phase list or settings changed since the map — run again"
            return
        }
        if let refusal = run.claimsRefusal(
            currentInvAngstromPerPixel: appState.acomScaleSemantics.invAngstromPerPixel,
            currentCalibration: PhaseMappingProduct.CalibrationStamp(
                calibration: appState.calibrationSession.calibration, referenceOrigin: currentReferenceOrigin)) {
            note = refusal
            return
        }
        let x = appState.selectedScan.x, y = appState.selectedScan.y
        guard x >= 0, y >= 0, x < map.width, y < map.height,
              raw.scanWidth == map.width, raw.scanHeight == map.height else { return }
        let scan = y * map.width + x
        guard appState.fitOverlays.storedPeaksAtSelection.count == raw.peaks[scan].count else { return }

        // A map made from the structures has no reference-library entry per position to replay (mac4DSTEM#184): the kit
        // replays the run from the orientations it found and what its removal took (`StructurePhaseMapping.claims`, #295).
        if run.orientationSource == .structures {
            let slots = phaseMapping.phases
            guard let structureRun = phaseMapping.lastStructureRun,
                  let matrixSlot = slots.firstIndex(where: \.isMatrix) else {
                note = "The run's orientations are not kept for this map — run again"
                return
            }
            let calibrated = appState.calibratedBraggVectors(raw, descriptor: descriptor, positions: [scan])
            // The peaks exactly as the run was handed them (`runPhaseMappingFromStructures`: the calibrated phase scan).
            let peaks = calibrated.vectors.peaks[scan].map(\.phaseScanPosition)
            // A newer key cancels this task, and its answer is dropped.
            let replayed = await Self.replay { structureRun.claims(at: scan, peaks: peaks) }
            guard !Task.isCancelled, let listed = PhaseMappingProduct.claimsInListOrder(
                replayed, matrixSlot: matrixSlot,
                candidateSlots: slots.indices.filter { !slots[$0].isMatrix }) else { return }
            claims = listed
            claimedKey = key
            return
        }
        // The run's own library, kept by the product when it published: nothing
        // to rebuild when this layer is created again (toggle, room switch).
        guard let library = phaseMapping.lastLibrary,
              library.entries.count == run.libraryEntryCount else {
            note = "Reference library not kept for this map — run again"
            return
        }

        let calibrated = appState.calibratedBraggVectors(raw, descriptor: descriptor,
                                                         positions: [scan])
        let origin = calibrated.origin.point
        let matrixEntry: PhaseOrientationReference? =
            run.matrixEntryIndex >= 0 && run.matrixEntryIndex < library.entries.count
            ? library.entries[run.matrixEntryIndex] : nil
        let peaks = calibrated.vectors.peaks[scan].map(\.phaseScanPosition)
        let scale = run.invAngstromPerPixel, matching = run.matching, result = map.results[scan]
        let found = await Self.replay {
            PhaseVectorMatcher.claims(
                peaks: peaks, originX: origin.x, originY: origin.y,
                invAngstromPerPixel: scale, settings: matching,
                matrixEntry: matrixEntry, result: result, library: library)
        }
        guard !Task.isCancelled else { return }
        claims = found
        claimedKey = key
    }

    /// The kit's replay of one position, off the main actor (#304). A replay whose position was left before it began is skipped.
    private nonisolated static func replay(_ work: @escaping @Sendable () -> [PhaseDiskClaim]) async -> [PhaseDiskClaim] {
        let task = Task.detached(priority: .userInitiated) { Task.isCancelled ? [] : work() }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }
}
