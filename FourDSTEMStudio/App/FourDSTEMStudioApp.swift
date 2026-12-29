import ShellControls
import ShellLayout
import ShellSpectroscopy
import SwiftUI
import AppKit
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
import SpectroEDX
#endif
import ShellEDXModel

/// Finder integration stays in App/; the window and its controls stay SwiftUI.
@MainActor enum DatasetLocationActions {
    static func reveal(path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}

private struct FocusedAppStateKey: FocusedValueKey {
    typealias Value = AppState
}

extension FocusedValues {
    var appState: AppState? {
        get { self[FocusedAppStateKey.self] }
        set { self[FocusedAppStateKey.self] = newValue }
    }
}

extension AppAppearance {
    /// The one place this maps to SwiftUI: `Session/AppPreferences.swift`
    /// declares the enum but imports no SwiftUI (`docs/architecture.md`:
    /// "Session/ … no SwiftUI"). `nil` for `.system` lets the OS decide. The
    /// exported figures draw in it (`FigureColors.scheme`); the app itself
    /// takes `AppAppearance+App.swift`'s.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// Owns one state graph per window. Keeping this below WindowGroup (rather
/// than on App) prevents a second dataset window from replacing the first
/// window's reader, calibration, cancellation token, or results.
private struct DatasetWindow: View {
    let preferences: AppPreferences
    let recents: RecentDatasets
    /// A File-menu action asked for while no window was focused (`MenuActionRelay`).
    let menuRelay: MenuActionRelay
    /// The window's `AppState`, made on the first read in `body` and never again (`LazyAppState`): this view's `init`
    /// runs every time the scene's content is evaluated, and used to build a whole state graph each time to keep one.
    @State private var holder: LazyAppState
    private var appState: AppState { holder.state }
    @State private var loadedLaunchFixture = false
    #if DEBUG
    /// `--open`'s once-guard, process-wide (a second window must not open the file again).
    static var openedLaunchFile = false
    #endif
    /// A file is being dragged over the window (File > drop-to-open).
    @State private var dropTargeted = false
    @Environment(\.openWindow) private var openWindow
    /// Open object tables follow their run through this relay; optional so the window also runs without it.
    @Environment(PrecipitateReportUpdates.self) private var reportUpdates: PrecipitateReportUpdates?

    /// `preferences` is handed in (not `AppPreferences()` as a default, the
    /// `sessionSidecar` shape) because it must be the
    /// SAME instance the app's `Settings` scene edits — a `didSet` on a
    /// second instance backed by the same `UserDefaults` domain would still
    /// read the right values, but would never observe THIS window's live
    /// changes while Settings is open, which is the whole point of
    /// `@Observable` here. See `AppState.preferences`'s own doc for why
    /// `AppState` needs it at all rather than reading it only from views.
    init(preferences: AppPreferences, recents: RecentDatasets, menuRelay: MenuActionRelay) {
        self.preferences = preferences
        self.recents = recents
        self.menuRelay = menuRelay
        _holder = State(initialValue: LazyAppState { AppState(preferences: preferences, recents: recents) })
    }

    private var externalOpenPatterns: Set<String> {
        ExternalOpen.patterns(holdsDocument: appState.hasDocument, isOpening: appState.datasetSession.isLoading,
                              heldPath: appState.descriptor?.filePath)
    }

    var body: some View {
        ContentView()
            .environment(appState)
            .environment(preferences)
            .environment(recents)
            .appAppearance(preferences.appearance)
            // Drop a dataset on the window to open it (UI audit 2026-10-14, F; HIG, Drag and drop). SwiftUI's own
            // `dropDestination`: the open is `openFile`, the one funnel every other door uses, so a drop meets
            // the same refusals (a load in flight, a sidecar save, a dataset another window holds).
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = DropToOpen.dataset(in: urls) else { return false }
                appState.openFile(url: url)
                return true
            } isTargeted: { dropTargeted = $0 }
            .overlay {
                if dropTargeted {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.accentColor, lineWidth: 3)
                        .padding(2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            // "Ignore Session Sidecar…" / "Reopen Without This Session" ask before they act (owner card Q2 a).
            .reopenWithoutSessionDialog(appState)
            // Closing the window, opening another file or quitting asks first when that stops an analysis (#313) or loses results (#583).
            .runInterruptionDialog(appState)
        .focusedSceneValue(\.appState, appState)
        // Info.plist declares CFBundleDocumentTypes, which puts mac4DSTEM in
        // Finder's "Open With" — this is the handler that requires.
        // `openFile` refuses a second load while one is in flight, so a
        // double-click during a load is declined with a reason rather than
        // reaching HDF5 twice. Driven from Finder on 2026-11-11 (`ExternalOpen`, drive check 3).
        .onOpenURL { url in
            // The file this window holds, opened again from Finder: the window comes forward and nothing reloads.
            if ExternalOpen.isHeld(url, heldPath: appState.descriptor?.filePath) {
                appState.statusText = "\(url.lastPathComponent) is open in this window"
                return
            }
            appState.openFile(url: url)
        }
        // An empty window takes the Finder open; one with a dataset leaves it to a new window (#163).
        .handlesExternalEvents(preferring: externalOpenPatterns, allowing: externalOpenPatterns)
        // Review a6 / owner card D2 (a): a closed window lets go of its dataset at once, even if something still
        // retains its state; a window that appears again is known again (`OpenDatasetRegistry`).
        .onAppear {
            appState.enrollInOpenDatasetRegistry()
            // The agent door (Settings > Agents) knows this window while it is open, and opens with the first window when the
            // person left it on. Asking again for the state it has does nothing.
            Mac4DSTEMAgentDoor.enroll(appState, enabled: preferences.agentDoorEnabled,
                                      runsAllowed: preferences.agentRunsEnabled)
            if let fresh = Mac4DSTEMAgentDoor.setFolder(bookmark: preferences.agentFolderBookmark,
                                                        savesAllowed: preferences.agentFolderSavesEnabled) {
                preferences.agentFolderBookmark = fresh   // the folder moved: keep the bookmark that finds it (#310)
            }
            // A 4D file opened while this window holds only a spectrum image goes to a new window
            // (`AppState.routesOpenToNewWindow`), which takes it through the relay as a menu action.
            appState.openInNewWindow = { [menuRelay, openWindow] url, configure in
                menuRelay.request(.openFile(url, configure: configure))
                openWindow(id: "dataset")
            }
            appState.onPrecipitateReportChange = { [reportUpdates] report in reportUpdates?.publish(report) }
        }
        // The same event stops the window's running job (`windowClosed`): a closed window must not keep computing
        // for a dataset nobody can see. `onDisappear` fires when the hosting view leaves its window; a window
        // that merely hides, minimises or loses focus keeps its content in place and does not fire it.
        .onAppear { RunGuard.enroll(appState) }
        .onDisappear {
            RunGuard.withdraw(appState)
            OpenDatasetRegistry.withdraw(appState)
            Mac4DSTEMAgentDoor.withdraw(appState)
            appState.windowClosed()
        }
        .frame(minWidth: LayoutPolicy.datasetWindowMinimumSize.width,
               minHeight: LayoutPolicy.datasetWindowMinimumSize.height)
        // "Open Dataset…" / "Preprocess Raw Data…" chosen with no window focused opened this one; a
        // `.task`, so the content's own request observers exist before the action fires.
        .task {
            if let action = menuRelay.take() { MenuActionRelay.run(action, in: appState) }
        }
        // My Phases, the shared phase library (#513): read from disk once per launch, by the first window.
        .task { await PhaseServices.loadLibrary() }
        #if DEBUG
        // `--demo-fixture` (UI journeys): the demo opens at launch. DEBUG only (#310).
        .task {
                guard !loadedLaunchFixture,
                      ProcessInfo.processInfo.arguments.contains("--demo-fixture") else {
                    return
                }
                loadedLaunchFixture = true
                let uncalibrated = ProcessInfo.processInfo.arguments.contains(
                    "--demo-uncalibrated"
                )
                await appState.openDemoFixture(calibrated: !uncalibrated)
            }
        // `--open <absolute path>` (a UI journey on a real file, macTEM's launch option): the file opens through the window's own
        // open path; a file that brings a spectrum image shows the EDS room. Once per process. DEBUG only.
        .task {
            let arguments = ProcessInfo.processInfo.arguments
            guard !Self.openedLaunchFile, let i = arguments.firstIndex(of: "--open"), arguments.indices.contains(i + 1),
                  arguments[i + 1].hasPrefix("/") else { return }
            Self.openedLaunchFile = true
            await appState.openFileAsync(url: URL(fileURLWithPath: arguments[i + 1]))
            if appState.hasSpectrumImage { appState.selectWorkspace(.spectroscopy) }
        }
        // The spectrum-only window, before the readers land (v5.0 WP2): metadata only.
        // Once per PROCESS, not per window: a second window (a 4D file opened from the
        // spectrum-only one goes to a new window) must not become spectrum-only too and
        // route its own open onward again.
        .task {
            guard !DemoSpectrumImageSource.openedAtLaunch,
                  ProcessInfo.processInfo.arguments.contains("--demo-spectrum-fixture") else { return }
            DemoSpectrumImageSource.openedAtLaunch = true
            appState.openSpectrumImage(DemoSpectrumImageSource.make(beamEnergyKeV: 200))
            // `--demo-spectrum-regions`: two drawn regions of known size (8 x 8 = 64 px, 4 x 4 = 16 px) for the UI journey, whose synthetic
            // drag does not reach the drawing tool. DEBUG only.
            if ProcessInfo.processInfo.arguments.contains("--demo-spectrum-regions") {
                let session = appState.edx
                session.drawRectangle(PixelRect(x0: 2, y0: 2, x1: 10, y1: 10))
                session.drawRectangle(PixelRect(x0: 20, y0: 20, x1: 24, y1: 24))
                // and a line across the blob (28 px = 28 nm)
                session.drawLine(from: PixelPoint(x: 2, y: 16), to: PixelPoint(x: 30, y: 16))
            }
        }
        #endif
    }
}

private struct DatasetCommands: Commands {
    @FocusedValue(\.appState) private var appState
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL
    let menuRelay: MenuActionRelay
    /// The app-wide list behind File > Open Recent. Also on the focused window's state, but a menu with no window
    /// focused (the last one closed) still has the list.
    let recents: RecentDatasets

    init(menuRelay: MenuActionRelay, recents: RecentDatasets) {
        self.menuRelay = menuRelay
        self.recents = recents
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            // Disabled while this window is loading, and never while the other
            // window might be. A second window gets its own AppState and so its
            // own H5Reader over the one process-wide, NON-THREAD-SAFE libhdf5
            // (`_H5E_stack_g` is a plain global; see `openFile`). This is the
            // cheap half of that defect — it removes the advertised gesture
            // that reaches it fastest, and does not make concurrent HDF5 safe.
            // The real fix is a single actor owning the library handle
            // (`docs/open-items.md`).
            Button("New Dataset Window") { openWindow(id: "dataset") }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(appState?.datasetSession.isLoading ?? false)
            // Also closed while a sidecar save runs: opening another dataset cancels it before it is written, and the
            // labels it carried exist nowhere else (review 2026-10-02 c4). `isBusy` is read first so the menu
            // re-evaluates when the operation starts and ends.
            // With no window focused (none open, or Settings / the object table key) it opens one and
            // runs there (`MenuActionRelay`), so it is enabled then too.
            Button("Open Dataset…") { perform(.openDataset) }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(!MenuActionRelay.isEnabled(
                    hasFocusedWindow: appState != nil,
                    blocked: appState?.datasetSession.isLoading == true || sidecarSaveInFlight))
            // The toolbar-only doors, in the menu where a Mac user looks for them (UI audit 2026-10-14, F).
            Button("Open with Options…") { perform(.openWithOptions) }
                .disabled(!MenuActionRelay.isEnabled(
                    hasFocusedWindow: appState != nil,
                    blocked: appState?.datasetSession.isLoading == true || sidecarSaveInFlight))
            // Recents are on the Welcome screen only while no dataset is open; this keeps them reachable after.
            Menu("Open Recent") {
                ForEach(recents.entries) { recent in
                    Button(recentMenuTitle(recent)) { perform(.openRecent(recent)) }
                }
                Divider()
                Button("Clear Menu") { recents.clearAll() }
            }
            .disabled(recents.entries.isEmpty
                      || !MenuActionRelay.isEnabled(
                          hasFocusedWindow: appState != nil,
                          blocked: appState?.datasetSession.isLoading == true || sidecarSaveInFlight))
            // Always in the menu, dimmed when the window has nothing to reopen or none is open (HIG, Menus): an item that comes and goes is hard to learn.
            Button("Reopen \(appState?.recoveryRecord.map(recoveryName) ?? "Last Dataset")") { appState?.reopenLastDataset() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(appState?.recoveryRecord == nil || sidecarSaveInFlight)
            Divider()
            Button("Show in Finder") {
                if let path = appState?.descriptor?.filePath { DatasetLocationActions.reveal(path: path) }
            }
            .disabled(appState?.descriptor == nil || appState?.datasetSession.isLoading == true)
        }
        CommandGroup(before: .saveItem) {
            Button(DatasetMenuWording.saveSession) {
                if let appState { PendingEdits.run { await appState.saveSession() } }
            }
            .keyboardShortcut("s", modifiers: .command)
            .disabled(appState?.maySaveSession != true)
        }
        CommandGroup(replacing: .importExport) {
            // One name per export, the toolbar's too: "Export <what> PNG…". The figure is exported from the Results inspector, where its
            // images are ticked (SwiftUI's export panel needs a view to present from, and a menu command has none).
            Button("Export Result PNG…") { appState?.exportResultImage() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(appState?.resultPresentation.resultImage == nil
                          && appState?.resultPresentation.resultRGBA == nil)
            Button("Export Diffraction PNG…") { appState?.exportDiffractionImage() }
                .keyboardShortcut("e", modifiers: [.command, .option])
                .disabled(appState?.displayedPattern == nil)
            // One sheet for a raw file and for the open dataset's current view
            // (X3): with a cube open it is pre-filled with that view.
            Button("Preprocess Raw Data…") { perform(.preprocess) }
                .disabled(!MenuActionRelay.isEnabled(
                    hasFocusedWindow: appState != nil,
                    blocked: appState?.isBusy == true || appState?.datasetSession.isLoading == true)
                    // Row 8c (ADR 058): a 4D verb has nothing to act on in a spectrum-only window (`DatasetMenuRule`).
                    || appState.map { !DatasetMenuRule.showsPreprocessRawData(in: $0) } == true)
            // The Spectroscopy room's exports, in the menu bar while that room is on screen (UI audit 2026-10-14, The menu bar);
            // enabled by the inspector buttons' own rules (`SpectroscopyMenuRule`).
            if let appState, let session = edsSession {
                Divider()
                let hasFit = session.fit != nil && !session.isFitting && !session.isChecking
                Button("Export Spectrum CSV\u{2026}") { exportEDS(.spectrum, appState) }.disabled(session.spectrumCounts.isEmpty)
                Button("Export Maps\u{2026}") { exportEDS(.mapsPNG, appState) }.disabled(session.shownTiles.isEmpty)
                Button("Export Results CSV\u{2026}") { exportEDS(.results, appState) }.disabled(!hasFit)
                Button("Export Method JSON\u{2026}") { exportEDS(.method, appState) }.disabled(!hasFit)
                Button("Export Regions CSV\u{2026}") { exportEDS(.pins, appState) }.disabled(session.pins.isEmpty)
            }
        }
        CommandGroup(replacing: .sidebar) {
            // Labels follow what is on screen, and the action acts on it too
            // (`toggleNavigator`): a sidebar the narrow window stepped aside
            // reads "Show Sidebar", and showing it keeps it shown. No
            // enablement check: the window's minimum fits both panels open.
            Button(appState?.navigation.panels.sidebarIsVisible == true ? "Hide Sidebar" : "Show Sidebar") {
                appState?.navigation.panels.toggleSidebar()
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
            Button(appState?.navigation.panels.inspectorIsVisible == true ? "Hide Inspector" : "Show Inspector") {
                appState?.navigation.panels.showInspectorPane.toggle()
            }
            // The one key, also the toolbar button's (`InspectorToggleButton`): Opt-Cmd-I, as Mac apps with an
            // inspector have it (HIG, Keyboards). It was Ctrl-Cmd-I here and a hidden Opt-Cmd-0 on the button.
            .keyboardShortcut("i", modifiers: [.command, .option])
            Button(appState?.navigation.panels.showProcessArea == true ? "Hide Bottom Pane" : "Show Bottom Pane") {
                appState?.navigation.panels.showProcessArea.toggle()
            }
            .keyboardShortcut("l", modifiers: [.command, .control])
            .disabled(appState?.hasDataset != true || appState?.navigation.workspaceArea == .results)
        }
        // The Help menu (#487): the app ships no help book, so the system's Help item only said help was unavailable. In its
        // place, the documentation and tutorials on the website, the support page and an email to the project (`FeedbackLinks`);
        // the links open in the browser and the app itself sends nothing.
        CommandGroup(replacing: .help) {
            Button("\(AppName.display) Help") { if let url = FeedbackLinks.help { openURL(url) } }
                .keyboardShortcut("?", modifiers: .command)
            Button("Tutorials") { if let url = FeedbackLinks.tutorials { openURL(url) } }
            Divider()
            Button("\(AppName.display) Support") { if let url = FeedbackLinks.support { openURL(url) } }
            Button("Send Feedback…") { if let url = FeedbackLinks.mail { openURL(url) } }
        }
        CommandMenu("Analysis") {
            Button("Run Current Task") {
                if let appState { Task { await appState.runPrimaryWorkspaceTask() } }
            }
            .keyboardShortcut("r", modifiers: .command)
            // Review e6: the toolbar's own readiness, so ⌘R is never a dead key.
            .disabled(appState?.canRunPrimaryWorkspaceTask != true)
            // Cmd-. is the Mac's cancel (HIG, Keyboards); Esc stays with the sheets and panels that own it.
            Button("Cancel Analysis") { appState?.cancelActiveOperation() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(appState?.canCancelActiveOperation != true)
            if let appState, let session = edsSession {
                Divider()
                // The region tool, from the keyboard (the inspector's Tools control is the pointer's way): Ctrl-Cmd-0 to 4.
                Button("Select Tool") { appState.edxRoom.tool = .pointer }.keyboardShortcut("0", modifiers: [.command, .control])
                Button("Rectangle Region Tool") { appState.edxRoom.tool = .rectangle }.keyboardShortcut("1", modifiers: [.command, .control])
                Button("Ellipse Region Tool") { appState.edxRoom.tool = .ellipse }.keyboardShortcut("2", modifiers: [.command, .control])
                Button("Polygon Region Tool") { appState.edxRoom.tool = .polygon }.keyboardShortcut("3", modifiers: [.command, .control])
                Button("Line Tool") { appState.edxRoom.tool = .line }.keyboardShortcut("4", modifiers: [.command, .control])
                Button("Pin Region") { session.pinRegion() }
                    .disabled(!session.hasImage || session.selectedPin != nil)
            }
        }
        CommandMenu("Dataset") {
            Button(DatasetMenuWording.saveResult) {
                appState?.saveCurrentResultToSessionSidecar()
            }
            .disabled((appState?.resultPresentation.resultImage == nil
                       && appState?.resultPresentation.resultRGBA == nil)
                      || appState?.isBusy == true
                      || appState?.gates.mayWriteSidecar != true)
            Button(DatasetMenuWording.saveCalibration) {
                appState?.saveCalibrationToSessionSidecar()
            }
            .disabled(appState?.hasDataset != true
                      || appState?.isBusy == true
                      || appState?.gates.mayWriteSidecar != true)
            Divider()
            Button(DatasetMenuWording.allowAccess) {
                appState?.allowAccessToSessionSidecar()
            }
            .disabled(appState?.hasDataset != true
                      || appState?.isBusy == true
                      || appState?.sessionSidecar.unreadableReason == nil)
            Button(DatasetMenuWording.change) {
                appState?.saveSessionSidecarAs()
            }
            .disabled(appState?.hasDataset != true
                      || appState?.isBusy == true)
            Button(DatasetMenuWording.ignore) {
                appState?.reopenIgnoringSessionSidecar()
            }
            .disabled(appState?.hasDataset != true || appState?.isBusy == true)
            Divider()
            Button("Apply Saved Controls") {
                appState?.applySelectedSavedControls()
            }
            .disabled(appState?.selectedSavedControlRehydration == nil || appState?.isBusy == true)
            .help(appState?.selectedSavedControlRehydration.map { "Apply \($0.summary). This does not rerun or restore transient arrays." }
                ?? "Select a saved result that was kept with its settings.")
        }
        CommandMenu("Workspace") {
            // ⌘1…⌘7 in list order: the rooms follow the pipeline,
            // Spectroscopy is ⌘6 and Results stays last, ⌘7 (ADR 053 item 3).
            ForEach(WorkspaceArea.allCases) { area in
                workspaceCommand(area, key: KeyEquivalent(area.shortcutDigit))
            }
            // mac4DSTEM#279: the task inside a room, from the keyboard and through accessibility, as the rows above choose rooms.
            Divider()
            Button("Next Task") { if let mode = appState?.adjacentTask(1) { appState?.selectTask(mode) } }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(appState?.adjacentTask(1) == nil)
            Button("Previous Task") { if let mode = appState?.adjacentTask(-1) { appState?.selectTask(mode) } }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(appState?.adjacentTask(-1) == nil)
        }
    }

    /// The EDS room's session while that room is on screen with a spectrum image in the focused window; its commands exist only then.
    private var edsSession: EDXSession? {
        guard let appState, appState.navigation.workspaceArea == .spectroscopy, appState.hasSpectrumImage else { return nil }
        return appState.edx
    }

    /// A menu export goes through the room's own export (the save panel, or `--export-dir` in a journey).
    private func exportEDS(_ kind: EDXExportKind, _ appState: AppState) {
        Task { await appState.edxRoom.export(kind, from: appState.edx, directory: appState.exportDirectory) { appState.statusText = $0 } }
    }

    /// Runs `action` in the focused window, or — with none — asks for it and opens a window that takes it.
    private func perform(_ action: MenuAction) {
        if let appState {
            MenuActionRelay.run(action, in: appState)
        } else {
            menuRelay.request(action)
            openWindow(id: "dataset")
        }
    }

    /// A session-sidecar save is running (review 2026-10-02 c4) — see the Open commands above.
    private var sidecarSaveInFlight: Bool {
        appState?.isBusy == true && SessionSidecarLocator.isSaveInFlight(appState?.activeOperation)
    }

    /// The Open Recent title: the dataset's name, with where it lives only when another recent has the same name.
    private func recentMenuTitle(_ recent: RecentDataset) -> String {
        let sameName = recents.entries.filter { $0.displayName == recent.displayName }.count > 1
        guard sameName, let location = recents.locationLabels[recent.id] else { return recent.displayName }
        return "\(recent.displayName) — \(location)"
    }

    private func recoveryName(_ recovery: DatasetRecoveryRecord) -> String {
        appState?.recents.entry(withID: recovery.datasetID)?.displayName
            ?? "Last Dataset"
    }

    private func workspaceCommand(_ area: WorkspaceArea, key: KeyEquivalent) -> some View {
        Button("Go to \(area.title)") { appState?.selectWorkspace(area) }
            .keyboardShortcut(key, modifiers: .command)
            // A spectrum-only window offers Spectroscopy and Results; with a
            // 4D cube every room; with nothing open, none (as before).
            .disabled(appState?.isWorkspaceAvailable(area) != true)
    }
}

@main
struct FourDSTEMStudioApp: App {
    /// Quit asks before it stops a running analysis (#313, `RunGuard`).
    @NSApplicationDelegateAdaptor(Mac4DSTEMAppDelegate.self) private var appDelegate
    // ONE instance for the whole process, shared by every dataset window and
    // the Settings scene — `UserDefaults` would make a second instance read
    // the same values, but only this one is `@Observable`-linked to what
    // Settings edits live (`DatasetWindow.init`'s doc explains why that
    // matters). See `ROADMAP.md` "Settings window, Xcode-style sidebar".
    @State private var preferences = AppPreferences()
    @State private var recents = RecentDatasets()
    // The object table's selection, read by every dataset window's scan pane
    // (`PrecipitateTableSelection`). App-scoped because the table is a separate
    // scene holding a snapshot, not a link to any one window's AppState.
    @State private var tableSelection = PrecipitateTableSelection()
    // The other way: a dataset window's report to the object tables of the same run (`PrecipitateReportUpdates`).
    @State private var reportUpdates = PrecipitateReportUpdates()
    init() {
        UITestingLaunch.resetSavedState()
        UITestingPlacement.installIfTesting()
    }
    // File-menu actions asked for while no dataset window is focused (`MenuActionRelay`): read by the
    // commands, taken by the window they open.
    @State private var menuRelay = MenuActionRelay()
    #if SPARKLE
    // The website download's updater (App/SoftwareUpdate.swift); the App Store build has none.
    @State private var softwareUpdate = SoftwareUpdate()
    #endif

    var body: some Scene {
        WindowGroup(AppName.display, id: "dataset") {
            DatasetWindow(preferences: preferences, recents: recents, menuRelay: menuRelay)
                .environment(tableSelection)
                .environment(reportUpdates)
        }
            .defaultSize(width: UITestingLaunch.isActive ? UITestingLaunch.windowWidth : LayoutPolicy.datasetWindowIdealSize.width,
                         height: UITestingLaunch.isActive ? UITestingLaunch.windowHeight : LayoutPolicy.datasetWindowIdealSize.height)
            // `--ui-testing` (UI test target): one 1440 x 900 window (or the `--ui-window-width`); windows are not restored by the test's own launch.
            // A launch always presents the window (a UI test's launch has no restored state to present it).
            .defaultLaunchBehavior(.presented)
            .handlesExternalEvents(matching: ["*"])   // a launch event from the test runner opens this window, as macTEM's does
            .windowStyle(.titleBar)
            .windowToolbarStyle(.unified)
            .commands {
                DatasetCommands(menuRelay: menuRelay, recents: recents)
                ZoomCommands()   // View > Zoom In / Zoom Out / Zoom to Fit (MacEMUI ShellControls, ZoomCommands.swift)
                #if SPARKLE
                SoftwareUpdateCommands(update: softwareUpdate)   // mac4DSTEM > Check for Updates…
                #endif
            }
            // The Dock's list of recent files follows the app's (#306). On the scene, not on the window's content: the list can be
            // cleared with no dataset window open.
            .onChange(of: recents.entries.first) { old, new in SystemRecents.follow(from: old, to: new, in: .shared) }
        // The object table (`UI/PrecipitateObjectsWindow.swift`): a snapshot
        // value, so it needs no reference to the dataset window's AppState and
        // can stay open beside the map. Opened from the Precipitates section.
        WindowGroup("Precipitate Objects", for: PrecipitateObjectReport.self) { $report in
            if let report {
                PrecipitateObjectsWindow(report: report)
                    .environment(tableSelection)
                    .environment(reportUpdates)
                    .appAppearance(preferences.appearance)
            }
        }
            .defaultSize(width: 1180, height: 680)
            .windowToolbarStyle(.unified)
            // A snapshot of a run in a session that is gone: reopened at launch
            // it would sit detached from any map, its selection matching no run.
            .restorationBehavior(.disabled)
        // `UI/SettingsWindow.swift`'s sidebared `NavigationSplitView` hosts
        // this; its Materials Project section is the original `Form`
        // section, moved rather than rewritten (see its own header).
        Settings {
            SettingsWindow()
                .appAppearance(preferences.appearance)
                .environment(preferences)
                .environment(recents)
                #if SPARKLE
                .environment(softwareUpdate)
                #endif
        }
    }
}
