//
//  AppState+RunGuard.swift
//  Role: Ask before closing the window, opening another file in it or quitting stops a running analysis (#313) or loses results
//        that took a run to get (#583; HIG, "unsaved work"). Nothing is asked when neither is there, and a dataset load in flight
//        keeps its own refusal. The question is `RunInterruptionDialog` on the window, or on its Open with Options sheet; the close
//        comes from `WindowCloseGuard`, the quit from `RunGuard` (the app delegate).
//

import AppKit
import DSTEMCore
import DSTEMSession
import Foundation

/// What the question is about: the action that would stop the run or lose the results.
enum RunInterruption: Equatable {
    case close
    case open(URL, configure: Bool)
    /// Load in the Open with Options sheet: what was agreed to when the sheet opened may have changed since (#606).
    case load(URL)
    case quit
}

/// A look into a file that may hold spectra, before anything is asked (`AppState.askBeforeOpening`): the work, what the status line
/// says meanwhile, and what it said before.
struct OpenLook {
    let task: Task<Void, Never>
    let line: String
    let statusBefore: String
}

extension AppState {
    /// An analysis whose work would be lost: a cancellable run that is not the dataset's own load, and not a session-file save
    /// (an open during a save keeps its own refusal, "Still saving the session file").
    var analysisIsRunning: Bool {
        isBusy && activeOperation != nil && !datasetSession.isLoading && !SessionSidecarLocator.isSaveInFlight(activeOperation)
    }

    /// The results this window holds that go when another dataset takes its place (`UnsavedWork`). None while a load is in flight:
    /// that open was asked about when it began, and a second one keeps its own refusal ("Already opening a dataset").
    var unsavedResults: [UnsavedWork.Item] {
        guard !unsavedWork.isWaived, !datasetSession.isLoading, !openInFlight else { return [] }
        return UnsavedWork.Item.allCases.filter { unsavedWork.isUnsaved($0) && holds($0) }
    }

    private func holds(_ item: UnsavedWork.Item) -> Bool {
        switch item {
        case .disks: resultPresentation.braggVectors != nil
        case .strain: strain.map != nil
        case .orientation: acomSession.orientationMap != nil && acomSession.lastRunScope == .fullScan
        case .phase: phaseMapping.map != nil && phaseMapping.lastRun?.region == nil
        case .parallax: phaseContrast.parallaxAlignment != nil
        case .ptychography: phaseContrast.singleslicePtychography != nil
        }
    }

    /// True when the action waits for the question (an analysis runs, or results would be lost); false when it may go ahead now.
    /// A file that another window holds loses nothing here: that open goes on and is refused with its own sentence.
    @discardableResult
    func askBeforeInterruptingRun(_ action: RunInterruption) -> Bool {
        guard needsQuestion(action) else { return false }
        if let standing = pendingRunInterruption {   // one question at a time: a quit that waits for its answer keeps it
            if case .open(let url, _) = action, action != standing {
                statusText = "Answer this window's question first, then open \(url.lastPathComponent) again"
            }
            return true
        }
        pendingRunInterruption = action
        return true
    }

    private func needsQuestion(_ action: RunInterruption) -> Bool {
        if case .open(let url, _) = action, OpenDatasetRegistry.refusal(opening: url, by: self) != nil { return false }
        return analysisIsRunning || !resultsLost(by: action).isEmpty
    }

    /// The results the action would lose now; for Quit, every window's, and for Load those the sheet's opening did not ask about.
    private func resultsLost(by action: RunInterruption) -> [UnsavedWork.Item] {
        switch action {
        case .quit: RunGuard.unsavedResults
        case .load: unsavedResults.filter { !unsavedWork.givenUp.contains($0) }
        case .open, .close: unsavedResults
        }
    }

    /// `askBeforeInterruptingRun` for an open: true when the open waits. Spectra open beside a 4D scan (a spectrum image in a window
    /// of its own) and take nothing from it, neither its run nor its results, so where there is something to ask about, a file that
    /// may hold spectra is looked into first and the question comes only when it turns out to be another dataset (#606). The
    /// window's own file is known to be one.
    func askBeforeOpening(_ url: URL, configure: Bool) -> Bool {
        endOpenLook()   // the person chose another file meanwhile
        let action = RunInterruption.open(url, configure: configure)
        let own = descriptor.map { URL(fileURLWithPath: $0.filePath).standardizedFileURL } == url.standardizedFileURL
        guard hasDataset, !own, Self.mayHoldSpectra(url), needsQuestion(action) else { return askBeforeInterruptingRun(action) }
        let line = "Looking into \(url.lastPathComponent)…"
        openLook = OpenLook(task: Task { await openSpectraOrAsk(url, configure: configure) }, line: line, statusBefore: statusText)
        statusText = line
        return true
    }

    /// The look is over or given up; its status line goes with it, unless something else has written there since.
    func endOpenLook(cancelling: Bool = true) {
        guard let look = openLook else { return }
        if cancelling { look.task.cancel() }
        if statusText == look.line { statusText = look.statusBefore }
        openLook = nil
    }

    /// The look `askBeforeOpening` waits for, and what follows from it.
    func openSpectraOrAsk(_ url: URL, configure: Bool) async {
        let access = SpectrumOpenAccess()
        let accessed = access.start(url)
        defer { if accessed { access.stop(url) } }
        let content = await Self.spectra(in: url, sniff: access.kind)
        if Task.isCancelled { return }
        endOpenLook(cancelling: false)
        if case .none = content {
            // Asked now, or nothing is left to ask about and the open goes ahead.
            if askBeforeInterruptingRun(.open(url, configure: configure)) { return }
            if configure { openFileForConfiguration(url: url) } else { openFile(url: url) }
            return
        }
        guard claimOpen() else { return }
        defer { releaseOpenClaim() }
        _ = await openSpectra(content, of: url, access: access)
    }

    /// Load in the Open with Options sheet. The sheet's own opening asked already; a run or a result that came since is asked about.
    func loadPending() {
        guard let pending = promotionRun.pendingLoad, !refusesLoad(pending.url) else { return }
        if askBeforeInterruptingRun(.load(pending.url)) { return }
        commitPendingLoad()
    }

    /// Load waits for a session-file save and for another open, as every open does, and says so.
    private func refusesLoad(_ url: URL) -> Bool {
        if sessionSaveIsInFlight { statusText = Self.openWaitsForSave(url); return true }
        return refusesSecondOpen()
    }

    /// The Open with Options sheet went (an agent can load or discard it too): a question about its Load goes with it.
    func withdrawLoadQuestion() {
        if case .load = pendingRunInterruption { pendingRunInterruption = nil }
    }

    /// The question's words for what the action would stop and lose now.
    func interruptionQuestion(_ action: RunInterruption) -> RunInterruptionWording.Question {
        let runs = action == .quit && !analysisIsRunning ? RunGuard.runningWindow : analysisIsRunning ? self : nil
        return RunInterruptionWording.question(action, running: runs != nil, operation: runs?.activeOperation,
                                               unsaved: resultsLost(by: action))
    }

    static func openWaitsForSave(_ url: URL) -> String {
        "Still saving the session file — open \(url.lastPathComponent) when the save finishes"
    }

    /// A session-file save is in flight: closing or quitting would cancel it unwritten, so both wait for it, as an open does.
    var sessionSaveIsInFlight: Bool {
        isBusy && SessionSidecarLocator.isSaveInFlight(activeOperation)
    }

    /// The window's close button or ⌘W (`WindowCloseGuard`): true closes now. Refused during a session-file save.
    func windowShouldClose() -> Bool {
        if refusesCloseDuringSave() { return false }
        return !askBeforeInterruptingRun(.close)
    }

    private func refusesCloseDuringSave() -> Bool {
        guard sessionSaveIsInFlight else { return false }
        statusText = "Still saving the session file — close the window when the save finishes"
        return true
    }

    /// "Stop and …" or "Discard and …": a run stops, as the window's own close always stopped it (`windowClosed`), then the action
    /// goes ahead. Only a run is stopped: a session-file save that began while the question stood refuses each action as it would
    /// have refused it at the start. `answered` is the question the person read: a quit can take its place in the moment of the
    /// click, and is then answered with Cancel instead of being taken as agreed to.
    func confirmRunInterruption(_ answered: RunInterruption? = nil) {
        guard let standing = pendingRunInterruption else { return }
        let action = answered ?? standing
        pendingRunInterruption = nil
        if standing == .quit, action != .quit { RunGuard.answerQuit(stopRuns: false) }
        switch action {
        case .close:
            if refusesCloseDuringSave() { return }
            if analysisIsRunning { operationCenter.reset() }
            closeWindowWithoutAsking?()
        case .open(let url, let configure):
            if analysisIsRunning { operationCenter.reset() }
            let agreed = unsavedResults
            unsavedWork.withoutAsking { if configure { openFileForConfiguration(url: url) } else { openFile(url: url) } }
            if configure { unsavedWork.giveUp(agreed) }
        case .load(let url):
            guard promotionRun.pendingLoad?.url == url, !refusesLoad(url) else { return }
            if analysisIsRunning { operationCenter.reset() }
            commitPendingLoad()
        case .quit:
            RunGuard.answerQuit(stopRuns: true)
        }
    }

    /// Cancel: nothing happens, the run goes on and the results stay.
    func dismissRunInterruption() {
        guard let action = pendingRunInterruption else { return }
        pendingRunInterruption = nil
        if action == .quit { RunGuard.answerQuit(stopRuns: false) }
    }
}

/// The question's sentences, as pure functions (a view describes UI only).
enum RunInterruptionWording {
    struct Question: Equatable {
        let title: String
        let message: String
        /// The button that goes ahead and loses what the message names.
        let goAhead: String
    }

    static func question(_ action: RunInterruption, running: Bool, operation: String?, unsaved: [UnsavedWork.Item]) -> Question {
        let stop = Question(title: title(operation: operation), message: message(action, operation: operation),
                            goAhead: confirmButton(action))
        if unsaved.isEmpty { return running ? stop : ended(action) }
        let results = UnsavedWork.list(unsaved)
        let stay = "Results you saved to the session stay."
        guard running else {
            return Question(title: "Discard the Results?", message: "\(consequence(action)) loses \(results). \(stay)",
                            goAhead: discardButton(action))
        }
        let several = unsaved.count > 1 || unsaved == [.disks]
        let also = "\(results.prefix(1).uppercased() + results.dropFirst()) \(several ? "are" : "is") lost too."
        return Question(title: stop.title, message: "\(stop.message) \(also) \(stay)", goAhead: stop.goAhead)
    }

    /// The run ended, or the results were saved, while the question stood.
    private static func ended(_ action: RunInterruption) -> Question {
        let message = "Nothing would be lost now."
        return switch action {
        case .close: Question(title: "Close the Window?", message: message, goAhead: "Close")
        case .open(let url, _): Question(title: "Open \(url.lastPathComponent)?", message: message, goAhead: "Open")
        case .load(let url): Question(title: "Load \(url.lastPathComponent)?", message: message, goAhead: "Load")
        case .quit: Question(title: "Quit \(AppName.display)?", message: message, goAhead: "Quit")
        }
    }

    static func discardButton(_ action: RunInterruption) -> String {
        switch action {
        case .close: "Discard and Close"
        case .open: "Discard and Open"
        case .load: "Discard and Load"
        case .quit: "Discard and Quit"
        }
    }

    private static func consequence(_ action: RunInterruption) -> String {
        switch action {
        case .close: "Closing the window"
        case .open(let url, _): "Opening \(url.lastPathComponent)"
        case .load(let url): "Loading \(url.lastPathComponent)"
        case .quit: "Quitting \(AppName.display)"
        }
    }

    static func title(operation: String?) -> String {
        "Stop \(operation ?? "the Running Analysis")?"
    }

    static func confirmButton(_ action: RunInterruption) -> String {
        switch action {
        case .close: "Stop and Close"
        case .open: "Stop and Open"
        case .load: "Stop and Load"
        case .quit: "Stop and Quit"
        }
    }

    static func message(_ action: RunInterruption, operation: String?) -> String {
        let run = operation.map { "\($0) is still running" } ?? "An analysis is still running"
        return "\(run). \(consequence(action)) stops it, and what it has computed so far is lost."
    }

    /// The agent door's answer to an open during a run: refused, naming the run; the question is the person's, never an agent's.
    static func doorRefusal(operation: String?) -> String {
        let run = operation.map { "\($0) is still running" } ?? "An analysis is still running"
        return "\(run) in this window, and opening another dataset would stop it. Wait until get_window says busy is false, "
            + "or call stop_run first if the person wants the run stopped."
    }
}

/// The open dataset windows, for Quit: the app delegate asks the first window that runs an analysis, else the first that would lose
/// results, naming those of every window. The answer stops every window's run and quits, or keeps everything. AppKit's
/// `applicationShouldTerminate` because SwiftUI has no quit confirmation.
@MainActor
enum RunGuard {
    private final class Entry { weak var state: AppState?; init(_ state: AppState) { self.state = state } }
    private static var windows: [Entry] = []
    private static var quitReply: ((Bool) -> Void)?

    static func enroll(_ state: AppState) {
        windows.removeAll { $0.state == nil || $0.state === state }
        windows.append(Entry(state))
    }

    static func withdraw(_ state: AppState) {
        windows.removeAll { $0.state == nil || $0.state === state }
    }

    /// What quitting loses beside the runs: the results of every window (`AppState.unsavedResults`), each kind named once.
    static var unsavedResults: [UnsavedWork.Item] {
        let held = Set(windows.compactMap(\.state).flatMap(\.unsavedResults))
        return UnsavedWork.Item.allCases.filter(held.contains)
    }

    /// The first window that runs an analysis.
    static var runningWindow: AppState? { windows.compactMap(\.state).first(where: \.analysisIsRunning) }

    /// A session-file save in flight: quitting would cancel it unwritten. Refused, as an open or a close is.
    private static func refusesQuitDuringSave() -> Bool {
        guard let saving = windows.compactMap(\.state).first(where: \.sessionSaveIsInFlight) else { return false }
        saving.statusText = "Still saving the session file — quit when the save finishes"
        return true
    }

    /// `applicationShouldTerminate`: quit now, or ask one window and quit on its answer (`reply`). The window comes forward: a
    /// question on a minimized one would leave the quit waiting unseen.
    static func shouldTerminate(reply: @escaping (Bool) -> Void) -> NSApplication.TerminateReply {
        if refusesQuitDuringSave() { return .terminateCancel }
        guard let asked = runningWindow ?? windows.compactMap(\.state).first(where: { !$0.unsavedResults.isEmpty })
        else { return .terminateNow }
        quitReply = reply
        asked.pendingRunInterruption = .quit
        asked.bringWindowForward?()
        return .terminateLater
    }

    /// The quit question was answered: stop every window's run and quit, or keep everything (also when a save began meanwhile).
    static func answerQuit(stopRuns: Bool) {
        let quits = stopRuns && !refusesQuitDuringSave()
        if quits { for state in windows.compactMap(\.state) where state.analysisIsRunning { state.operationCenter.reset() } }
        let reply = quitReply
        quitReply = nil
        reply?(quits)
    }
}
