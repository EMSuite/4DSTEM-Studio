//
//  AgentDoorPhases.swift
//  Role: The agent door's phase list tools (issue #192): an agent puts the phases of Map Phases together from CIFs in the Agent
//        folder, marks the matrix, sets a phase's own excitation slab (and, with typed zone axes, its zone axis and relationship
//        to the matrix), and takes a phase out — what the phase list's Add Phase menu, matrix picker, fields and minus button do.
//        Map Phases then runs by run_task, and get_window's phase_mapping.last_run says what the map found.
//
//  A phase is named by its index in get_window's phase_mapping.phases (from 0), since the same structure can be in the list twice
//  (typed zone axes). Every change writes an Output line that names the agent and the phase.
//

import Foundation
import ShellAgentDoor
import DiffractoOrientation
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

extension Mac4DSTEMAgentDoor {
    static let phaseTools: [AgentTool] = [
        AgentTool(name: "add_phase", title: "Add phase",
                  summary: "Adds a phase to Map Phases' phase list: a CIF file in the Agent folder, as Add Phase > From CIF file "
                      + "does, or a phase of My Phases by phase_id (list_phases names them; fetch_phase adds a Materials Project "
                      + "entry), as the Add Phase sheet does. The first phase in an empty list is the matrix; is_matrix true makes this one the matrix instead. "
                      + "Answers the phase list (get_window's phase_mapping).",
                  input: .window,
                  parameters: [
                      AgentParameter("path", .text, summary: "The CIF, relative to the Agent folder, as list_agent_folder names it."),
                      AgentParameter("phase_id", .text, summary: "A phase of My Phases by its id, instead of a CIF."),
                      AgentParameter("is_matrix", .boolean, summary: "Make this phase the matrix (default false)."),
                  ],
                  acts: true) { call in
            guard let state = call.window?.state as? AppState else { return notAWindow }
            guard !state.agentBusy else { return busyRefusal }
            if let id = call.arguments["phase_id"] {
                guard call.arguments["path"] == nil else { return .refusal(status: 400, message: "Give path or phase_id, not both.") }
                switch libraryPhase(id: id) {
                case .failure(let refusal): return .refusal(status: refusal.status, message: refusal.message)
                case .success(let phase):
                    let model = state.useLibraryPhase(phase, as: .phase)
                    let product = state.phaseMapping
                    if call.arguments["is_matrix"] == "true" { markMatrix(product.phases.count - 1, in: product) }
                    let role = product.phases.last?.isMatrix == true ? " as the matrix" : ""
                    state.statusText = "An agent added the phase \(quotedAgentText(model.displayName))\(role) from My Phases."
                    return .json(phaseMappingSettings(of: state))
                }
            }
            guard call.arguments["path"] != nil else { return .refusal(status: 400, message: "Give path (a CIF) or phase_id.") }
            let file: URL
            switch folder.resolve(call.arguments["path"] ?? "") {
            case .success(let url): file = url
            case .failure(let refusal): return .refusal(status: 404, message: refusal.message)
            }
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder), !isFolder.boolValue else {
                return .refusal(status: 404, message: noFileMessage(file))
            }
            let model: CrystalModel
            do {
                model = try state.importCrystalModelOrThrow(from: file, selectsForOrientation: false)
            } catch {
                return .refusal(status: 422, message: "\(file.lastPathComponent) is not a usable CIF: "
                    + ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription))
            }
            state.addPhaseMappingSlot(model)
            let product = state.phaseMapping
            if call.arguments["is_matrix"] == "true" { markMatrix(product.phases.count - 1, in: product) }
            let role = product.phases.last?.isMatrix == true ? " as the matrix" : ""
            state.statusText = "An agent added the phase \(quotedAgentText(model.displayName))\(role) from \(quotedAgentText(file.lastPathComponent))."
            return .json(phaseMappingSettings(of: state))
        },
        AgentTool(name: "set_phase", title: "Change a phase",
                  summary: "Changes one phase of Map Phases' phase list, as its row and the matrix picker do; only what is given. "
                      + "The excitation slab is how far from the Bragg condition this phase's reflections still count as excited: "
                      + "a thin plate or needle needs more than the bulk (empty is the default, py4DSTEM's 0.06 Å⁻¹ for a structures "
                      + "run). Zone axis and relationship are used only with typed zone axes (set_phase_mapping orientation_source).",
                  input: .window,
                  parameters: [
                      AgentParameter("index", .integer(0...999), summary: "The phase, by its index in get_window's "
                                         + "phase_mapping.phases (from 0).", required: true),
                      AgentParameter("is_matrix", .boolean, summary: "true makes this phase the matrix (exactly one is). To "
                                         + "change the matrix, mark the other phase."),
                      AgentParameter("excitation_slab_inv_angstrom", .number(0.001...1), summary: "This phase's own "
                                         + "excitation slab, Å⁻¹."),
                      AgentParameter("clear_excitation_slab", .boolean, summary: "true goes back to the default slab."),
                      AgentParameter("zone_axis", .text, summary: "Typed zone axes: the beam direction as \"u v w\", e.g. \"0 0 1\"."),
                      AgentParameter("orientation_relationship", .text, summary: "Typed zone axes: parallel lattice vectors to "
                                         + "the matrix as a paper states them, e.g. \"(002) ∥ (200)\"; empty is any rotation."),
                  ],
                  acts: true) { call in
            guard let state = call.window?.state as? AppState else { return notAWindow }
            guard !state.agentBusy else { return busyRefusal }
            let product = state.phaseMapping
            guard let index = call.arguments["index"].flatMap(Int.init), product.phases.indices.contains(index) else {
                return .refusal(status: 404, message: noPhase(call.arguments["index"], product))
            }
            if call.arguments["is_matrix"] == "false", product.phases[index].isMatrix {
                return .refusal(status: 409, message: "Exactly one phase is the matrix; mark another phase as the matrix instead.")
            }
            if call.arguments["clear_excitation_slab"] == "true", call.arguments["excitation_slab_inv_angstrom"] != nil {
                return .refusal(status: 400, message: "Give excitation_slab_inv_angstrom or clear_excitation_slab, not both.")
            }
            var axis: SIMD3<Int>?
            if let text = call.arguments["zone_axis"] {
                guard let parsed = PhaseMappingSlot.parseZoneAxis(text) else {
                    return .refusal(status: 400, message: "zone_axis must be three whole numbers like \"0 0 1\", not \(text).")
                }
                axis = parsed
            }
            if let text = call.arguments["orientation_relationship"],
               PhaseMappingSlot.parseOrientationRelationships(text) == nil {
                return .refusal(status: 400, message: "orientation_relationship must be pairs like \"(002) ∥ (200)\", not \(text).")
            }
            let id = product.phases[index].id
            product.updatePhase(id: id) { slot in
                if let value = call.arguments["excitation_slab_inv_angstrom"].flatMap(Double.init) {
                    slot.excitationSlabInvAngstrom = value
                }
                if call.arguments["clear_excitation_slab"] == "true" { slot.excitationSlabInvAngstrom = nil }
                if let axis { slot.u = axis.x; slot.v = axis.y; slot.w = axis.z }
                if let text = call.arguments["orientation_relationship"] { slot.orientationRelationshipText = text }
            }
            if call.arguments["is_matrix"] == "true" { markMatrix(index, in: product) }
            var changes = call.arguments
            changes["index"] = nil
            state.statusText = agentChangeLine("the phase \(product.phases[index].model.displayName)", changes)
            return .json(phaseMappingSettings(of: state))
        },
        AgentTool(name: "remove_phase", title: "Remove phase",
                  summary: "Takes a phase out of Map Phases' phase list, as its minus button does (Edit > Undo puts it back). "
                      + "Removing the matrix makes the first remaining phase the matrix.",
                  input: .window,
                  parameters: [AgentParameter("index", .integer(0...999), summary: "The phase, by its index in get_window's "
                                                  + "phase_mapping.phases (from 0).", required: true)],
                  acts: true) { call in
            guard let state = call.window?.state as? AppState else { return notAWindow }
            guard !state.agentBusy else { return busyRefusal }
            let product = state.phaseMapping
            guard let index = call.arguments["index"].flatMap(Int.init), product.phases.indices.contains(index) else {
                return .refusal(status: 404, message: noPhase(call.arguments["index"], product))
            }
            let slot = product.phases[index]
            state.removePhaseMappingSlot(slotID: slot.slotID)
            state.statusText = "An agent removed the phase \(quotedAgentText(slot.model.displayName))."
            return .json(phaseMappingSettings(of: state))
        },
        AgentTool(name: "map_phases_in_region", title: "Map Phases in a region",
                  summary: "Runs Map Phases on a rectangle of the scan only, to try a setting on a few hundred positions before "
                      + "run_task maps the whole scan. Needs orientation_source structures. The numbers are those of a scan cut to "
                      + "the rectangle: a relationship is learned from its positions alone, so include several precipitates. It "
                      + "replaces the map on screen; no precipitate objects are made from it and a replay does not run it. It "
                      + "answers at once with a run_id; phase_mapping.last_run then says the region and the counts inside it.",
                  input: .window,
                  parameters: [
                      AgentParameter("x", .integer(0...1_000_000), summary: "Left edge, scan pixels from 0.", required: true),
                      AgentParameter("y", .integer(0...1_000_000), summary: "Top edge, scan pixels from 0.", required: true),
                      AgentParameter("width", .integer(1...1_000_000), summary: "Positions across.", required: true),
                      AgentParameter("height", .integer(1...1_000_000), summary: "Positions down.", required: true),
                  ],
                  acts: true) { call in
            guard let state = call.window?.state as? AppState else { return notAWindow }
            guard !state.agentBusy else { return busyRefusal }
            guard let scan = state.descriptor else { return .refusal(status: 404, message: "This window has no dataset open.") }
            guard state.phaseMapping.orientationSource == .structures else {
                return .refusal(status: 409, message: AppState.phaseMapRegionNeedsStructures)
            }
            let given = call.arguments
            guard let x = given["x"].flatMap(Int.init), let y = given["y"].flatMap(Int.init),
                  let width = given["width"].flatMap(Int.init), let height = given["height"].flatMap(Int.init) else {
                return .refusal(status: 400, message: "Give x, y, width and height.")
            }
            let region = PhaseMapRegion(x: x, y: y, width: width, height: height)
            guard width <= scan.rx - x, height <= scan.ry - y else {
                return .refusal(status: 400, message: "The region (\(region.text)) does not lie in the scan of \(scan.rx) × \(scan.ry) positions.")
            }
            // The room of the run, by the sidebar's route, as select_task goes there.
            if state.navigation.workspaceArea != AnalysisMode.phaseMapping.workspaceArea { state.selectWorkspace(AnalysisMode.phaseMapping.workspaceArea) }
            if state.navigation.analysisMode != .phaseMapping { state.changeMode(.phaseMapping) }
            state.statusText = "An agent started Map Phases on part of the scan: \(region.text)."
            let id = state.agentRunWithOutcome("map_phases_in_region") { await state.runPhaseMapping(region: region) }
            return .json(["started": "map_phases_in_region", "region": [x, y, width, height], "run_id": id])
        },
        AgentTool(name: "match_pattern", title: "Match at one position",
                  summary: "Ranks every variant of every candidate phase at one scan position of the last Map Phases run "
                      + "(orientation_source structures), best first, with the map's own score: the mean distance in Å⁻¹, lower is "
                      + "better. margin is the lead over the next row; rotated_away_score is the same spots turned away from their "
                      + "fit. It ranks and does not decide: a wrong phase can be first, so read a small margin, or a score near "
                      + "rotated_away_score, as undecided. Variants with the same spots are one row (same_spots). "
                      + "phases_not_compared names the phases that learned no relationship to the matrix. Without x and y it "
                      + "reads the selected position.",
                  input: .window,
                  parameters: [
                      AgentParameter("x", .integer(0...1_000_000), summary: "Scan column from 0."),
                      AgentParameter("y", .integer(0...1_000_000), summary: "Scan row from 0."),
                  ]) { call in
            guard let state = call.window?.state as? AppState else { return notAWindow }
            let x = call.arguments["x"].flatMap(Int.init) ?? state.selectedScan.x
            let y = call.arguments["y"].flatMap(Int.init) ?? state.selectedScan.y
            let (request, refusal) = state.phaseVariantRequest(x: x, y: y)
            guard let request else { return .refusal(status: 409, message: refusal) }
            switch request.answer() {
            case .unavailable(let reason):
                return .refusal(status: 409, message: reason)
            case .ranking(let ranking):
                let rows: [[String: Any]] = ranking.rows.prefix(20).map { row in
                    ["phase": row.phase, "relationship": row.relationship, "variant": row.variant, "same_spots": row.sameSpots,
                     "score_inv_angstrom": AgentJSON.number(row.score), "margin_inv_angstrom": AgentJSON.number(row.margin),
                     "rotated_away_score_inv_angstrom": AgentJSON.number(row.rotatedAwayScore),
                     "disks_beside_the_matrix_matched": row.matchedOwn] as [String: Any]
                }
                return .json(["position": [x, y], "disks": ranking.vectorCount, "disks_not_the_matrix": ranking.ownVectorCount,
                              "candidates": rows, "candidates_total": ranking.rows.count,
                              "phases_not_compared": ranking.unranked])
            }
        },
    ]

    /// The matrix picker's rule: exactly one phase is the matrix.
    static func markMatrix(_ index: Int, in product: PhaseMappingProduct) {
        for i in product.phases.indices { product.phases[i].isMatrix = i == index }
    }

    private static func noPhase(_ given: String?, _ product: PhaseMappingProduct) -> String {
        product.phases.isEmpty
            ? "The phase list is empty; add_phase adds one."
            : "There is no phase \(given ?? "") in the list; the indexes are 0 to \(product.phases.count - 1)."
    }

    /// What the last Map Phases run found, as an agent judges it: how many positions each phase won, the matrix, the positions
    /// nothing explained, where the orientations came from, the relationships a structures run learned and the slab each phase
    /// was searched with, whether the settings moved since, and the evidence at the selected scan position. Null before a run.
    static func phaseMappingLastRun(of state: AppState) -> Any {
        let product = state.phaseMapping
        guard let map = product.map, let run = product.lastRun else { return NSNull() }
        let counts = map.phaseCounts
        let detail = product.runDetail
        let perPhase: [[String: Any]] = map.phaseNames.indices.map { i in
            ["name": map.phaseNames[i], "is_matrix": i == map.matrixPhaseIndex,
             "positions": counts.indices.contains(i) ? counts[i] : 0] as [String: Any]
        }
        return [
            "orientation_source": run.orientationSource.rawValue,
            "positions": map.width * map.height - (detail?.notRunCount ?? 0),
            "region": AgentJSON.orNull(run.region.map { [$0.x, $0.y, $0.width, $0.height] }),
            "phases": perPhase,
            "matrix": map.count(of: .matrix),
            "indexed": map.count(of: .indexed),
            "not_indexed": map.count(of: .notIndexed),
            "not_indexed_reasons": (detail?.notIndexedByReason(map) ?? []).map {
                ["reason": $0.reason.displayName, "positions": $0.count] as [String: Any]
            } as [[String: Any]],
            "no_data": PhaseMapPresentation.noPeaksCount(map, detail: detail),
            "legend": PhaseMapPresentation.legend(map, detail: detail).map { row in
                ["label": row.label, "rgb": [Int(row.color.r), Int(row.color.g), Int(row.color.b)],
                 "stripe_rgb": AgentJSON.orNull(row.stripe.map { [Int($0.r), Int($0.g), Int($0.b)] }),
                 "positions": row.count] as [String: Any]
            } as [[String: Any]],
            "legend_note": "Matrix positions won by challenge carry a lighter stripe over the matrix ground; they are counted "
                + "in the matrix too, as the not-indexed reasons are in not indexed. No peaks and, for a region [x, y, width, "
                + "height], every position outside it are transparent and in no count. export_result data writes every position's numbers.",
            "learned_relationships": run.learnedRelationships,
            "excitation_slabs": run.excitationSlabs,
            "fitted_matrix_distortion": AgentJSON.orNull(run.matrixDistortion),
            "reach_inv_angstrom": AgentJSON.number(run.libraryKMaxInvAngstrom),
            "worst_chance_match_percent": AgentJSON.number(run.worstChanceMatchPercent),
            "settings_changed_since": product.isStale,
            "selected_position": AgentJSON.orNull(state.phaseMappingEvidenceLine),
        ] as [String: Any]
    }
}
