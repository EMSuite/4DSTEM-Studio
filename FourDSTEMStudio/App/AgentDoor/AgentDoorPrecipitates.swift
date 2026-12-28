//
//  AgentDoorPrecipitates.swift
//  Role: The agent door's precipitate objects controls (issue #228): the overlays, the minimum counted size, which phase result
//        the pane shows (phase map, objects, match distance), the thickness behind N_V (typed, or its source words from macTEM's
//        EELS method file in the Agent folder), variant counting with its phase, orientation relationship, tolerance and
//        agreement, and the CSV export into the Agent folder. get_precipitate_objects reads the table.
//

import Foundation
import ShellAgentDoor
import DiffractoOrientation
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

extension Mac4DSTEMAgentDoor {
    /// A name cannot say which of two phases is meant (#573).
    private static func sameNameText(_ name: String) -> String {
        "Two phases of the map are named \(name), so the name does not say which one is meant."
    }

    static let precipitateTools: [AgentTool] = [
        AgentTool(name: "set_precipitates", title: "Precipitate objects settings",
                  summary: "Sets the Precipitates section, only what is given: the overlays on the panes, the minimum counted size "
                      + "in scan pixels, which phase result the pane shows (phaseMap, objects, distance, or orientation: one phase's IPF-Z "
                      + "map, of a run from the structures), the thickness behind N_V "
                      + "(nm, with σ and source words, or the source words from macTEM's EELS method JSON in the Agent folder; "
                      + "clear_thickness takes it away), and variant counting (count_variants, its phase, the orientation relationship "
                      + "as a paper states it with the habit and its axis, the angle tolerance in degrees and "
                      + "the least agreement). Nothing is chosen for the relationship: without one the variant run says so. Needs a phase map. get_precipitate_objects reads the "
                      + "objects and N_V.",
                  input: .window,
                  parameters: [
                      AgentParameter("on_panes", .boolean, summary: "Draw the objects on the panes."),
                      AgentParameter("counted_only", .boolean, summary: "Draw only counted objects."),
                      AgentParameter("labels", .boolean, summary: "Draw labels."),
                      AgentParameter("colour_by", .choice(caseNames(PrecipitateColourBy.self)), summary: "phase, direction or variant."),
                      AgentParameter("minimum_size_px", .integer(1...1_000_000), summary: "Smaller objects are kept but not counted."),
                      AgentParameter("show", .choice(["phaseMap", "objects", "distance", "orientation"]), summary: "The phase result on the pane."),
                      AgentParameter("orientation_phase", .text, summary: "The phase whose orientations show orientation draws, by "
                                         + "its name in the map."),
                      AgentParameter("thickness_nm", .number(0.001...1_000_000), summary: "Specimen thickness, nm."),
                      AgentParameter("thickness_sigma_nm", .number(0...1_000_000), summary: "Its σ, nm."),
                      AgentParameter("thickness_source", .text, summary: "Where the thickness comes from, in words."),
                      AgentParameter("thickness_source_json", .text, summary: "macTEM's EELS method JSON in the Agent folder: the "
                                         + "source words come from it; the thickness stays the number given."),
                      AgentParameter("clear_thickness", .boolean, summary: "true takes the thickness away."),
                      AgentParameter("count_variants", .boolean, summary: "Name each object's orientation-relationship variant."),
                      AgentParameter("variant_phase", .text, summary: "The candidate phase whose variants are counted, by name."),
                      AgentParameter("orientation_relationship", .text,
                                     summary: "Two parallel pairs, precipitate first: \"(0 0 1) ∥ (1 1 1), [2 1 0] ∥ [1 -1 0]\" "
                                         + "(planes in (), directions in []); with variant_habit and variant_habit_axis. \"none\" "
                                         + "clears it."),
                      AgentParameter("variant_habit", .choice(["needle", "plate"]), summary: "A needle lies along its habit axis, a "
                                         + "plate stands on it."),
                      AgentParameter("variant_habit_axis", .text, summary: "The needle axis or plate normal as a direction of the "
                                         + "precipitate, \"[0 1 0]\"."),
                      AgentParameter("angle_tolerance_deg", .number(0.001...90), summary: "A pixel votes only this near a variant."),
                      AgentParameter("agreement_min", .number(0.01...1), summary: "Least share of an object's pixels for its variant."),
                  ],
                  acts: true) { call in
            guard let state = call.window?.state as? AppState else { return notAWindow }
            guard !state.agentBusy else { return busyRefusal }
            guard state.phaseMapping.map != nil else {
                return .refusal(status: 409, message: "There is no phase map yet; precipitate objects come from Map Phases (run_task).")
            }
            let a = call.arguments
            // Refused before anything is set, as the panel's own button and picker would be.
            if a["show"] == "orientation" || a["orientation_phase"] != nil, let blocker = state.phaseOrientationBlocker {
                return .refusal(status: 409, message: blocker)
            }
            var orientationPhase: Int?
            if let name = a["orientation_phase"] {
                let names = state.phaseMapping.map?.phaseNames ?? []
                guard let index = names.firstIndex(of: name) else {
                    return .refusal(status: 404, message: "No phase \(name) in the map; it has \(names.joined(separator: ", ")).")
                }
                guard names.filter({ $0 == name }).count == 1 else {
                    return .refusal(status: 409, message: sameNameText(name))
                }
                orientationPhase = index
            }
            var thickness = state.precipitateThickness
            if a["clear_thickness"] == "true" {
                thickness = nil
            } else if a["thickness_nm"] != nil || a["thickness_sigma_nm"] != nil || a["thickness_source"] != nil
                        || a["thickness_source_json"] != nil {
                let current = state.precipitateThickness
                guard let nm = a["thickness_nm"].flatMap(Double.init) ?? current?.nanometres else {
                    return .refusal(status: 400, message: "Give thickness_nm: the thickness is the person's or the agent's number.")
                }
                var source = a["thickness_source"] ?? current?.source ?? "typed value"
                var origin = current?.origin ?? .typed
                if let path = a["thickness_source_json"] {
                    switch readAgentText(path) {
                    case .failure(let refusal): return .refusal(status: refusal.status, message: refusal.message)
                    case .success(let text):
                        do {
                            let parsed = try ThicknessEntry.source(fromEELSMethodJSON: text)
                            source = parsed.text; origin = parsed.origin
                        } catch {
                            return .refusal(status: 422, message: "\(path) is not an EELS method file: \(error.localizedDescription)")
                        }
                    }
                }
                let entry = ThicknessEntry(nanometres: nm, sigmaNanometres: a["thickness_sigma_nm"].flatMap(Double.init)
                                               ?? current?.sigmaNanometres ?? 0, source: source, origin: origin)
                guard entry.isUsable else { return .refusal(status: 400, message: "That thickness is not usable: a positive nm and σ ≥ 0.") }
                thickness = entry
            }
            var variants = state.precipitateVariantSettings
            if let v = a["count_variants"] {
                let on = v == "true"
                if on != (variants != nil) { variants = on ? VariantSettings() : nil }
            }
            let variantKeys = ["variant_phase", "orientation_relationship", "variant_habit", "variant_habit_axis",
                               "angle_tolerance_deg", "agreement_min"]
            if variantKeys.contains(where: { a[$0] != nil }) {
                guard var next = variants else {
                    return .refusal(status: 409, message: "Variant counting is off; give count_variants true with these.")
                }
                if let phase = a["variant_phase"] {
                    let names = state.phaseMapping.map?.phaseNames ?? []
                    guard names.contains(phase) else {
                        return .refusal(status: 404, message: "No phase \(phase) in the map; it has \(names.joined(separator: ", ")).")
                    }
                    guard names.filter({ $0 == phase }).count == 1 else { return .refusal(status: 409, message: sameNameText(phase)) }
                    next.phaseName = phase
                }
                switch Self.variantRelationship(a, current: next.relationship) {
                case .failure(let refusal): return .refusal(status: refusal.status, message: refusal.message)
                case .success(let relationship): next.relationship = relationship
                }
                if let v = a["angle_tolerance_deg"].flatMap(Double.init) { next.toleranceDegrees = v }
                if let v = a["agreement_min"].flatMap(Double.init) { next.agreementMinimum = v }
                variants = next
            }
            // Everything was checked above, so a refused call has changed nothing (#573).
            // The minimum size goes first: the thickness and the variants record it with the objects.
            let minimumSize = a["minimum_size_px"].flatMap(Int.init)
            if let minimumSize { state.precipitateClassification.minimumObjectAreaPx = minimumSize }
            state.setPrecipitateThickness(thickness)
            state.setPrecipitateVariantSettings(variants)
            if let v = a["on_panes"] { state.precipitateOverlay.onPanes = v == "true" }
            if let v = a["counted_only"] { state.precipitateOverlay.countedOnly = v == "true" }
            if let v = a["labels"] { state.precipitateOverlay.labels = v == "true" }
            if let v = named(a["colour_by"], PrecipitateColourBy.self) { state.precipitateOverlay.colourBy = v }
            if minimumSize != nil { state.refreshPrecipitateObjectsProductIfShown() }
            if let orientationPhase { state.selectOrientationPhase(orientationPhase) }
            if let show = a["show"] {
                let pictures: [String: PhaseResultPicture] = ["phaseMap": .phaseMap, "objects": .objects, "distance": .distance,
                                                              "orientation": .orientation]
                if let picture = pictures[show] { state.showPhaseResult(picture) }
            }
            state.statusText = agentChangeLine("Precipitates", a)
            return .json(precipitateSettings(of: state))
        },
        AgentTool(name: "export_precipitates_csv", title: "Export precipitate objects CSV",
                  summary: "Saves every precipitate object and the per-phase summary as CSV into the Agent folder, as Export CSV… "
                      + "does, with the settings and provenance in its header. Needs \"Let agents save results there\"; never "
                      + "replaces a file.",
                  input: .window,
                  parameters: [AgentParameter("name", .text, summary: "The file name, sub-folders with /; .csv is added. Leave out for "
                                                  + "the dataset's name followed by _objects.")],
                  acts: true) { call in
            guard let state = call.window?.state as? AppState else { return notAWindow }
            guard !state.agentBusy else { return busyRefusal }
            guard let report = state.precipitateObjectReport else {
                return .refusal(status: 409, message: "There are no precipitate objects yet; they come from Map Phases.")
            }
            switch saveNewFile(Data(report.csv().utf8), named: call.arguments["name"], default: state.exportBaseName + "_objects",
                               extension: "csv") {
            case .failure(let refusal): return .refusal(status: refusal.status, message: refusal.message)
            case .success(let name):
                state.statusText = "An agent exported precipitate objects → \(name) in the Agent folder."
                return .json(["saved": name])
            }
        },
    ]

    /// The largest text file an agent may hand the app (a CIF, a thickness table): read on the main actor, so bounded (#310).
    static let agentTextByteLimit = 8 * 1024 * 1024

    /// A text file of the Agent folder, read whole; one larger than `agentTextByteLimit` is refused unread.
    static func readAgentText(_ path: String) -> Result<String, ToolRefusal> {
        switch folder.resolve(path) {
        case .failure(let refusal): return .failure(ToolRefusal(status: 404, message: refusal.message))
        case .success(let url):
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > agentTextByteLimit {
                return .failure(ToolRefusal(status: 413, message: "\(path) is \(size / 1_048_576) MB; a text file the door reads is "
                    + "at most \(agentTextByteLimit / 1_048_576) MB."))
            }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                return .failure(ToolRefusal(status: 404, message: "There is no readable text file \(path) in the Agent folder."))
            }
            return .success(text)
        }
    }

    /// The relationship `set_precipitates` asks for (#512): "none"; typed pairs with the habit and its axis (each taken from the
    /// standing relationship when not given); a 5.4 recipe's Al relationship by its case name in `orientation_relationship`, so old
    /// recipes replay (no tool offers it); or, with none of these, the standing one.
    static func variantRelationship(_ a: [String: String], current: VariantRelationship?) -> Result<VariantRelationship?, ToolRefusal> {
        let typed = a["orientation_relationship"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed == "none" { return .success(nil) }
        if let typed, let example = named(typed, OrientationRelationshipPreset.self) { return .success(VariantRelationship(example: example)) }
        guard typed != nil || a["variant_habit"] != nil || a["variant_habit_axis"] != nil else { return .success(current) }
        guard let pairs = typed ?? current?.pairs else {
            return .failure(ToolRefusal(status: 400, message: "Give orientation_relationship: two parallel pairs, precipitate first."))
        }
        guard let parsed = PhaseMappingSlot.parseOrientationRelationships(pairs), parsed.count == 2 else {
            return .failure(ToolRefusal(status: 400, message: VariantError.pairsDoNotRead(pairs).localizedDescription))
        }
        guard let habit = a["variant_habit"].flatMap(OrientationRelationshipPreset.Habit.init(rawValue:)) ?? current?.habit else {
            return .failure(ToolRefusal(status: 400, message: "Give variant_habit: needle or plate."))
        }
        let axisText = a["variant_habit_axis"]
        guard let axis = axisText.map(PhaseMappingSlot.parseZoneAxis) ?? current?.habitAxis else {
            return .failure(ToolRefusal(status: 400, message: axisText.map { "\($0) is not a direction [u v w]." }
                                            ?? "Give variant_habit_axis: the needle axis or plate normal, \"[u v w]\" of the precipitate."))
        }
        guard axis != .zero else { return .failure(ToolRefusal(status: 400, message: VariantError.habitAxisIsZero.localizedDescription)) }
        let next = VariantRelationship(pairs: pairs, habit: habit, habitAxis: axis)
        // The standing example's own pairs, habit and axis given back unchanged stay that example.
        if let example = current?.example, next.pairs == example.pairsText, habit == example.habit, axis == example.habitAxis { return .success(current) }
        return .success(next)
    }

    static func precipitateSettings(of state: AppState) -> [String: Any] {
        let overlay = state.precipitateOverlay
        var out: [String: Any] = [
            "on_panes": overlay.onPanes, "counted_only": overlay.countedOnly, "labels": overlay.labels,
            "colour_by": caseName(overlay.colourBy),
            "minimum_size_px": state.precipitateClassification.minimumObjectAreaPx,
            "shown": AgentJSON.orNull(state.displayedProduct?.kind),
            "orientation_refusal": AgentJSON.orNull(state.phaseOrientationBlocker),
        ]
        if state.phaseOrientationBlocker == nil, let phase = state.resolvedOrientationPhase {
            out["orientation_phase"] = AgentJSON.orNull(state.phaseMapping.map?.phaseNames[phase])
        } else {
            out["orientation_phase"] = NSNull()
        }
        if let t = state.precipitateThickness {
            out["thickness"] = ["nm": t.nanometres, "sigma_nm": t.sigmaNanometres, "source": t.source] as [String: Any]
        } else {
            out["thickness"] = NSNull()
        }
        if let v = state.precipitateVariantSettings {
            out["variants"] = ["phase": AgentJSON.orNull(v.phaseName), "orientation_relationship": AgentJSON.orNull(v.relationship?.pairs),
                               "habit": AgentJSON.orNull(v.relationship?.habit.rawValue),
                               "habit_axis": AgentJSON.orNull(v.relationship?.habitAxisText),
                               "example": AgentJSON.orNull(v.relationship?.example.map { caseName($0) }),
                               "example_citation": AgentJSON.orNull(v.relationship?.example?.citation),
                               "warning": AgentJSON.orNull(state.precipitateObjectReport?.variantWarning),
                               "angle_tolerance_deg": AgentJSON.number(v.toleranceDegrees),
                               "agreement_min": v.agreementMinimum,
                               "unavailable": AgentJSON.orNull(state.precipitateObjectReport?.variantUnavailable)] as [String: Any]
        } else {
            out["variants"] = NSNull()
        }
        return out
    }
}
