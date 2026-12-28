//
//  AgentDoorRunRecord.swift
//  Role: the runs the agent door starts (issue #330). A door tool answers before its run ends (tool handlers are synchronous),
//        so each run gets a `run_id` in the answer and get_window's `operation.last_run` says when that run finished, whether
//        it failed and why, and which disk detection settings it moved. A script waits for `finished_run_id` to reach its id
//        instead of guessing from `busy`, which is false for a moment before a run begins and after a quick one ends.
//

import Foundation
import ShellAgentDoor
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

/// One run the door started, as `operation.last_run` reports it.
struct AgentRunRecord {
    let id: Int
    let name: String
    let startedAt: Date
    var finished = false
    var finishedAt: Date?
    var error: String?
    /// The person or an agent stopped it: Stop, or Cancel while a file loads.
    var stopped = false
    /// The file it opened went to a new window (a 4D file and a spectrum image do not share one).
    var openedNewWindow = false
    /// The status line when the run ended: what the person reads (a cancel or a refusal says so there).
    var statusLine: String?
    /// "name old → new" for each disk detection setting the run moved (issue #232's line, as data).
    var diskChanges: [String: [String: Double]] = [:]

    var json: [String: Any] {
        [
            "run_id": id,
            "name": name,
            "state": !finished ? "running" : error != nil ? "failed" : stopped ? "cancelled" : "finished",
            "error": AgentJSON.orNull(error),
            "status_line": AgentJSON.orNull(statusLine),
            "changed_disk_settings": diskChanges,
            "seconds": AgentJSON.number(finishedAt.map { $0.timeIntervalSince(startedAt) }),
        ]
    }
}

extension AppState {
    /// Starts `work` as a door run named `name` and answers its id at once; `operation.last_run` follows it to its end.
    @discardableResult
    func agentRun(_ name: String, _ work: @escaping @MainActor () async -> Void) -> Int {
        agentRunWithOutcome(name) {
            await work()
            return nil
        }
    }

    /// `agentRun` for work that says how it ended: a refusal or a failure the app wrote only in the status line is the run's error,
    /// and a run that published its result was not stopped, however late Stop was pressed.
    @discardableResult
    func agentRunWithOutcome(_ name: String, _ work: @escaping @MainActor () async -> AnalysisRunOutcome?) -> Int {
        agentRunSerial += 1
        let id = agentRunSerial
        agentLastRun = AgentRunRecord(id: id, name: name, startedAt: Date())
        let before = diskDetection.diskParams
        let errorBefore = errorMessage, errorsBefore = presentedErrorCount
        lastComputeFailure = nil
        Task { @MainActor [weak self] in
            let outcome = await work()
            guard let self else { return }
            self.agentFinishedRunID = max(self.agentFinishedRunID ?? 0, id)
            guard self.agentLastRun?.id == id else { return }   // a later run took last_run; finished_run_id still counts it
            var record = self.agentLastRun!
            record.finished = true
            record.finishedAt = Date()
            // The count too: the same file failing twice gives the same words.
            let newError = self.presentedErrorCount != errorsBefore ? self.lastPresentedError
                : self.errorMessage != errorBefore ? self.errorMessage : nil
            record.error = self.lastComputeFailure ?? newError
            switch outcome {
            case .failed(let reason)?: record.error = record.error ?? reason
            case .cancelled?: record.stopped = true
            case .published?: record.stopped = false
            case nil: break
            }
            record.statusLine = self.statusText
            record.diskChanges = Mac4DSTEMAgentDoor.diskChanges(from: before, to: self.diskDetection.diskParams)
            self.agentLastRun = record
        }
        return id
    }

    /// The detection on the pattern shown, begun by a tool that changed its settings: `agentDisksReady` is false from now until
    /// the disks of the new settings are in, so a job's next step does not read the old ones (#573).
    func agentDetectsShownPattern() {
        guard navigation.analysisMode == .disks, probeKernel != nil else { return }
        detectedPatternScan = nil
        Task { await detectCurrentPattern() }
    }

    /// Notes on the door's open in progress, if there is one, that its file went to a new window: a job must not go on in this one
    /// (#518). A person's file that goes there while the door runs something else says nothing about that run (#606).
    func noteAgentOpenWentToNewWindow() {
        guard let run = agentLastRun, !run.finished, run.name == "open_file" else { return }
        agentLastRun?.openedNewWindow = true
    }

    /// Notes on the door's run in progress, if there is one, that it was stopped.
    func noteAgentRunStopped() {
        if agentLastRun?.finished == false { agentLastRun?.stopped = true }
    }
}
