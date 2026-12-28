//
//  AppState+RunGuard.swift
//  Role: Ask before closing the window, opening another file in it or quitting stops a running analysis (#313) or loses a finished
//        result that is not in the session file (#576; HIG, "unsaved work"). Nothing is asked when neither is there, and a dataset
//        load in flight keeps its own refusal. The question is `RunInterruptionDialog` on the window, its words
//        `RunInterruptionWording`; the close comes from `WindowCloseGuard`, the quit from `RunGuard` (the app delegate).
//

import AppKit
import DSTEMCore
import DSTEMSession
import Foundation

/// What the question is about: the action that would stop the run or lose the results.
enum RunInterruption: Equatable {
    case close
    case open(URL, configure: Bool)
    /// Reopen at Full Extent: the whole file replaces the loaded part of it.
    case reopenWhole
    case quit
}

/// The last question as it was asked. Its words stay while the dialog is on screen, closing included: by then the run it names can have
/// ended, and the results it names are saved or gone.
struct AskedInterruption {
    let question: RunInterruptionWording.Question
    /// The results the question named, and whether it named a run: what came after it was not answered for.
    let results: UnsavedWork.Stamp
    let wasRunning: Bool
}

extension AppState {
    /// An analysis whose work would be lost: a cancellable run that is not the dataset's own load, and not a session-file save
    /// (an open during a save keeps its own refusal, "Still saving the session file").
    var analysisIsRunning: Bool {
        isBusy && activeOperation != nil && !datasetSession.isLoading && !SessionSidecarLocator.isSaveInFlight(activeOperation)
    }

    /// The unsaved results the action would lose. The recipe that runs after Reopen at Full Extent detects the disks again.
    func resultsLost(by action: RunInterruption) -> [UnsavedWork.Item] {
        let detectsAgain = action == .reopenWhole && replay.record.steps.contains { $0.kind == SessionPeakRestore.diskStepKind }
        return detectsAgain ? unsavedResults.filter { $0 != .disks } : unsavedResults
    }

    /// True when the action waits for the question; false when it may go ahead now. While one question is on screen another action
    /// waits too, and is forgotten: two answers to one dialog could not be told apart.
    @discardableResult
    func askBeforeInterruptingRun(_ action: RunInterruption) -> Bool {
        guard pendingRunInterruption == nil else {
            statusText = "Answer the question in this window first"
            return true
        }
        // Going ahead would cancel the save unwritten. An open from the menu, a close and a quit say so in their own words before this.
        if sessionSaveIsInFlight {
            statusText = "Still saving the session file. Try again when the save finishes"
            return true
        }
        guard analysisIsRunning || !resultsLost(by: action).isEmpty else { return false }
        ask(action)
        return true
    }

    func ask(_ action: RunInterruption) {
        askedInterruption = AskedInterruption(question: interruptionQuestion(action),
                                              results: unsavedWork.stamp(for: resultsLost(by: action)), wasRunning: analysisIsRunning)
        pendingRunInterruption = action
    }

    /// The question's words and buttons for what this window would lose now.
    func interruptionQuestion(_ action: RunInterruption) -> RunInterruptionWording.Question {
        let running = analysisIsRunning
        return RunInterruptionWording.question(action, running: running, operation: running ? activeOperation : nil,
                                               unsaved: resultsLost(by: action), mayBeSaved: gates.mayWriteSidecar)
    }

    /// A session-file save is in flight: closing or quitting would cancel it unwritten, so both wait for it, as an open does.
    var sessionSaveIsInFlight: Bool {
        isBusy && SessionSidecarLocator.isSaveInFlight(activeOperation)
    }

    /// The window's close button or ⌘W (`WindowCloseGuard`): true closes now. Refused during a session-file save.
    func windowShouldClose() -> Bool {
        if sessionSaveIsInFlight {
            statusText = "Still saving the session file — close the window when the save finishes"
            return false
        }
        return !askBeforeInterruptingRun(.close)
    }

    /// The question was answered with going ahead: the run stops, as the window's own close always stopped it (`windowClosed`), the
    /// session is saved when that was the answer, then the action follows. A save that is cancelled or fails keeps everything open.
    func confirmRunInterruption(saving: Bool = false) {
        guard let action = pendingRunInterruption, let asked = askedInterruption else { return }
        pendingRunInterruption = nil
        let landed = saving ? [] : unsavedWork.landed(since: asked.results, among: resultsLost(by: action))
        if !landed.isEmpty || analysisIsRunning && !asked.wasRunning {
            // Not answered for. Asked in the next turn: the dialog that is closing takes its flag back after its button's action.
            Task { ask(action) }
            return
        }
        if action == .quit {
            RunGuard.answerQuit(self, saving ? .save : .goAhead(asked.results))
            return
        }
        operationCenter.reset()
        guard saving else { return goAhead(action) }
        Task {
            guard await saveSession() else { return }
            // Save was the answer: what the file still does not hold is asked about, not lost.
            if resultsLost(by: action).isEmpty { goAhead(action) } else { ask(action) }
        }
    }

    private func goAhead(_ action: RunInterruption) {
        switch action {
        case .close: closeWindowWithoutAsking?()
        case .open(let url, let configure):
            unsavedWork.withoutAsking { if configure { openFileForConfiguration(url: url) } else { openFile(url: url) } }
        case .reopenWhole: Task { await promoteAndReplayRecipe() }
        case .quit: break   // `RunGuard` quits, once every window has answered
        }
    }

    /// Cancel: nothing happens and the run goes on.
    func dismissRunInterruption() {
        guard let action = pendingRunInterruption else { return }
        pendingRunInterruption = nil
        if action == .quit { RunGuard.answerQuit(self, .cancel) }
    }

    /// Reopen at Full Extent, as its button asks for it. The recipe runs again on the whole file, but the maps of the loaded part are
    /// gone with it, and a map can hold what the recipe does not bring back.
    func reopenAtFullExtent() async {
        if askBeforeInterruptingRun(.reopenWhole) { return }
        await promoteAndReplayRecipe()
    }
}

/// The question's sentences, as pure functions (a view describes UI only).
enum RunInterruptionWording {
    struct Question: Equatable {
        let title: String
        let message: String
        /// The button that saves first; nil when nothing is unsaved or the session file cannot be written now.
        let save: String?
        /// The button that loses what the message names.
        let goAhead: String
    }

    static func question(_ action: RunInterruption, running: Bool, operation: String?, unsaved: [UnsavedWork.Item],
                         mayBeSaved: Bool) -> Question {
        guard !unsaved.isEmpty else {
            return Question(title: title(operation: operation), message: message(action, operation: operation), save: nil,
                            goAhead: confirmButton(action))
        }
        let results = UnsavedWork.list(unsaved)
        let several = unsaved.count > 1 || unsaved == [.disks]
        let verb = verb(action)
        var sentences = running ? [message(action, operation: operation)] : []
        sentences.append("\(results.prefix(1).uppercased() + results.dropFirst()) \(several ? "are" : "is") not in the session file, and "
            + "\(consequence(action)) loses \(several ? "them" : "it").")
        guard !mayBeSaved else {
            if action == .reopenWhole {
                sentences.append("If you save, remove \(several ? "them" : "it") in Results again before you save the whole file’s maps.")
            }
            return Question(title: running ? "Stop \(operation ?? "the Running Analysis") and Save the Session?" : "Save the Session?",
                            message: sentences.joined(separator: " "),
                            save: running ? "Stop, Save and \(verb)" : "Save Session",
                            goAhead: running ? "Stop and \(verb) Without Saving" : "Don’t Save")
        }
        sentences.append("The session file cannot be written now: Cancel, and the Session section of the sidebar says why.")
        return Question(title: running ? title(operation: operation) : "\(verb) Without Saving?", message: sentences.joined(separator: " "),
                        save: nil, goAhead: running ? "Stop and \(verb) Without Saving" : "\(verb) Without Saving")
    }

    static func title(operation: String?) -> String {
        "Stop \(operation ?? "the Running Analysis")?"
    }

    static func confirmButton(_ action: RunInterruption) -> String { "Stop and \(verb(action))" }

    private static func verb(_ action: RunInterruption) -> String {
        switch action {
        case .close: "Close"
        case .open: "Open"
        case .reopenWhole: "Reopen"
        case .quit: "Quit"
        }
    }

    private static func consequence(_ action: RunInterruption) -> String {
        switch action {
        case .close: "closing the window"
        case .open(let url, _): "opening \(url.lastPathComponent)"
        case .reopenWhole: "reopening the whole file"
        case .quit: "quitting \(AppName.display)"
        }
    }

    static func message(_ action: RunInterruption, operation: String?) -> String {
        let run = operation.map { "\($0) is still running" } ?? "An analysis is still running"
        let what = consequence(action)
        return "\(run). \(what.prefix(1).uppercased() + what.dropFirst()) stops it, and what it has computed so far is lost."
    }

    /// The agent door's answer to an open during a run: refused, naming the run; the question is the person's, never an agent's.
    static func doorRefusal(operation: String?) -> String {
        let run = operation.map { "\($0) is still running" } ?? "An analysis is still running"
        return "\(run) in this window, and opening another dataset would stop it. Wait until get_window says busy is false, "
            + "or call stop_run first if the person wants the run stopped."
    }

    /// The same for results the session file does not hold.
    static func doorRefusal(unsaved: [UnsavedWork.Item], action: String = "opening another dataset") -> String {
        "This window holds results that are not in the session file (\(UnsavedWork.list(unsaved))), and \(action) would "
            + "lose them. Call save_session first, or pass discard_unsaved true when they are not needed."
    }
}

/// The open dataset windows, for Quit: the app delegate asks each window that holds unsaved results and one that runs an analysis,
/// one after the other, and nothing happens before the last has answered. Then the runs of every window stop, the sessions that
/// were to be saved are, and the app quits; one Cancel, or a save that fails, keeps it. AppKit's `applicationShouldTerminate`
/// because SwiftUI has no quit confirmation.
@MainActor
enum RunGuard {
    enum QuitAnswer: Equatable {
        case save
        /// Without saving the results the question named.
        case goAhead(UnsavedWork.Stamp)
        case cancel
    }

    private final class Entry {
        weak var state: AppState?
        weak var window: NSWindow?
        init(_ state: AppState, window: NSWindow?) { self.state = state; self.window = window }
    }
    private struct Quit {
        let reply: (Bool) -> Void
        var asked: AppState
        var waiting: [AppState]
        var saving: [AppState] = []
        var answered: [(state: AppState, results: UnsavedWork.Stamp)] = []
    }
    private static var windows: [Entry] = []
    private static var quit: Quit?

    static func enroll(_ state: AppState) {
        let window = entry(state)?.window
        windows.removeAll { $0.state == nil || $0.state === state }
        windows.append(Entry(state, window: window))
    }

    /// The window that shows `state`, to bring forward when Quit asks it (`WindowCloseGuard`).
    static func setWindow(_ window: NSWindow, of state: AppState) {
        if let entry = entry(state) { entry.window = window } else { windows.append(Entry(state, window: window)) }
    }

    static func withdraw(_ state: AppState) {
        windows.removeAll { $0.state == nil || $0.state === state }
        guard var current = quit else { return }
        current.waiting.removeAll { $0 === state }
        current.saving.removeAll { $0 === state }
        current.answered.removeAll { $0.state === state }
        quit = current
        if current.asked === state { answerQuit(state, .cancel) }   // its question went with it
    }

    private static func entry(_ state: AppState) -> Entry? { windows.first { $0.state === state } }

    /// `applicationShouldTerminate`: quit now, or ask and quit on the answers (`reply`).
    static func shouldTerminate(reply: @escaping (Bool) -> Void) -> NSApplication.TerminateReply {
        let states = windows.compactMap(\.state)
        // A session-file save in flight: quitting would cancel it unwritten. Refused, as an open or a close is.
        if let saving = states.first(where: \.sessionSaveIsInFlight) {
            saving.statusText = "Still saving the session file — quit when the save finishes"
            return .terminateCancel
        }
        // A question already on screen is answered first: Quit would take its place, and its action would be lost.
        if let asked = states.first(where: { $0.pendingRunInterruption != nil }) {
            bringForward(asked)
            return .terminateCancel
        }
        var toAsk = states.filter { !$0.unsavedResults.isEmpty }
        // One question answers for the runs of every window (#313).
        if !toAsk.contains(where: \.analysisIsRunning), let running = states.first(where: \.analysisIsRunning) { toAsk.insert(running, at: 0) }
        guard let first = toAsk.first else { return .terminateNow }
        quit = Quit(reply: reply, asked: first, waiting: Array(toAsk.dropFirst()))
        ask(first)
        return .terminateLater
    }

    private static func bringForward(_ state: AppState) {
        guard let window = entry(state)?.window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    private static func ask(_ state: AppState) {
        bringForward(state)
        state.ask(.quit)
    }

    /// One window's question was answered: the next window's follows, or everything goes ahead.
    static func answerQuit(_ state: AppState, _ answer: QuitAnswer) {
        guard var current = quit, current.asked === state else { return }
        if answer == .cancel {
            quit = nil
            current.reply(false)
            return
        }
        switch answer {
        case .save: current.saving.append(state)
        case .goAhead(let results): current.answered.append((state, results))
        case .cancel: break   // answered above
        }
        // A result that landed in another window since its answer, or in one that had nothing to ask about, was not answered for.
        if current.waiting.isEmpty {
            current.waiting = windows.compactMap(\.state).filter { state in
                guard !current.saving.contains(where: { $0 === state }) else { return false }
                let known = current.answered.last { $0.state === state }?.results ?? UnsavedWork.Stamp.none
                return !state.unsavedWork.landed(since: known, among: state.unsavedResults).isEmpty
            }
        }
        if !current.waiting.isEmpty {
            let next = current.waiting.removeFirst()
            current.asked = next
            quit = current
            ask(next)
            return
        }
        quit = nil
        for state in windows.compactMap(\.state) where state.analysisIsRunning { state.operationCenter.reset() }
        let (saving, reply) = (current.saving, current.reply)
        guard !saving.isEmpty else { return reply(true) }
        Task {
            for state in saving {
                guard await state.saveSession() else { return reply(false) }
                let left = state.unsavedResults
                guard left.isEmpty else {
                    let has = left.count > 1 || left == [.disks] ? "are" : "is"
                    state.statusText = "\(AppName.display) did not quit: \(UnsavedWork.list(left)) \(has) still not in the session file"
                    return reply(false)
                }
            }
            reply(true)
        }
    }
}
