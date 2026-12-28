//
//  PhaseVariantRankingView.swift
//  Role: Phase mapping's "Match at this position" (#517): the best variants at the selected scan position with their scores, follows
//        the selection while it is open. The numbers are `PhaseVariantRequest`'s.
//

import DiffractoOrientation
import ShellInspector
import SwiftUI
#if canImport(DSTEMCore)
import DSTEMCore
import DSTEMSession
#endif

struct PhaseVariantRankingView: View {
    @Environment(AppState.self) private var appState
    @State private var ranking: PhaseVariantRanking?
    @State private var note: String?

    private static let shownRows = 5

    private struct Key: Equatable {
        var generation: Int
        var stale: Bool
        var x: Int, y: Int
        var scale: Double
        var calibration: PhaseMappingProduct.CalibrationKey
    }

    private var key: Key {
        let calibration = appState.calibrationSession.calibration
        let origin = appState.descriptor.map { calibration.referenceOrigin(detectorQX: $0.qx, detectorQY: $0.qy).point } ?? (x: 0, y: 0)
        return Key(generation: appState.phaseMapping.generation, stale: appState.phaseMapping.isStale,
                   x: appState.selectedScan.x, y: appState.selectedScan.y,
                   scale: appState.acomScaleSemantics.invAngstromPerPixel,
                   calibration: PhaseMappingProduct.CalibrationKey(calibration: calibration, referenceOrigin: origin))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let ranking {
                ForEach(ranking.rows.prefix(Self.shownRows)) { row in
                    InspectorValueRow(title(row), value(row))
                        .help(detail(row))
                }
                InspectorNote("Mean distance in Å⁻¹, lower is better, with its lead over the next. "
                              + "\(ranking.ownVectorCount) of \(ranking.vectorCount) disks are not the matrix's.")
                if let left = ranking.unrankedNote { InspectorNote(left) }
            } else if let note {
                InspectorNote(note)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("phaseMapping.variantRanking")
        .task(id: key) {
            let selected = appState.selectedScan
            let (request, refusal) = appState.phaseVariantRequest(x: selected.x, y: selected.y)
            // The ranking of the position before must not stand beside this one while it is worked out (#568).
            ranking = nil
            guard let request else { note = refusal; return }
            note = "Matching…"
            // A drag over the scan passes many positions: rank the one it rests on.
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            let result = await Task.detached(priority: .userInitiated) { request.answer() }.value
            guard !Task.isCancelled else { return }
            switch result {
            case .ranking(let found): ranking = found; note = nil
            case .unavailable(let reason): ranking = nil; note = reason
            }
        }
    }

    private func title(_ row: PhaseVariantRanking.Row) -> String {
        "\(row.phase), variant \(row.variant)" + (row.sameSpots > 0 ? " (+\(row.sameSpots))" : "")
    }

    private func value(_ row: PhaseVariantRanking.Row) -> String {
        Num.fixed(row.score, 4) + (row.margin.map { " · lead " + Num.fixed($0, 4) } ?? "")
    }

    private func detail(_ row: PhaseVariantRanking.Row) -> String {
        var text = "Relationship \(row.relationship), variant \(row.variant). \(row.matchedOwn) disks beside the matrix's match it."
        if let away = row.rotatedAwayScore {
            text += " Turned away from its fit it scores \(Num.fixed(away, 4)): a score close to that says nothing about the orientation."
        }
        if row.sameSpots > 0 { text += " \(row.sameSpots) more variants predict the same spots here." }
        return text
    }
}
