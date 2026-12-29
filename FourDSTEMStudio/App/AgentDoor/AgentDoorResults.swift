//
//  AgentDoorResults.swift
//  Role: The agent door's saving, exporting and comparing (issue #229): Save to Session, the data, bundle and figure exports into
//        the Agent folder, the A/B comparison of saved results, the quality field, Rewind to Here and Reopen at Full Extent.
//
//  Exports go only into the Agent folder, behind "Let agents save results there", and never replace a file; they use the writers
//  the Export menu uses, so a file means the same whichever door wrote it.
//

import Foundation
import ShellAgentDoor
import ShellSpectroscopy
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

extension Mac4DSTEMAgentDoor {

    /// A new file's place in the Agent folder: the name made by `fileName`, refused when anything of that name exists.
    static func newAgentFolderTarget(_ given: String?, default fallback: String, extension ext: String) -> Result<URL, ToolRefusal> {
        guard savesAllowed else {
            return .failure(ToolRefusal(status: 403, message: "Saving is off. Ask the person to turn on \"Let agents save results "
                + "there\" in \(AppName.display)'s Settings > Agents."))
        }
        guard let root = folder.url else { return .failure(ToolRefusal(status: 404, message: folder.missingMessage)) }
        switch fileName(given, default: fallback, extension: ext) {
        case .failure(let refusal): return .failure(ToolRefusal(status: 400, message: refusal.message))
        case .success(let name): return newFileTarget(name, in: root)
        }
    }

    /// Writes a new file of the Agent folder that a writer makes by path (HDF5), as exclusively as `Data.write(.withoutOverwriting)`
    /// writes the PNGs (#310): the writer fills a file in this Mac's temporary folder, whose bytes then go into `target` opened
    /// with O_CREAT | O_EXCL | O_NOFOLLOW, so a file or link that appeared at `target` after the check is never replaced or followed.
    ///
    /// #514: the file was built on the Agent folder's own volume and published there with `renamex_np(RENAME_EXCL)`. On an exFAT
    /// drive the export failed with "Operation not supported": exFAT has neither that rename nor, likely, the lock HDF5 takes on
    /// the file it writes. The scratch now lives on the temporary folder's volume (APFS: both work), and the target needs only
    /// O_EXCL, which every volume macOS writes has. A copy that fails leaves no part file behind.
    nonisolated static func writeNewFile(at target: URL, _ write: (URL) throws -> Void) throws {
        let scratchFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("agent-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratchFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratchFolder) }   // try? OK: a leftover scratch folder holds no result
        let scratch = scratchFolder.appendingPathComponent(target.lastPathComponent)
        try write(scratch)
        try copyAsNewFile(from: scratch, to: target)
    }

    /// `source`'s bytes as a NEW file at `target` (O_EXCL, links not followed); `target` is removed again when the copy fails.
    nonisolated static func copyAsNewFile(from source: URL, to target: URL) throws {
        let fd = open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
        guard fd >= 0 else {
            let code = errno
            if code == EEXIST { throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: target.path]) }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            while let chunk = try input.read(upToCount: 8 << 20), !chunk.isEmpty { try output.write(contentsOf: chunk) }
            try output.synchronize()
            try output.close()
        } catch {
            try? output.close()
            unlink(target.path)   // the file this call created, never another's: O_EXCL made it ours
            throw error
        }
    }

    static let resultTools: [AgentTool] = [
        AgentTool(name: "save_to_session", title: "Save to Session",
                  summary: "Keeps the displayed result with this dataset in its session file, as Save to Session does: it appears "
                      + "in Results and survives reopening. get_window's session lists the saved results.",
                  input: .window,
                  parameters: [AgentParameter("ask_person", .boolean, summary: "true: when this dataset's session file has no place yet "
                                                  + "and the dataset is outside the Agent folder, the Mac's Save dialog asks the person.")],
                  acts: true) { call in
            guard let state = call.window?.state as? AppState else { return notAWindow }
            if let reason = ResultsActionReason.saveToSession(
                isLoading: state.datasetSession.isLoading, hasDisplayedProduct: state.displayedProduct != nil,
                isBusy: state.isBusy, sidecarRefusal: state.gates.sidecarRewriteRefusal()) {
                return .refusal(status: 409, message: reason)
            }
            if let refusal = prepareSidecarPlace(state, askPerson: call.arguments["ask_person"] == "true") {
                return .refusal(status: refusal.status, message: refusal.message)
            }
            state.saveCurrentResultToSessionSidecar()
            state.statusText = "An agent saved the result to the session. " + state.statusText
            // The write runs on; the new result is listed once it lands (get_window's session, when busy is false).
            return .json(["saving": AgentJSON.orNull(state.displayedProduct?.kind), "saved_before": savedResults(of: state)])
        },
        AgentTool(name: "save_session", title: "Save Session",
                  summary: "Keeps the whole analysis with this dataset in its session file, as File > Save Session does: the "
                      + "calibration, the detected disks, the strain, orientation and phase maps as maps to work with after a "
                      + "reopen, and the recipe. A picture for Results is save_to_session. get_window's session names what the file "
                      + "holds (kept_maps) and what it does not (unsaved_results); last_run says how the save ended.",
                  input: .window,
                  parameters: [AgentParameter("ask_person", .boolean, summary: "true: when this dataset's session file has no place yet "
                                                  + "and the dataset is outside the Agent folder, the Mac's Save dialog asks the person.")],
                  acts: true) { call in
            guard let state = call.window?.state as? AppState else { return notAWindow }
            guard !state.agentBusy else { return busyRefusal }
            guard state.descriptor != nil else { return .refusal(status: 404, message: "This window has no dataset open.") }
            if let reason = state.gates.sidecarRewriteRefusal() { return .refusal(status: 409, message: reason) }
            if let refusal = prepareSidecarPlace(state, askPerson: call.arguments["ask_person"] == "true") {
                return .refusal(status: refusal.status, message: refusal.message)
            }
            state.statusText = "An agent saves the session."
            let unsaved = state.unsavedResults.map(\.rawValue)
            let id = state.agentRunWithOutcome("save_session") {
                // An alert this save raised is in the record already; one from before it is not this save's.
                await state.saveSession() ? .published : .failed(state.statusText)
            }
            return .json(["saving": true, "unsaved_before": unsaved, "run_id": id])
        },
        AgentTool(name: "export_result", title: "Export result",
                  summary: "Writes the displayed result into the Agent folder as the Export menu does: data (the numbers behind "
                      + "the view, an EMD RealSlice .h5; for the phase map, the phase label, verdict, distance, contrast and matched count of every "
                      + "position), bundle (every strain and orientation field of the session, one .h5) or "
                      + "figure (the result and the pattern side by side, in the format Settings names). Needs \"Let agents save "
                      + "results there\"; never replaces a file. It answers once the file is written, or with the error when it is "
                      + "not; get_window's operation.last_export keeps the outcome.",
                  input: .window,
                  parameters: [
                      AgentParameter("what", .choice(["data", "bundle", "figure"]), summary: "What to write.", required: true),
                      AgentParameter("name", .text, summary: "The file name, sub-folders with /; the extension is added."),
                      AgentParameter("figure_panels", .text, summary: "Figure only: the panels, comma-separated ids (result, pattern, "
                                         + "map.eds); leave out for every panel there is."),
                      AgentParameter("figure_detector", .boolean, summary: "Figure only: outline the virtual detector on the pattern."),
                      AgentParameter("figure_format", .choice(caseNames(ExportFigureFormat.self)),
                                     summary: "Figure only: png, pdf or tiff. Kept for later figures, as the picker keeps it."),
                      AgentParameter("figure_size", .choice(ExportImageScale.allCases.map(\.rawValue)),
                                     summary: "Figure only: 1x, 2x or 3x pixels. Kept, as the picker keeps it."),
                      AgentParameter("figure_regions", .boolean, summary: "Figure only: outline the selected region on the EDS maps."),
                  ],
                  acts: true) { call in
            guard let state = call.window?.state as? AppState else { return notAWindow }
            guard !state.agentBusy else { return busyRefusal }
            guard let descriptor = state.descriptor else { return .refusal(status: 404, message: "This window has no dataset open.") }
            let what = call.arguments["what"] ?? ""
            if what == "figure" {
                let choices = state.figureChoices
                var chosen = Set(choices.filter(\.isDefault).map(\.id))
                if let wanted = call.arguments["figure_panels"] {
                    chosen = Set(wanted.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
                    let unknown = chosen.subtracting(choices.map(\.id))
                    guard unknown.isEmpty, !chosen.isEmpty else {
                        return .refusal(status: 404, message: "This window's figure panels are "
                            + choices.map(\.id).joined(separator: ", ") + ".")
                    }
                }
                guard !chosen.isEmpty else { return .refusal(status: 409, message: "There is nothing to put in a figure yet.") }
                if let v = named(call.arguments["figure_format"], ExportFigureFormat.self) { state.preferences.figureFormat = v }
                if let v = call.arguments["figure_size"].flatMap(ExportImageScale.init(rawValue:)) { state.preferences.exportScale = v }
                if let v = call.arguments["figure_regions"], state.hasSpectrumImage { state.edxRoom.exportRegions = v == "true" }
                let detector = call.arguments["figure_detector"].map { $0 == "true" }
                let file: FigureFile
                do { file = try state.figureFile(chosen: chosen, detector: detector) } catch {
                    return .refusal(status: 409, message: error.localizedDescription)
                }
                let ext = caseName(file.format)
                let stem = (file.suggestedName as NSString).deletingPathExtension
                switch saveNewFile(file.data, named: call.arguments["name"], default: stem, extension: ext) {
                case .failure(let refusal): return .refusal(status: refusal.status, message: refusal.message)
                case .success(let name):
                    state.statusText = "An agent exported the figure → \(name) in the Agent folder."
                    return .json(["saved": name])
                }
            }
            let maps: [ScalarResultMap]
            let fallback: String
            if what == "bundle" {
                guard let bundle = state.scientificBundleMaps() else {
                    return .refusal(status: 409, message: "Compute a strain or orientation map before exporting a bundle.")
                }
                maps = bundle; fallback = state.exportBaseName + "_scientific_bundle"
            } else {
                if let phaseFields = state.phaseMapDataExportMaps() {
                    maps = phaseFields; fallback = state.exportBaseName + "_phase_map"
                } else {
                    guard let map = state.productDataExportMap() else {
                        return .refusal(status: 409, message: "This view has no scalar data to export.")
                    }
                    maps = [map]; fallback = state.exportBaseName + "_" + String(map.kind.map { $0.isLetter || $0.isNumber ? $0 : "_" })
                }
            }
            let target: URL
            switch newAgentFolderTarget(call.arguments["name"], default: fallback, extension: "h5") {
            case .failure(let refusal): return .refusal(status: refusal.status, message: refusal.message)
            case .success(let url): target = url
            }
            let calibration = state.sessionPixelCalibration(descriptor: descriptor)
            // Written before the answer (#514), so the answer is the outcome: a result's fields are scan-sized maps, a fraction of a
            // second to write. The window is not busy (checked above), so no read holds the HDF5 lock for long.
            do {
                try writeNewFile(at: target) { scratch in
                    try BraggVectorEMDWriter.writeScientificBundle(maps: maps, calibration: calibration, to: scratch,
                                                                   sourcePath: descriptor.filePath)
                }
            } catch {
                state.agentExportFailed(target.lastPathComponent, error)
                return .refusal(status: 500, message: "\(target.lastPathComponent) was not written: \(error.localizedDescription)")
            }
            state.recordExportRun(format: what == "bundle" ? "emd_scientific_bundle" : "emd_realslice",
                                  fileName: target.lastPathComponent, productKind: maps.first?.kind,
                                  productIsPartOfScan: maps.first?.provenance["scan_region"] != nil)
            state.agentLastExport = AgentExportOutcome(file: target.lastPathComponent, state: .written)
            state.statusText = "An agent exported \(maps.count) field(s) → \(target.lastPathComponent) in the Agent folder."
            return .json(["saved": folder.relativePath(of: target), "fields": maps.map(\.kind),
                          "bytes": (try? FileManager.default.attributesOfItem(atPath: target.path)[.size] as? Int) ?? NSNull()])
        },
        AgentTool(name: "compare_results", title: "Compare saved results",
                  summary: "Loads saved results of this session into the comparison's A and B, as Set as A and Set as B do, or clears "
                      + "it. Name a result by its id or display name, as get_window's session.saved_results lists them. Nothing "
                      + "is recomputed; select_task workspace results shows the comparison and get_result_image draws it.",
                  input: .window,
                  parameters: [
                      AgentParameter("a", .text, summary: "The saved result for A."),
                      AgentParameter("b", .text, summary: "The saved result for B."),
                      AgentParameter("clear", .boolean, summary: "true empties the comparison."),
                  ],
                  acts: true) { call in
            guard let state = call.window?.state as? AppState else { return notAWindow }
            guard !state.agentBusy else { return busyRefusal }
            if call.arguments["clear"] == "true" { state.clearComparison() }
            let saved = state.sessionInventory.results
            let slots: [(String, ComparisonSlot)] = [("a", .a), ("b", .b)]
            var loads: [(SessionResultDescriptor, ComparisonSlot)] = []
            for (key, slot) in slots {
                guard let wanted = call.arguments[key] else { continue }
                guard let result = saved.first(where: { $0.id == wanted }) ?? saved.first(where: { $0.displayName == wanted }) else {
                    return .refusal(status: 404, message: "No saved result \(wanted); this session has "
                        + (saved.isEmpty ? "none (save_to_session)." : saved.map(\.displayName).joined(separator: ", ") + "."))
                }
                loads.append((result, slot))
            }
            state.statusText = agentChangeLine("the comparison", call.arguments)
            let id = state.agentRun("compare_saved_results") {
                for (result, slot) in loads { await state.loadSavedSessionResult(result, into: slot) }
            }
            return .json(["loading": loads.map { ["slot": $0.1 == .a ? "a" : "b", "id": $0.0.id] }, "run_id": id,
                          "saved_results": savedResults(of: state)])
        },
        AgentTool(name: "show_quality_field", title: "Inspect quality field",
                  summary: "Shows the quality field paired with the displayed result instead of the result (true) or the result "
                      + "again (false), as the pane's toggle does, and answers the field's name, units and range. Display only: exports, saved "
                      + "products and get_result_image keep the result; get_window_image shows the pane with the field.",
                  input: .window,
                  parameters: [AgentParameter("show", .boolean, summary: "true shows the quality field.", required: true)],
                  acts: true) { call in
            guard let state = call.window?.state as? AppState else { return notAWindow }
            let show = call.arguments["show"] == "true"
            if show, state.displayedProduct?.qualityFields.first == nil {
                return .refusal(status: 409, message: "The displayed result carries no quality field.")
            }
            state.resultPresentation.inspectQualityField = show
            state.statusText = "An agent " + (show ? "showed" : "hid") + " the quality field."
            var answer: [String: Any] = ["quality_field_shown": show]
            // The field's own numbers: get_result_image draws the result as exported, not the inspected field (an export never
            // carries it), so an agent judges the field by these and by get_window_image's result pane.
            if let field = state.displayedQualityField {
                let finite = field.image.pixels.filter(\.isFinite)
                answer["quality_field"] = ["name": field.name, "units": field.units, "finite_pixels": finite.count,
                                           "min": AgentJSON.number(finite.min().map(Double.init)),
                                           "max": AgentJSON.number(finite.max().map(Double.init)),
                                           "mean": AgentJSON.number(finite.isEmpty ? nil
                                               : finite.reduce(0.0) { $0 + Double($1) } / Double(finite.count))] as [String: Any]
            }
            return .json(answer)
        },
        AgentTool(name: "rewind_lineage", title: "Rewind to Here",
                  summary: "Puts the settings of a recorded step back, as Rewind to Here does: name the step by its id from get_lineage. "
                      + "Later steps stay recorded; their tasks re-run them. It answers at once.",
                  input: .window,
                  parameters: [AgentParameter("step", .text, summary: "The step's id, from get_lineage.", required: true)],
                  acts: true) { call in
            guard let state = call.window?.state as? AppState else { return notAWindow }
            guard !state.agentBusy else { return busyRefusal }
            let step = call.arguments["step"] ?? ""
            if case .failure(let refusal) = state.replay.lineage.rewindPlan(to: step) {
                return .refusal(status: 404, message: refusal.description)
            }
            let id = state.agentRunWithOutcome("rewind_lineage") {
                await state.rewindLineage(to: step).map { AnalysisRunOutcome.failed($0) }
            }
            return .json(["rewinding_to": step, "run_id": id,
                          "note": "get_window's operation.last_run says when it is done, and why if it was refused."])
        },
        AgentTool(name: "reopen_full_extent", title: "Reopen at Full Extent",
                  summary: "Reopens a cropped or binned dataset at its full extent and replays the recorded recipe on it, as Reopen at "
                      + "Full Extent does. It answers at once; get_window says busy until the replay is done.",
                  input: .window, parameters: [discardUnsavedParameter], acts: true) { call in
            guard let state = call.window?.state as? AppState else { return notAWindow }
            guard !state.agentBusy else { return busyRefusal }
            guard state.hasDataset else { return .refusal(status: 404, message: "This window has no dataset open.") }
            if let refusal = openRefusal(state, discardUnsaved: call.arguments["discard_unsaved"] == "true", by: .reopenWhole) { return refusal }
            state.statusText = "An agent pressed Reopen at Full Extent."
            let id = state.agentRunWithOutcome("reopen_full_extent") {
                let earlier = state.replayRun.startedAt
                await state.promoteAndReplayRecipe()
                // A replay that halted ran only part of the recipe; without a new replay the reason is an earlier one's.
                guard state.replayRun.startedAt != earlier else { return nil }
                return state.replayRun.haltReason.map { AnalysisRunOutcome.failed($0) }
            }
            return .json(["started": true, "run_id": id])
        },
    ]

    /// Where Save to Session writes when this dataset's sidecar has no place yet (the app would ask with a Save panel, and a
    /// panel must never hold a door call): beside a dataset inside the Agent folder while saves are allowed, the Save panel when
    /// the agent says the person is asked, else a refusal that says so. nil when the save may go ahead.
    static func prepareSidecarPlace(_ state: AppState, askPerson: Bool) -> ToolRefusal? {
        guard let descriptor = state.descriptor else { return nil }
        // Opened without its session: that file stays as it is, and this window's work gets one of its own (#576).
        let aside = state.sessionSidecar.isSetAside(state.sessionSidecar.location(for: descriptor))
        guard aside || state.sessionSidecar.grant(for: descriptor) == nil else { return nil }
        let derived = aside ? state.sessionSidecar.freeLocation(forSourcePath: descriptor.filePath)
            : state.sessionSidecar.derivedLocation(forSourcePath: descriptor.filePath)
        if let root = folder.url, savesAllowed,
           derived.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/") {
            state.sessionSidecar.adopt(derived, for: descriptor)
            return nil
        }
        if askPerson { return nil }
        return ToolRefusal(status: 409, message: "This dataset's session file has no place yet and the dataset is outside the "
            + "Agent folder" + (savesAllowed ? "" : " (or saving there is off)") + ". Ask the person, then call again with ask_person "
            + "true so the Save dialog asks where, or open a copy that sits in the Agent folder.")
    }

    static func savedResults(of state: AppState) -> [[String: Any]] {
        state.sessionInventory.results.map { ["id": $0.id, "name": $0.displayName, "kind": $0.kind] }
    }
}

/// How the agent door's last export ended (#514), for get_window's `operation.last_export`.
struct AgentExportOutcome: Equatable {
    enum State: String { case writing, written, failed, cancelled }
    let file: String
    let state: State
    /// Why it was not written, or why the written copy was not opened.
    var error: String?
    /// The run that opens the written file, when the agent asked for that.
    var openRunID: Int?
    let at = Date()

    var json: [String: Any] {
        ["file": file, "state": state.rawValue, "error": AgentJSON.orNull(error),
         "at": ISO8601DateFormatter().string(from: at)]
    }
}

extension AppState {
    /// An export the door started did not write its file (#514): the agent's next get_window says so, and the person sees it where
    /// they look, the alert the Export menu's own failures raise (`present`), unless the room already shows it (`alert` false).
    func agentExportFailed(_ file: String, _ error: Error, alert: Bool = true) {
        agentLastExport = AgentExportOutcome(file: file, state: .failed, error: error.localizedDescription)
        if alert {
            present(SimpleError("An agent's export of \(file) failed: \(error.localizedDescription)"))
        } else {
            statusText = "An agent's export of \(file) failed: \(error.localizedDescription)"
        }
    }
}
