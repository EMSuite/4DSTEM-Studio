//
//  RunInterruptionDialog.swift
//  Role: The question before closing the window, opening another file in it or quitting stops a running analysis (#313) or loses
//        results the session file does not hold (#576). Its words are `RunInterruptionWording`'s. Hosted on the dataset window, like
//        `ReopenWithoutSessionDialog`, and on the Open with Options sheet while that is up: a question on the window behind a sheet
//        waits unseen until the sheet goes (#606). Its flag is `AppState.pendingRunInterruption`, its words `askedInterruption`.
//        `WindowCloseGuard` asks it for the window's close button and ⌘W.
//

import AppKit
import DSTEMSession
import SwiftUI

private struct RunInterruptionDialog: ViewModifier {
    let appState: AppState
    let onSheet: Bool

    private var isShown: Bool {
        appState.pendingRunInterruption != nil && onSheet == (appState.promotionRun.pendingLoad != nil)
    }

    func body(content: Content) -> some View {
        let question = appState.askedInterruption?.question
        content.confirmationDialog(
            question?.title ?? "",
            isPresented: Binding(
                get: { isShown },
                set: { if !$0 { appState.dismissRunInterruption() } }
            ),
            titleVisibility: .visible,
            presenting: question
        ) { question in
            if let save = question.save {
                Button(save) { appState.confirmRunInterruption(saving: true) }
                    .keyboardShortcut(.defaultAction)
            }
            Button(question.goAhead, role: .destructive) { appState.confirmRunInterruption() }
            Button("Cancel", role: .cancel) { appState.dismissRunInterruption() }
        } message: { question in
            Text(question.message)
        }
        .background {
            if !onSheet {
                WindowCloseGuard(appState: appState, isEdited: !appState.unsavedResults.isEmpty)
                    .frame(width: 0, height: 0).accessibilityHidden(true)
            }
        }
    }
}

/// Asks the window's `AppState` before its close button or ⌘W closes it. AppKit: SwiftUI has no close confirmation, so this view
/// finds its window and puts a delegate in front of SwiftUI's own that answers `windowShouldClose` and passes every other call on.
/// It also shows unsaved results where every Mac app does, the dot in the window's close button (`isDocumentEdited`; SwiftUI sets it
/// for document scenes only).
struct WindowCloseGuard: NSViewRepresentable {
    let appState: AppState
    let isEdited: Bool

    func makeNSView(context: Context) -> GuardView { GuardView(appState: appState) }
    func updateNSView(_ view: GuardView, context: Context) { view.isEdited = isEdited }

    final class GuardView: NSView {
        private let appState: AppState
        private var proxy: CloseProxy?
        var isEdited = false {
            didSet { if isEdited != oldValue { window?.isDocumentEdited = isEdited } }
        }

        init(appState: AppState) {
            self.appState = appState
            super.init(frame: .zero)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used from a nib") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.isDocumentEdited = isEdited
            guard !(window.delegate is CloseProxy) else { return }
            let proxy = CloseProxy(original: window.delegate, appState: appState)
            self.proxy = proxy
            window.delegate = proxy
            appState.closeWindowWithoutAsking = { [weak window] in window?.close() }
            appState.bringWindowForward = { [weak window] in
                NSApp.activate()   // Quit from the Dock of a hidden app
                if window?.isMiniaturized == true { window?.deminiaturize(nil) }
                window?.makeKeyAndOrderFront(nil)
            }
        }
    }

    /// Answers `windowShouldClose` and forwards everything else to the delegate SwiftUI installed.
    final class CloseProxy: NSObject, NSWindowDelegate {
        private weak var original: NSWindowDelegate?
        private weak var appState: AppState?

        init(original: NSWindowDelegate?, appState: AppState) {
            self.original = original
            self.appState = appState
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            if original?.windowShouldClose?(sender) == false { return false }
            return appState?.windowShouldClose() ?? true
        }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || (original?.responds(to: selector) ?? false)
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            original?.responds(to: selector) == true ? original : super.forwardingTarget(for: selector)
        }
    }
}

/// Quit (⌘Q) asks the same question of the windows that would lose something (`RunGuard`). AppKit: SwiftUI has no quit confirmation.
final class Mac4DSTEMAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        RunGuard.shouldTerminate { sender.reply(toApplicationShouldTerminate: $0) }
    }
}

extension View {
    /// Hosts the question for `appState`'s window, and asks it before the window closes.
    func runInterruptionDialog(_ appState: AppState) -> some View {
        modifier(RunInterruptionDialog(appState: appState, onSheet: false))
    }

    /// The same question on the Open with Options sheet, which hides the window's own.
    func runInterruptionDialogOnSheet(_ appState: AppState) -> some View {
        modifier(RunInterruptionDialog(appState: appState, onSheet: true))
    }
}
