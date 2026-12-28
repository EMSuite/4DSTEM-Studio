//
//  AgentDoorFinishedResults.swift
//  Role: The list of finished results for an agent: what the session made, what has changed since, each one's small picture,
//        and opening one (`AppState+FinishedResults`).
//

import CoreGraphics
import Foundation
import ShellAgentDoor
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

extension Mac4DSTEMAgentDoor {
    static let finishedResultTools: [AgentTool] = [
        AgentTool(name: "list_results", title: "Finished results",
                  summary: "Every finished result of the session, newest first: virtual image, groups, strain, orientation, phases, "
                      + "DPC, parallax and ptychography in memory, and the pictures saved in the session file, one entry per run. "
                      + "current is false when the calibration, the disks or the settings changed since; state says what. recorded is "
                      + "false when the run, or a calibration the picture was drawn with, is not known, so a change of it cannot be "
                      + "told. A map without a recorded run (part of the scan, or run again by Reopen at Full Extent) and its saved "
                      + "pictures can be separate entries. A preview or a region is marked in extent.",
                  input: .window) { call in
            guard let state = call.window?.state as? AppState else { return notAWindow }
            return .json(["results": state.finishedResults.map(\.agentEntry)])
        },
        AgentTool(name: "get_result_thumbnail", title: "Small picture of a result",
                  summary: "The small picture of one finished result, as the list shows it: the map alone in its own colours, no "
                      + "scale bar or legend. For the figure, open_result and then get_result_image.",
                  input: .window, parameters: [resultID]) { call in
            guard let state = call.window?.state as? AppState else { return notAWindow }
            guard let result = finishedResult(call.arguments["result"], in: state) else { return noSuchResult }
            // A saved picture is read from the file here; during a run or a save the window would wait for the file.
            guard result.isHeld || !state.agentBusy else { return busyRefusal }
            do {
                guard let picture = try state.finishedResultDrawing(result)?() else {
                    return .refusal(status: 404, message: "This result has no picture any more.")
                }
                return AgentJSON.picture(AppState.cgImage(rgba: picture.rgba, width: picture.width, height: picture.height))
            } catch {
                return .refusal(status: 500, message: "The session file could not be read: \(error.localizedDescription)")
            }
        },
        AgentTool(name: "open_result", title: "Open a result",
                  summary: "Shows one finished result large: a map in memory in its own room, one that is only saved as its saved "
                      + "picture. Nothing is computed again. It answers at once; get_window's result is the one opened when "
                      + "finished_run_id has reached the run_id.",
                  input: .window, parameters: [resultID], acts: true) { call in
            guard let state = call.window?.state as? AppState else { return notAWindow }
            guard !state.agentBusy else { return busyRefusal }
            guard let result = finishedResult(call.arguments["result"], in: state) else { return noSuchResult }
            state.statusText = "An agent opened a finished result: \(result.title)."
            let id = state.agentRun("open_result") { await state.openFinishedResult(result) }
            return .json(["started": true, "run_id": id])
        },
    ]

    private static let resultID = AgentParameter("result", .text, summary: "The result's id, from list_results.", required: true)
    private static let noSuchResult = AgentToolOutput.refusal(status: 404, message: "No result with that id: see list_results.")

    private static func finishedResult(_ id: String?, in state: AppState) -> FinishedResult? {
        state.finishedResults.first { $0.id == id }
    }
}

extension FinishedResult.Extent {
    var agentName: String {
        switch self {
        case .wholeScan: "whole_scan"
        case .preview: "preview"
        case .region: "region"
        }
    }
}

extension FinishedResult {
    var agentEntry: [String: Any] {
        ["id": id, "title": title, "caption": caption,
         "extent": extent.agentName,
         "in_memory": isHeld, "lineage_step": AgentJSON.orNull(step),
         "finished": AgentJSON.orNull(finished.map { ISO8601DateFormatter().string(from: $0) }),
         "recorded": isRecorded, "current": isCurrent, "state": AgentJSON.orNull(stateSentence),
         "saved_pictures": savedPictures.map { picture -> [String: Any] in
             ["id": picture.id, "name": picture.descriptor.displayName, "kind": picture.descriptor.kind,
              "state": AgentJSON.orNull(FinishedResult.sentence(for: picture.changes)
                                            ?? picture.unrecordedCalibration.map(FinishedResult.sentence(forUnrecorded:)))]
         }]
    }
}
