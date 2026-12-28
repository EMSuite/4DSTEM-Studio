//
//  RunInterruptionDialog.swift
//  Role: The question before closing the window, opening another file in it or quitting stops a running analysis (#313) or loses
//        results (#583). Its words are `RunInterruptionWording`'s. Hosted on the dataset window, like `ReopenWithoutSessionDialog`,
//        and on the Open with Options sheet while that is up: a question on the window behind a sheet waits unseen until the sheet
//        goes (#606). The flag it shows is `AppState.pendingRunInterruption`. `WindowCloseGuard` asks it for the window's close
//        button and ⌘W.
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
        let action = appState.pendingRunInterruption
        content.confirmationDialog(
            action.map { appState.interruptionQuestion($0).title } ?? RunInterruptionWording.title(operation: nil),
            isPresented: Binding(
                get: { isShown },
                set: { if !$0 { appState.dismissRunInterruption() } }
            ),
            titleVisibility: .visible,
            presenting: action
        ) { action in
            Button(appState.interruptionQuestion(action).goAhead, role: .destructive) {
                appState.confirmRunInterruption(action)
            }
            Button("Cancel", role: .cancel) { appState.dismissRunInterruption() }
        } message: { action in
            Text(appState.interruptionQuestion(action).message)
        }
    }
}

/// Asks the window's `AppState` before its close button or ⌘W closes it. AppKit: SwiftUI has no close confirmation, so this view
/// finds its window and puts a delegate in front of SwiftUI's own that answers `windowShouldClose` and passes every other call on.
struct WindowCloseGuard: NSViewRepresentable {
    let appState: AppState

    func makeNSView(context: Context) -> GuardView { GuardView(appState: appState) }
    func updateNSView(_ view: GuardView, context: Context) {}

    final class GuardView: NSView {
        private let appState: AppState
        private var proxy: CloseProxy?

        init(appState: AppState) {
            self.appState = appState
            super.init(frame: .zero)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used from a nib") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, !(window.delegate is CloseProxy) else { return }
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

/// Quit (⌘Q) asks the same question while a window runs an analysis or would lose results (`RunGuard`). AppKit: SwiftUI has no quit confirmation.
final class Mac4DSTEMAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        RunGuard.shouldTerminate { sender.reply(toApplicationShouldTerminate: $0) }
    }
}

extension View {
    /// Hosts the question about a running analysis or results that would be lost for `appState`'s window, and asks it before the window closes.
    func runInterruptionDialog(_ appState: AppState) -> some View {
        modifier(RunInterruptionDialog(appState: appState, onSheet: false))
            .background(WindowCloseGuard(appState: appState).frame(width: 0, height: 0).accessibilityHidden(true))
    }

    /// The same question on the Open with Options sheet, which hides the window's own.
    func runInterruptionDialogOnSheet(_ appState: AppState) -> some View {
        modifier(RunInterruptionDialog(appState: appState, onSheet: true))
    }
}
