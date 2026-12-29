//
//  AppState+Operations.swift
//  One long operation at a time: begin, progress, cancel and finish through `OperationCenter`, and how a failure is shown.
//

import DiffractoOrientation
import Foundation
import ShellLayout
import ShellMetal
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    /// Fractional progress [0,1] of the running long operation, or nil when
    /// idle / indeterminate. Drives the performance panel's progress bar.
    var progress: Double? {
        get { operationCenter.progress }
        set { operationCenter.progress = newValue }
    }
    /// Cooperative: it asks, and the load unwinds at its next checkpoint. While a dataset opens, the operation in progress is the
    /// load's own whole-cube pass (`runOpeningAnalysis`), which has a token of its own: without cancelling it too, the app read the
    /// file to the end after Cancel, minutes on a large scan (#517).
    func cancelDatasetLoad() {
        guard datasetSession.requestCancellation() else { return }
        _ = operationCenter.cancel()
        noteAgentRunStopped()
        statusText = "Cancelling…"
    }
    /// Short label and unit budget for the performance panel.
    var activeOperation: String? { operationCenter.activeOperation }

    var canCancelActiveOperation: Bool { operationCenter.canCancel }

    /// Whether the status bar draws the live run. Never while a dataset opens: the loading column shows that work, the opening
    /// pass included, with a bar and a Cancel of its own, and two bars beside each other told two numbers (#592).
    var showsRunInStatusBar: Bool { isBusy && !datasetSession.isLoading }

    /// What macOS is told while an analysis runs. Always user-initiated work: without it a run in a covered or background window
    /// (an agent drives the app, or the user works elsewhere) is slowed by App Nap (#517). The setting adds "no idle sleep".
    nonisolated static func analysisActivityOptions(keepAwake: Bool) -> ProcessInfo.ActivityOptions {
        keepAwake ? .userInitiated : .userInitiatedAllowingIdleSystemSleep
    }

    func beginCancellableOperation(
        _ name: String, status: String, totalUnits: Int? = nil
    )
        -> AnalysisCancellationToken {
        // While a promote run replays the recipe, only its own work may become
        // the operation: `begin` cancels the operation it replaces, so a run the
        // user started between or during steps cancelled the step and took
        // Cancel with it. Such a run gets a token already cancelled and unwinds
        // at its first check, as a cancel; the promote run keeps Cancel.
        if promoteRunRefusesUserRuns {
            let refused = AnalysisCancellationToken()
            refused.cancel()
            statusText = "\(name) not started — the promote run is replaying the recipe; wait for it, or cancel it first"
            return refused
        }
        let token = operationCenter.begin(name: name, totalUnits: totalUnits)
        lastComputeFailure = nil
        statusText = status
        return token
    }

    /// Whether a run the user starts now would cut into the promote run: one is
    /// replaying on this dataset (or reopening for it), and the caller is not
    /// its own work (`PromoteRunContext`). Entry points with side effects before
    /// `beginCancellableOperation` ask it first.
    var promoteRunRefusesUserRuns: Bool {
        guard replayRun.isRunning, !PromoteRunContext.isPromoteRun else { return false }
        return promoteRunEpoch.map { $0 == datasetSession.epoch } ?? true
    }

    func finishCancellableOperation(_ token: AnalysisCancellationToken) {
        operationCenter.finish(token)
    }

    func activeOperationMetrics(at now: Date = Date())
        -> AnalysisOperationMetrics? {
        operationCenter.metrics(at: now)
    }

    /// Cross-file operation helpers keep extensions from reaching into the
    /// token identity itself while still rejecting late progress/status work.
    func isCurrentOperation(_ token: AnalysisCancellationToken) -> Bool {
        operationCenter.isCurrent(token)
    }

    func updateCancellableOperation(
        _ token: AnalysisCancellationToken, progress fraction: Double, status: String
    ) {
        guard operationCenter.update(token, progress: fraction) else { return }
        showReadout(status)   // progress is a readout; see ActivityLog.record
        // While the dataset is still opening, this operation IS the load: mirror
        // its measured progress into the welcome card rather than leaving that
        // card parked on its last named stage while work is visibly happening.
        if datasetSession.isLoading {
            datasetSession.mirrorOperationProgress(progress, status)
        }
    }

    func cancelActiveOperation() {
        guard let name = operationCenter.cancel() else { return }
        noteAgentRunStopped()
        statusText = "Cancelling \(name)…"
    }

    /// Session-level failure (file open/read, dataset activation, export
    /// write): raises the window-modal alert in addition to the status
    /// bar + log. `title` says what failed where the sentence alone does not.
    func present(_ error: Error, title: String = AppState.generalErrorTitle) {
        // The user's own Cancel at a folder prompt is not a failure: a status line, no alert.
        if let declined = error as? CompanionFolderAccess.Declined {
            statusText = declined.message
            presentedErrorCount += 1   // no alert, but an agent's open did not happen
            lastPresentedError = declined.message
            return
        }
        errorMessage = Self.errorDetail(error)
        errorTitle = title
        presentedErrorCount += 1
        lastPresentedError = errorMessage
        statusText = "Error: \(Self.errorDetail(error))"
    }

    /// A file that did not open: the alert says so in its title, and why below it (#605).
    func presentOpenFailure(_ error: Error) { present(error, title: "\(AppName.display) can't open this file") }

    /// Recoverable compute failure (an analysis step that did not converge or
    /// whose preconditions are not met, e.g. no strain basis found): surfaces
    /// on the existing non-blocking status bar + log pane only, so the rest
    /// of the window stays usable (docs/ui-workflow-backlog.md #9).
    /// A data-source failure that reaches a compute catch block (corrupted or
    /// vanished file mid-scan) is NOT a compute failure — it invalidates the
    /// session, so it escalates to the modal path regardless of which stage
    /// surfaced it.
    func presentComputeFailure(_ error: Error) {
        if error is CompanionFolderAccess.Declined { present(error); return }   // the user's own Cancel is not a failure
        if SessionGates.isDataSourceFailure(error) {   // moved here, C7 session 4 (budget)
            present(error)
            return
        }
        lastComputeFailure = Self.errorDetail(error)   // get_window's operation.error (#323)
        statusText = "Error: \(Self.errorDetail(error))"
    }
}
