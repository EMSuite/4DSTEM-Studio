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
struct AskedInterruption: Equatable {
    let question: RunInterruptionWording.Question
    /// The results and the run the question named (`OperationCenter.runCount`; nil: none): what came after it was not answered for.
    let results: UnsavedWork.Stamp
    let run: Int?
}

extension AppState {
    /// An analysis whose work would be lost: a cancellable run that is not the dataset's own load, and not a session-file save
    /// (an open during a save keeps its own refusal, "Still saving the session file").
    var analysisIsRunning: Bool {
        isBusy && activeOperation != nil && !datasetSession.isLoading && !SessionSidecarLocator.isSaveInFlight(activeOperation)
    }

    /// The analysis that runs now, by its number.
    var runInFlight: Int? { analysisIsRunning ? operationCenter.runCount : nil }

    /// The unsaved results the action would lose. A single spectrum (.msa) opens beside the dataset and takes nothing; the recipe that
    /// runs after Reopen at Full Extent detects the disks again.
    func resultsLost(by action: RunInterruption) -> [UnsavedWork.Item] {
        switch action {
        case .open(let url, _) where url.pathExtension.lowercased() == "msa": []
        case .reopenWhole where replay.record.steps.contains { $0.kind == SessionPeakRestore.diskStepKind }:
            unsavedResults.filter { $0 != .disks }
        case .open, .reopenWhole, .close, .quit: unsavedResults
        }
    }

    /// What the action would still lose once Save was the answer: a result the save could not write, or one that landed meanwhile. What
    /// the file cannot keep at all was named as lost in the question (`asked`), and is not asked about again.
    func resultsNotAnsweredFor(by action: RunInterruption, asked: UnsavedWork.Stamp) -> [UnsavedWork.Item] {
        let lost = resultsLost(by: action), landed = unsavedWork.landed(since: asked, among: lost)
        return lost.filter { $0.isKept || landed.contains($0) }
    }

    /// True when the action waits for the question; false when it may go ahead now. While one question is on screen another action
    /// waits too, and is forgotten: two answers to one dialog could not be told apart. A file that another window holds takes nothing
    /// from this one: that open goes on and is refused with its own sentence.
    @discardableResult
    func askBeforeInterruptingRun(_ action: RunInterruption) -> Bool {
        if case .open(let url, _) = action, OpenDatasetRegistry.refusal(opening: url, by: self) != nil { return false }
        guard pendingRunInterruption == nil else {
            statusText = "Answer the question in this window first"
            return true
        }
        if refusesDuringSave(action) { return true }
        guard analysisIsRunning || !resultsLost(by: action).isEmpty else { return false }
        ask(action)
        return true
    }

    func ask(_ action: RunInterruption) {
        askedInterruption = AskedInterruption(question: interruptionQuestion(action),
                                              results: unsavedWork.stamp(for: resultsLost(by: action)), run: runInFlight)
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

    /// Said, and nothing happens. Asked before the question and again at its answer: a save can begin while the question stands.
    func refusesDuringSave(_ action: RunInterruption) -> Bool {
        guard sessionSaveIsInFlight else { return false }
        let what = switch action {
        case .close: "close the window"
        case .open(let url, _): "open \(url.lastPathComponent)"
        case .reopenWhole: "reopen the whole file"
        case .quit: "quit"
        }
        statusText = "Still saving the session file — \(what) when the save finishes"
        return true
    }

    /// The window's close button or ⌘W (`WindowCloseGuard`): true closes now. Refused during a session-file save.
    func windowShouldClose() -> Bool { !askBeforeInterruptingRun(.close) }

    /// The question was answered with going ahead: the run stops, as the window's own close always stopped it (`windowClosed`), the
    /// session is saved when that was the answer, then the action follows. A save that is cancelled or fails keeps everything open.
    func confirmRunInterruption(saving: Bool = false) {
        guard let action = pendingRunInterruption, let asked = askedInterruption else { return }
        pendingRunInterruption = nil
        if refusesDuringSave(action) {
            if action == .quit { RunGuard.answerQuit(self, .cancel) }
            return
        }
        let landed = saving ? [] : unsavedWork.landed(since: asked.results, among: resultsLost(by: action))
        if !landed.isEmpty || runInFlight != nil && runInFlight != asked.run {
            // Not answered for. Asked in the next turn: the dialog that is closing takes its flag back after its button's action.
            Task { ask(action) }
            return
        }
        if action == .quit {
            RunGuard.answerQuit(self, saving ? .save(asked) : .goAhead(asked))
            return
        }
        if analysisIsRunning { operationCenter.reset() }
        guard saving else { return goAhead(action) }
        Task {
            guard await saveSession() else { return }
            if resultsNotAnsweredFor(by: action, asked: asked.results).isEmpty { goAhead(action) } else { ask(action) }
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
        /// The button that saves first; nil when a save would keep nothing, or the session file cannot be written now.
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
        let kept = unsaved.filter(\.isKept), pictures = unsaved.filter { !$0.isKept }
        let refused = "The session file cannot be written now: Cancel, and the Session section of the sidebar says why."
        guard !kept.isEmpty else {
            sentences.append(!mayBeSaved ? refused : "The session file can only keep "
                + "\(pictures.count > 1 ? "pictures of them" : "a picture of it") (Save Current Result to Session).")
            return Question(title: running ? title(operation: operation) : "Discard the Results?", message: sentences.joined(separator: " "),
                            save: nil, goAhead: running ? "Stop and \(verb)" : "Discard and \(verb)")
        }
        guard !mayBeSaved else {
            if !pictures.isEmpty {
                sentences.append("Saving keeps \(UnsavedWork.list(kept)). Of \(UnsavedWork.list(pictures)) the session file can only keep "
                    + "\(pictures.count > 1 ? "pictures" : "a picture") (Save Current Result to Session).")
            }
            if action == .reopenWhole {
                sentences.append("If you save, remove \(!pictures.isEmpty ? UnsavedWork.list(kept) : several ? "them" : "it") in Results "
                    + "again before you save the whole file’s maps.")
            }
            return Question(title: running ? "Stop \(operation ?? "the Running Analysis") and Save the Session?" : "Save the Session?",
                            message: sentences.joined(separator: " "),
                            save: running ? "Stop, Save and \(verb)" : "Save Session",
                            goAhead: running ? "Stop and \(verb) Without Saving" : "Don’t Save")
        }
        sentences.append(refused)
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
        let kept = unsaved.filter(\.isKept), pictures = unsaved.filter { !$0.isKept }
        let what = switch (kept.isEmpty, pictures.isEmpty) {
        case (_, true): "Call save_session first, or pass discard_unsaved true when they are not needed."
        case (true, false):
            "The session file cannot keep them: write the numbers you need with export_result, then pass discard_unsaved true."
        case (false, false):
            "Call save_session first, which keeps \(UnsavedWork.list(kept)). It cannot keep \(UnsavedWork.list(pictures)): write the numbers "
                + "you need with export_result, then pass discard_unsaved true."
        }
        return "This window holds results that are not in the session file (\(UnsavedWork.list(unsaved))), and \(action) would "
            + "lose them. \(what)"
    }
}

/// The open dataset windows, for Quit: the app delegate asks each window that holds unsaved results and one that runs an analysis,
/// one after the other, and nothing happens before the last has answered. Then the runs of every window stop, the sessions that
/// were to be saved are, and the app quits; one Cancel, or a save that fails, keeps it. AppKit's `applicationShouldTerminate`
/// because SwiftUI has no quit confirmation.
@MainActor
enum RunGuard {
    /// With what the question named.
    enum QuitAnswer: Equatable {
        case save(AskedInterruption)
        case goAhead(AskedInterruption)
        case cancel
    }

    private final class Entry { weak var state: AppState?; init(_ state: AppState) { self.state = state } }
    private struct Quit {
        let reply: (Bool) -> Void
        var asked: AppState
        var waiting: [AppState]
        /// The runs that were there when the quit began, by window: one question answers for them all (#313).
        let runs: [ObjectIdentifier: Int]
        /// The last answer of each window that was asked.
        var answers: [(state: AppState, asked: AskedInterruption, saves: Bool)] = []

        func answer(of state: AppState) -> (state: AppState, asked: AskedInterruption, saves: Bool)? { answers.first { $0.state === state } }

        /// A result that landed in the window since its answer, or a run that began: nobody said that it may be lost. The same in a
        /// window that had nothing to ask about.
        func isUnanswered(_ state: AppState, saved: Bool = false) -> Bool {
            let answer = answer(of: state)
            if let run = state.runInFlight, run != answer?.asked.run ?? runs[ObjectIdentifier(state)] { return true }
            if answer?.saves == true, !saved { return false }   // the save that follows takes what landed with it
            return !state.unsavedWork.landed(since: answer?.asked.results ?? .none, among: state.unsavedResults).isEmpty
        }
    }
    private static var windows: [Entry] = []
    private static var quit: Quit?

    static func enroll(_ state: AppState) {
        windows.removeAll { $0.state == nil || $0.state === state }
        windows.append(Entry(state))
    }

    static func withdraw(_ state: AppState) {
        windows.removeAll { $0.state == nil || $0.state === state }
        guard var current = quit else { return }
        current.waiting.removeAll { $0 === state }
        current.answers.removeAll { $0.state === state }
        quit = current
        if current.asked === state { answerQuit(state, .cancel) }   // its question went with it
    }

    /// `applicationShouldTerminate`: quit now, or ask and quit on the answers (`reply`).
    static func shouldTerminate(reply: @escaping (Bool) -> Void) -> NSApplication.TerminateReply {
        let states = windows.compactMap(\.state)
        // A session-file save in flight: quitting would cancel it unwritten. Refused, as an open or a close is.
        if states.contains(where: { $0.refusesDuringSave(.quit) }) { return .terminateCancel }
        // A question already on screen is answered first: Quit would take its place, and its action would be lost.
        if let asked = states.first(where: { $0.pendingRunInterruption != nil }) {
            asked.bringWindowForward?()
            return .terminateCancel
        }
        var toAsk = states.filter { !$0.unsavedResults.isEmpty }
        if !toAsk.contains(where: \.analysisIsRunning), let running = states.first(where: \.analysisIsRunning) { toAsk.insert(running, at: 0) }
        guard let first = toAsk.first else { return .terminateNow }
        let runs = states.compactMap { state in state.runInFlight.map { (ObjectIdentifier(state), $0) } }
        quit = Quit(reply: reply, asked: first, waiting: Array(toAsk.dropFirst()), runs: Dictionary(uniqueKeysWithValues: runs))
        ask(first)
        return .terminateLater
    }

    /// The window comes forward: a question on a minimized one would leave the quit waiting unseen.
    private static func ask(_ state: AppState) {
        state.bringWindowForward?()
        state.ask(.quit)
    }

    /// One window's question was answered: the next window's follows, or everything goes ahead.
    static func answerQuit(_ state: AppState, _ answer: QuitAnswer) {
        guard var current = quit, current.asked === state else { return }
        current.answers.removeAll { $0.state === state }
        switch answer {
        case .save(let asked): current.answers.append((state, asked, true))
        case .goAhead(let asked): current.answers.append((state, asked, false))
        case .cancel:
            quit = nil
            return current.reply(false)
        }
        if current.waiting.isEmpty { current.waiting = windows.compactMap(\.state).filter { current.isUnanswered($0) } }
        if !current.waiting.isEmpty {
            let next = current.waiting.removeFirst()
            current.asked = next
            quit = current
            ask(next)
            return
        }
        quit = nil
        // A save that began in another window since: the app stays until it is written.
        guard !windows.compactMap(\.state).contains(where: { $0.refusesDuringSave(.quit) }) else { return current.reply(false) }
        for state in windows.compactMap(\.state) where state.analysisIsRunning { state.operationCenter.reset() }
        let answered = current
        let saving = answered.answers.filter(\.saves)
        guard !saving.isEmpty else { return answered.reply(true) }
        Task {
            for window in saving { guard await window.state.saveSession() else { return answered.reply(false) } }
            for (state, asked, _) in saving {
                let left = state.resultsNotAnsweredFor(by: .quit, asked: asked.results)
                guard left.isEmpty else {
                    let has = left.count > 1 || left == [.disks] ? "are" : "is"
                    return stay(state, because: "\(UnsavedWork.list(left)) \(has) still not in the session file", answered.reply)
                }
            }
            // While the files were written, an agent can have started a run or finished one.
            if let state = windows.compactMap(\.state).first(where: { answered.isUnanswered($0, saved: true) }) {
                return stay(state, because: state.runInFlight != nil ? "\(state.activeOperation ?? "an analysis") has begun"
                    : "a result has come in that is not in the session file", answered.reply)
            }
            answered.reply(true)
        }
    }

    private static func stay(_ state: AppState, because reason: String, _ reply: (Bool) -> Void) {
        state.statusText = "\(AppName.display) did not quit: \(reason)"
        reply(false)
    }
}
