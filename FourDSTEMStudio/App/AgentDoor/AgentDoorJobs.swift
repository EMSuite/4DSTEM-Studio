//
//  AgentDoorJobs.swift
//  Role: what EMSuiteUI's agent jobs (`run_steps`, `get_job`, `cancel_job`; issue #518) ask of this app: when a step is done, how it
//        ended, and how to stop it. A tool answers before its work ends, so the step's own answer says what to wait for: its run
//        (`run_id`), the file it writes, the phase it fetches, the EDS room, or the pattern of the scan position it selected.
//

import Foundation
import ShellAgentDoor
import ShellEDXModel
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

extension Mac4DSTEMAgentDoor {
    static let jobHost = AgentJobHost(
        stepState: { window, answer in
            guard let state = window.state as? AppState else { return .failed("The step's window is not a \(AppName.display) window.") }
            return stepState(of: state, after: answer)
        },
        stop: { window in
            guard let state = window.state as? AppState else { return }
            if state.datasetSession.isLoading {
                state.cancelDatasetLoad()
            } else if state.isBusy {
                state.cancelActiveOperation()
            } else if state.edx.isBusy {
                state.edx.stop()
            }
        })

    /// How the step that gave `answer` stands in the window of `state`.
    static func stepState(of state: AppState, after answer: [String: Any]) -> AgentStepState {
        if let id = answer["run_id"] as? Int, let open = runState(id, in: state) { return open }
        if let file = answer["writing"] as? String, let open = exportState(file, in: state) { return open }
        if let id = answer["fetching"] as? String {
            let fetches = PhaseFetches.shared
            if fetches.running == id { return .running(progress: "Fetching \(id)") }
            if fetches.last?["id"] as? String == id, let problem = fetches.last?["problem"] as? String { return .failed(problem) }
        }
        // What follows the step's own work (a session restored after an open) belongs to it: the next step would be refused as busy.
        if state.agentBusy { return .running(progress: progressLine(of: state)) }
        switch answer["started"] as? String {
        case "quantify":
            if let why = state.edx.fitFailure { return .failed(why) }
        case "auto_id":
            if case .failed(let why) = state.edx.autoID { return .failed(why) }
        default: break
        }
        // set_disk_detection, reset_disk_detection, set_detector, set_imaging's pattern_shown, and the kernel tools after their run: the next step reads the disks
        // on the pattern shown (#573).
        let changesDisks = (answer["disk_detection"] != nil || answer["pattern_shown"] != nil) && answer["ready"] != nil
            || answer["building"] != nil || answer["rebuilds_kernel"] != nil
        if changesDisks, !state.agentDisksReady { return .running(progress: "Detecting the disks of the pattern shown") }
        // select_scan_position: the next step reads this position's pattern and disks.
        if answer["scan_position"] != nil, answer["ready"] != nil, !state.agentPatternReady {
            if state.presentedErrorCount != state.agentErrorsAtSelection {
                return .failed(state.lastPresentedError ?? "The pattern could not be read.")
            }
            return .running(progress: "Reading the pattern")
        }
        return .finished()
    }

    /// The door's run `id`: running, or how it failed; nil once it ended well.
    private static func runState(_ id: Int, in state: AppState) -> AgentStepState? {
        guard let run = state.agentLastRun, run.id == id else {
            return .failed("Another run was started in the window before this step's end was read; get_log says what ran.")
        }
        guard run.finished else { return .running(progress: progressLine(of: state)) }
        if let error = run.error { return .failed(error) }
        if run.stopped { return .failed("It was stopped in the window.") }
        if run.openedNewWindow {
            return .failed("The file opened in a new window, since a 4D scan and a spectrum image do not share one. "
                + "list_windows names it; run the remaining steps there.")
        }
        return nil
    }

    /// The file preprocess writes, then the open that may follow it; nil once both ended well.
    private static func exportState(_ file: String, in state: AppState) -> AgentStepState? {
        guard let export = state.agentLastExport, export.file == file else {
            return .failed("Another file was written before the end of \(file) was read; get_log says what ran.")
        }
        switch export.state {
        case .writing: return .running(progress: progressLine(of: state))
        case .failed: return .failed(export.error ?? "\(file) was not written.")
        case .cancelled: return .failed("Writing \(file) was stopped.")
        case .written: return export.openRunID.flatMap { runState($0, in: state) }
        }
    }

    /// What the window is doing, as its status bar says it: the status line, and the fraction done when it is known.
    private static func progressLine(of state: AppState) -> String {
        guard let fraction = state.progress else { return state.statusText }
        return "\(state.statusText) (\(Int((fraction * 100).rounded())) %)"
    }
}
