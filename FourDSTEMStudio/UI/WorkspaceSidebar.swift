import ShellControls
import ShellLayout
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

/// The left column: navigation and session context only. Controls that used to
/// share this column with the workspace/task lists (v1's `PrepareSidebar`,
/// `ImageSidebar`, `MapSidebar`, `PhaseSidebar`, `ResultsSidebar`, and the
/// sidecar actions) now live in their owning inspector or the Dataset menu.
///
/// A source list, not a settings pane: selection, hover, the row capsule and
/// `AXOutlineRow` all come from the `List` itself, tagged with `WorkspaceRoute` so
/// selection binds straight onto `appState.workspaceRoute`.
struct WorkspaceSidebar: View {
    @Environment(AppState.self) private var appState
    @State private var pendingResultRemoval: SessionResultDescriptor?

    var body: some View {
        WorkspaceSidebarFrame(selection: appState.workspaceRoute) {
            if !appState.hasDocument {
                Section("Dataset") {
                    Button {
                        appState.requestOpenDataset()
                    } label: {
                        Label("Open Dataset…", systemImage: "folder")
                    }
                    Button {
                        appState.requestOpenDatasetWithOptions()
                    } label: {
                        Label("Open with Options…", systemImage: "folder.badge.gearshape")
                    }
                    Button {
                        appState.requestPreprocessRawData()
                    } label: {
                        Label("Preprocess…", systemImage: "gearshape")
                    }
                    .help("Preprocess Raw Data…")
                }
            }

            // A 4D room in a spectrum-only window is listed, dimmed and not selectable: the list keeps its seven rows and its
            // shortcuts, and nothing leads into an empty room (`WorkspaceRoomsSection`).
            WorkspaceRoomsSection(
                rooms: WorkspaceArea.allCases,
                tag: { WorkspaceRoute.workspace($0) },
                isAvailable: { !appState.isWorkspaceWithheld($0) },
                unavailableHelp: { "\($0.title) works on a 4D-STEM scan; this window holds a spectrum image only." },
                badge: { $0 == .results ? appState.sessionInventory.results.count : 0 },
                selection: appState.workspaceRoute   // rows are buttons to VoiceOver and its press chooses the room (EMSuiteUI#131)
            ) {
                if let hint = ProductWorkflow.nextStepHint(
                    for: appState.navigation.workspaceArea,
                    readiness: appState.productWorkflowReadiness,
                    calibrationReady: appState.calibrationSession.readiness.isReady
                ) {
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        // A `.sidebar` List gives its rows no width, so this
                        // takes its one-line ideal and truncates — UI
                        // contract rule 5 says that's the choice, not a
                        // finding — but a hint nobody can finish reading is
                        // useless, so the full sentence is on hover.
                        .help(hint)
                        .accessibilityIdentifier("workspace.nextStepHint")
                }
            }

            let area = appState.navigation.workspaceArea
            if !area.analysisModes.isEmpty {
                Section(area.title) {
                    let groups = area.taskFamilyGroups
                    let showsLabels = area.showsTaskFamilyLabels
                    ForEach(groups) { group in
                        if showsLabels {
                            Text(group.family.groupLabel)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier(
                                    "task.group.\(group.family.accessibilitySuffix)"
                                )
                        }
                        ForEach(group.modes) { mode in
                            taskRow(mode).tag(WorkspaceRoute.task(mode))
                        }
                    }
                }
            }

            if area == .spectroscopy {
                SpectroscopySidebarSections()
            }

            SessionSection(pendingResultRemoval: $pendingResultRemoval)
        }
        .id(WorkspaceRoute.sidebarListIdentity(area: appState.navigation.workspaceArea, spectrumOnly: appState.isSpectrumOnly))
        .confirmationDialog(
            "Remove Saved Result?",
            isPresented: Binding(
                get: { pendingResultRemoval != nil },
                set: { if !$0 { pendingResultRemoval = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingResultRemoval
        ) { result in
            Button("Remove \(result.displayName)", role: .destructive) {
                pendingResultRemoval = nil
                PendingEdits.run { await appState.removeSavedSessionResult(result) }
            }
            Button("Cancel", role: .cancel) { pendingResultRemoval = nil }
        } message: { result in
            Text("This removes \(result.displayName) from the session file.")
        }
    }

    /// Three states, matching the inspector's own "Computed this session"
    /// glyphs — orange `!` blocked, empty circle ready, green check produced
    /// this session. In a `.sidebar` List a trailing glyph goes in an
    /// `HStack` with a `Spacer`, not in a `LabeledContent`: `LabeledContent`
    /// only stacks its label vertically inside a `Form`, and in a List row it
    /// lays out horizontally and crushes the row onto one truncated line.
    private func taskRow(_ mode: AnalysisMode) -> some View {
        let unmet = taskUnmetCount(mode)
        let state = taskProductState(mode)
        let produced = state.isProduced
        return HStack {
            Label {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    // Short in the narrow sidebar; the full title is on hover.
                    Text(mode == .diffractionGroups ? "Groups" : mode.productTitle)
                        .lineLimit(1)
                    if mode.isAdvanced {
                        Text("Advanced").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: mode.systemImage)
            }
            Spacer()
            if let reason = state.staleReason {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundStyle(Color.orange)
                    .help(reason)
                    .accessibilityIdentifier("task.\(mode.id).stale")
            } else {
                Image(systemName: produced
                        ? "checkmark.circle.fill"
                        : (unmet == 0 ? "circle" : "exclamationmark.circle.fill"))
                    .foregroundStyle(produced
                        ? Color.green
                        : (unmet == 0 ? Color.secondary : Color.orange))
            }
        }
        .help(state.staleReason ?? "\(mode.productTitle) — \(mode.productSubtitle)")
        // One element for the row that CONTAINS its children: without it the row's identifier below is pushed down onto every
        // child and the stale glyph's own `task.<Task>.stale` is lost (a journey could not find it, 2026-10-30).
        .accessibilityElement(children: .contain)
        .accessibilityLabel(taskAccessibilityLabel(mode))
        .accessibilityIdentifier("task.\(mode.id)")
        .accessibilityHint(mode.productSubtitle)
        // mac4DSTEM#279: the row is a container to accessibility, so the List's own selection never reached VoiceOver or an
        // AX client (AXPress answered success and did nothing). The row is a button that chooses its task, and says when it
        // is the chosen one.
        .accessibilityAddTraits(appState.navigation.analysisMode == mode ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { appState.selectTask(mode) }
    }

    private func taskUnmetCount(_ mode: AnalysisMode) -> Int {
        ProductWorkflow.prerequisites(
            for: mode, readiness: appState.productWorkflowReadiness
        ).count
    }

    /// The state of this task's retained product, or of a map of this task
    /// restored from the session file (`AppState.taskProductState(for:)`). For
    /// an in-memory product it is the rule the inspector's "In memory" rows
    /// apply, so those two surfaces cannot disagree on its staleness.
    private func taskProductState(_ mode: AnalysisMode) -> TaskProductState {
        appState.taskProductState(for: mode)
    }

    /// Readiness is folded into the label rather than left on the glyph: an
    /// `accessibilityLabel` on a container replaces its children's, so a
    /// label on the image alone would never be announced.
    private func taskAccessibilityLabel(_ mode: AnalysisMode) -> String {
        switch taskProductState(mode) {
        case .current: return "\(mode.productTitle), computed"
        case .stale: return "\(mode.productTitle), computed with earlier settings"
        case .none: break
        }
        let unmet = taskUnmetCount(mode)
        if unmet == 0 { return "\(mode.productTitle), ready" }
        return "\(mode.productTitle), \(unmet) requirement\(unmet == 1 ? "" : "s") missing"
    }
}

// MARK: - The Spectroscopy room's tools

/// The Spectroscopy room's sidebar (ADR 056): its tools, selectable like another room's tasks. One today, "EDX"; the
/// steps, the region list and the dataset rows of the first build are gone, the sidebar is static.
struct SpectroscopySidebarSections: View {
    var body: some View {
        Section(WorkspaceArea.spectroscopy.title) {
            ForEach(SpectroscopyTool.allCases) { tool in
                Label(tool.title, systemImage: tool.systemImage)
                    .accessibilityIdentifier("spectroscopy.tool.\(tool.rawValue)")
                    .tag(WorkspaceRoute.spectroscopyTool(tool))
            }
        }
    }
}

// MARK: - What is loaded, and what session it carries

/// The bottom of the source list: which dataset is open and what saved
/// session came with it. The sidecar warnings live here, not only in Info,
/// because a saved session that cannot be read, describes a region this
/// file doesn't have, or was computed on a different view changes what
/// every number on screen means — that has to sit in permanent view, not
/// one tab away where a user would not think to look; the detail stays in
/// Info.
///
/// Rows here are List rows, not Form rows, so they stack explicitly —
/// `LabeledContent` would lay them out on one line and truncate.
struct SessionSection: View {
    @Environment(AppState.self) private var appState
    @Binding var pendingResultRemoval: SessionResultDescriptor?
    @State private var pendingMapRemoval: StoredWorkingMap.Kind?

    var body: some View {
        if let descriptor = appState.descriptor, descriptor.is4D {
            Section("Dataset") {
                VStack(alignment: .leading, spacing: 2) {
                    Label(descriptor.fileName, systemImage: "cube.transparent")
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(descriptor.rx) × \(descriptor.ry) scan · \(descriptor.qx) × \(descriptor.qy) detector")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    // Residency, not telemetry: resident and streaming produce
                    // identical numbers, so nothing else on screen tells a user
                    // which path their analyses took, which makes this
                    // provenance — it belongs beside the dataset it describes,
                    // not four interactions deep in a collapsible inspector.
                    // App resident memory and the cube's byte count stay out:
                    // one is a debugger readout, the other a static file
                    // property, and Info › Performance carries both.
                    Text(appState.residency.summary)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .help(descriptor.fileName)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("sidebar.dataset")
            }

            Section {
                warnings
                unsaved
                inventory
            } header: {
                // The identifier is the heading's alone (#164): on the Section it reached every row and replaced
                // the rows' own, so a press on "sidebar.session.allowAccess" found no button and landed on the
                // heading.
                Text("Session")
                    .accessibilityIdentifier("sidebar.session")
            }
            // Contents, not navigation. NOTE: a `.sidebar` List re-applies its
            // own font to every Label, so a `.font()` here does nothing — it
            // has to go on each row, which is why they carry it individually.
        }
    }

    /// The three states in which the saved session and the loaded data do not
    /// agree. The headline names the state; the line under it is the way out
    /// (`SessionSidebarWording`, one short line, owner card Q4 d), and the full
    /// refusal is on hover — the Info tab does not carry it.
    @ViewBuilder
    private var warnings: some View {
        if let shown = SessionSidebarWording.warning(
            unreadableReason: appState.sessionSidecar.unreadableReason,
            gates: appState.gates,
            recorded: appState.sessionLoadSpecification,
            loaded: appState.loadedView.specification) {
            warning(shown)
            if shown.kind == .unreadable, SessionSidebarWording.offersAllowAccess(reason: shown.help) {
                // The way out, where the warning is (2026-09-30): the sandbox grant the app lacks for a sibling it
                // never saved from this Mac. One open panel at the file, then the dataset reopens with its session.
                Button(SessionSidebarWording.allowAccessTitle) { appState.allowAccessToSessionSidecar() }
                    .controlSize(.small)
                    .disabled(appState.isBusy)
                    .help("Choose the session file beside this dataset so \(AppName.display) may read it; the dataset then reopens with its session.")
                    .accessibilityIdentifier("sidebar.session.allowAccess")
            }
        }
    }

    /// `shown.shown` is the one short line under the headline; `shown.help` is the hover (the headline and the
    /// whole text). The headline is uncapped (it wraps, at most 64 characters — `SessionSidebarWording`); the
    /// detail keeps three caption lines so the row cannot grow past them.
    private func warning(_ shown: SessionSidebarWarning) -> some View {
        let headline = shown.headline
        let detail = shown.shown
        return VStack(alignment: .leading, spacing: 2) {
            // Colour on the symbol only (HIG, Color); the headline stays primary text.
            Label {
                Text(headline)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            .lineLimit(nil)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
        .help(shown.help)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(shown.identifier)
    }

    /// Finished results the session file does not hold yet, and the command that keeps them (#576): in view from the moment a run ends,
    /// so nobody learns it from the question when the window closes.
    @ViewBuilder
    private var unsaved: some View {
        let items = appState.unsavedResults
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label("Not saved: \(UnsavedWork.list(items))", systemImage: "circle.dotted")
                    .font(.caption)
                    .imageScale(.small)
                    .lineLimit(nil)
                    .help("Save Session keeps the calibration, the disks and the strain, orientation and phase maps with this dataset, ready to work "
                          + "with when it is opened again. Of a grain map or a reconstruction it can only keep a picture: Save Current Result to Session.")
                    .accessibilityIdentifier("sidebar.session.unsaved")
                if items.contains(where: \.isKept) {
                    Button(DatasetMenuWording.saveSession) { PendingEdits.run { await appState.saveSession() } }
                        .controlSize(.small)
                        .disabled(!appState.maySaveSession)
                        .help(appState.isBusy ? "Wait for the running analysis, or stop it first."
                              : appState.gates.sidecarRewriteRefusal() ?? "File › Save Session (⌘S)")
                        .accessibilityIdentifier("sidebar.session.save")
                }
            }
        }
    }

    /// A map the file keeps as a map. Remove sits in its context menu, as for a saved result (Results shows it as a button), and asks.
    private func keptMapRow(_ map: KeptMap) -> some View {
        let kind = map.kind, text = KeptMapWording(map, loaded: appState.loadedView.specification, notUsed: appState.unsavedWork.notUsed[kind])
        return Label(text.title, systemImage: "tablecells")
            .font(.caption)
            .imageScale(.small)
            .lineLimit(2)
            .help(text.help)
            .contextMenu {
                Button(role: .destructive) { pendingMapRemoval = kind } label: { Label("Remove \(kind.title)", systemImage: "trash") }
                    .disabled(appState.isBusy || appState.gates.sidecarRewriteRefusal(removing: kind) != nil)
            }
            .keptMapRemovalDialog(kind, pending: $pendingMapRemoval)
            .accessibilityIdentifier("sidebar.session.keptMap")
    }

    /// What the sidecar holds — on the left, so the user sees what came
    /// with the dataset right after loading it. Info keeps the two sections
    /// that explain a sidecar the app could not read or could not fit;
    /// that's the half of the split the comment above deliberately kept
    /// there.
    ///
    /// Every row takes the `.sidebar` List's one-line ideal and truncates, so
    /// the detail a row cannot show is on `.help`, the same choice the
    /// next-step hint makes. Nothing here uses `.fixedSize()`: a split column
    /// may not change its own minimum (`docs/open-items.md`).
    @ViewBuilder
    private var inventory: some View {
        if let descriptor = appState.descriptor, appState.sessionInventory.hasSidecar {
            // Goes through the seam rather than deriving the path itself: a
            // bookmark resolving to a sidecar the user had renamed once made
            // the app name a file it wasn't reading.
            let sidecar = appState.sessionSidecar.location(for: descriptor)
            // States plainly that these results came from a file loaded
            // beside the cube, not from this session's work — short enough
            // to survive a sidebar row's one-line width; the full sentence
            // is on hover, the same choice the next-step hint makes.
            let wording = SessionSidebarWording.explainer(
                savedThisSession: appState.sessionSidecar.wroteThisSession)
            Text(wording.text)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(wording.help)
                .accessibilityIdentifier("sidebar.session.explainer")

            // No summary line: the rows below name the same objects it counted.
            Label(sidecar.lastPathComponent, systemImage: "externaldrive")
                .font(.caption)
                .imageScale(.small)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(sidecar.lastPathComponent)
                .accessibilityIdentifier("sidebar.session.sidecar")

            if appState.sessionInventory.hasCalibration {
                // A calibration the session refused for this view is in the file
                // and not in use: the row must not read as loaded (drive 2B f2).
                let refused = CalibrationCarryNotes.sessionCalibrationRefused(
                    appState.loadedView.invalidatedCalibration)
                Label(SessionSidebarWording.calibrationRowTitle(refusedForThisView: refused),
                      systemImage: "scope")
                    .font(.caption)
                    .imageScale(.small)
                    .foregroundStyle(refused ? Color.secondary : Color.primary)
                    .lineLimit(1)
                    .help(refused
                          ? "The saved calibration was not applied to this view — Info › Not carried into this view says why."
                          : "")
                    .accessibilityIdentifier("sidebar.session.calibration")
            }
            if appState.sessionInventory.hasBraggVectors {
                Label("BraggVectors", systemImage: "circle.grid.cross")
                    .font(.caption)
                    .imageScale(.small)
                    .accessibilityIdentifier("sidebar.session.braggVectors")
            }
            ForEach(appState.sessionInventory.workingMaps) { keptMapRow($0) }
            ForEach(appState.sessionInventory.results) { result in
                savedResultRow(
                    result, isCurrent: result.id == appState.savedResultOnScreen
                )
            }
        } else if let aside = appState.sessionSidecar.setAside {
            Text("Saved session left aside")
                .font(.caption)
                .foregroundStyle(.secondary)
                .help("\(aside.lastPathComponent) stays as it is. This window's work is saved in a file of its own.")
                .accessibilityIdentifier("sidebar.session.aside")
        } else if appState.sessionSidecar.mayClaimNothingSaved(hasSidecar: appState.sessionInventory.hasSidecar), appState.unsavedResults.isEmpty {
            // Not under "could not be read": a session IS saved there (review 2026-10-02 e10).
            Text("Nothing saved yet")
                .font(.caption)
                .foregroundStyle(.secondary)
                .help("Nothing is saved with this dataset yet.")
                .accessibilityIdentifier("sidebar.session.empty")
        }
    }

    /// A saved result as a source-list row. The Info panel's version stacked
    /// three caption lines and a trailing sampling value under the name; a
    /// `.sidebar` row has no width to spend on them, so one caption line
    /// survives and the rest is on `.help`.
    ///
    /// Remove lives in the row's context menu, not a second visible row per
    /// result as Info had it: two rows per saved result fills this column,
    /// and a right-click is the source-list idiom for acting on a row. This
    /// is placement, and the owner's to overrule on screen.
    @ViewBuilder
    private func savedResultRow(_ result: SessionResultDescriptor, isCurrent: Bool) -> some View {
        Button {
            PendingEdits.run { await appState.selectSavedSessionResult(result) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Label(
                    result.displayName,
                    systemImage: isCurrent
                        ? "eye.fill"
                        : (result.storage == .rgba8 ? "paintpalette" : "map")
                )
                .font(.caption)
                .imageScale(.small)
                .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                Text(resultDetail(result))
                    .font(.caption2)
                    .fontDesign(.monospaced)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(resultHelp(result))
        .contextMenu {
            Button(role: .destructive) {
                pendingResultRemoval = result
            } label: {
                Label("Remove \(result.displayName)", systemImage: "trash")
            }
            // C4(a): removal rebuilds the sidecar too — same gate as the saves, asked for this removal (review a5:
            // removing the last result saved on another view stays possible, it is the remedy).
            .disabled(appState.isBusy || !appState.gates.mayRemoveFromSidecar(kind: result.kind))
        }
        .accessibilityIdentifier("sidebar.session.result")
    }

    /// The one caption line a sidebar row can show.
    private func resultDetail(_ result: SessionResultDescriptor) -> String {
        "\(result.width)×\(result.height) · "
            + (result.storage == .rgba8 ? "RGBA8" : "float32")
            + " · \(result.valueUnits)"
    }

    /// Everything the row had to drop, plus what Info's version carried in
    /// its tooltip.
    private func resultHelp(_ result: SessionResultDescriptor) -> String {
        var lines = ["\(result.displayName) — \(resultDetail(result))"]
        if let sampling = SessionResultPresentation.sampling(
            row: result.pixelSizeRow, column: result.pixelSizeColumn,
            units: result.pixelUnits
        ) {
            lines.append(sampling)
        }
        if let provenance = SessionResultPresentation.provenance(result.provenance) {
            lines.append(provenance)
        }
        lines.append("\(result.kind) · \(result.id)")
        return lines.joined(separator: "\n")
    }

}

/// One of the Session section's three warnings, as the sidebar draws it: the headline, the short line under it,
/// the hover and the accessibility identifier. `SessionSidebarWording.warning` decides it; the view only draws it.
struct SessionSidebarWarning: Equatable {
    enum Kind: Equatable { case unreadable, doesNotFit, differentView }
    let kind: Kind
    let headline: String
    /// The one short line under the headline.
    let shown: String
    /// The hover: the headline and the WHOLE text, never the short line alone.
    let help: String
    let identifier: String

    init(kind: Kind, headline: String, shown: String, full: String, identifier: String) {
        self.kind = kind
        self.headline = headline
        self.shown = shown
        self.help = SessionSidebarWording.warningHelp(headline: headline, detail: full)
        self.identifier = identifier
    }
}

/// The Session section's sentences that depend on state, as pure functions
/// (a view describes UI only).
enum SessionSidebarWording {
    /// The warning the Session section shows, or nil when the saved session and the loaded data agree. In order:
    /// a sidecar that could not be read; a recorded view this file does not have; a session saved on another view
    /// than the loaded one. In the last case the refusal is asked of `gates` (the carried-view one: a failed
    /// restore leaves `recorded` nil, or is the branch before it); with saving refused the line shown is its
    /// remedy and the refusal is the hover (owner card D3 a, Q4 d).
    @MainActor
    static func warning(
        unreadableReason: String?, gates: SessionGates, recorded: LoadSpecification?, loaded: LoadSpecification
    ) -> SessionSidebarWarning? {
        if let reason = unreadableReason {
            let text = unreadableDetail(reason: reason)
            return SessionSidebarWarning(kind: .unreadable, headline: unreadableHeadline,
                                         shown: text.shown, full: text.full,
                                         identifier: "sidebar.session.unreadable")
        }
        if let failure = gates.sidecarRestoreFailure, failure.kind == .doesNotFit {
            return SessionSidebarWarning(kind: .doesNotFit, headline: doesNotFitHeadline,
                                         shown: failure.message, full: failure.message,
                                         identifier: "sidebar.session.doesNotFit")
        }
        let refusal = gates.sidecarRewriteRefusal()
        // A session saved on this view can still keep a map of another one, which a save must not replace (#576).
        if let recorded, recorded != loaded || refusal != nil {
            let text = differentViewDetail(
                refusal: refusal,
                saved: recorded.provenanceSummary ?? "whole file",
                loaded: loaded.provenanceSummary ?? "whole file")
            return SessionSidebarWarning(kind: .differentView, headline: differentViewHeadline,
                                         shown: text.shown, full: text.full,
                                         identifier: "sidebar.session.provenanceMismatch")
        }
        return nil
    }

    // The three warning headlines. At most 64 characters each: they wrap, uncapped, at the narrowest sidebar
    // (a 64-character one needs four lines there; the old three-line cap cut it at "different view of thi…").
    static let unreadableHeadline = "A saved session beside this dataset could not be read."
    static let doesNotFitHeadline = "The saved session describes a region this file does not have."
    static let differentViewHeadline = "The saved session was computed on a different view of this file."

    /// The title of the sidebar button that grants access to the sidecar — the one the warning's line points at.
    static let allowAccessTitle = "Allow Access…"

    /// The sidebar's line for a session saved on another view, `shown` under the headline and `full` on hover.
    /// With saving refused (`refusal` is `SessionGates.sidecarRewriteRefusal()`, about 350 characters whose
    /// remedy sits at the END and was cut off at three lines) the remedy comes first, in one line, and the
    /// refusal is the hover; without a refusal it is the two views. The owner's wording (card Q4 d, 2026-10-04).
    static func differentViewDetail(refusal: String?, saved: String, loaded: String) -> (shown: String, full: String) {
        guard let refusal else {
            let views = "Session: \(saved) · loaded: \(loaded)"
            return (views, views)
        }
        return ("Saving is off here. Reopen the dataset, or remove the saved result in Results.", refusal)
    }

    /// The line under "could not be read". A sandbox refusal — `SessionSidecarReadFailure.notPermitted`'s
    /// sentence, which names `allowAccessTitle` — shows the remedy alone (the button is right below) and the
    /// sentence on hover; any other failure keeps its own text, the only clue there is.
    static func unreadableDetail(reason: String) -> (shown: String, full: String) {
        guard offersAllowAccess(reason: reason) else { return (unreadableForAnotherReason, reason) }
        return ("Not granted access by macOS. Choose \(allowAccessTitle) below and pick that file.", reason)
    }

    /// Whether the way out is the sandbox grant: only when macOS refused the file (the reason names the button). A file that
    /// is damaged, from another version or held open by another copy of the app is not helped by picking it again, and the
    /// button was offered there too (seen on the 5.3.0 walk, with a second copy of the app holding the same dataset).
    static func offersAllowAccess(reason: String) -> Bool { reason.contains(allowAccessTitle) }

    /// The line for every failure that is not the sandbox's: what it can be, in words; the library's own detail, cut
    /// mid-word in the sidebar until 5.3.0, is the hover.
    static let unreadableForAnotherReason =
        "The file is damaged, written by another version, or open in another copy of the app. It is left untouched."

    /// The hover: the headline and the whole text. (It used to end "The Info tab carries the full
    /// explanation." — false: Info holds neither the refusal nor its remedy.)
    static func warningHelp(headline: String, detail: String) -> String {
        "\(headline)\n\n\(detail)"
    }

    /// The line above the sidecar's rows. `savedThisSession` is the sidecar
    /// seam's own `wroteThisSession`: this app wrote the file since the dataset
    /// was opened, so "Loaded ... from earlier analysis" would be wrong (drives
    /// 1 and 2B) — including after a reopen-continue-save. The file may still
    /// carry earlier analysis; the help says so.
    static func explainer(savedThisSession: Bool) -> (text: String, help: String) {
        if savedThisSession {
            return ("Saved with the dataset",
                    "A session file written beside this dataset in this session. "
                    + "It may also carry earlier analysis restored when the dataset was "
                    + "opened. It is restored the next time the dataset is opened.")
        }
        return ("Loaded with the dataset — from earlier analysis",
                "A session file saved beside this dataset. It carries "
                + "the calibration and results of earlier analysis, and was "
                + "restored when the dataset was opened — nothing here was "
                + "computed in this session.")
    }

    /// The Calibration row's title: a calibration the file holds but this view
    /// refused is not "loaded".
    static func calibrationRowTitle(refusedForThisView: Bool) -> String {
        refusedForThisView ? "Calibration — not used in this view" : "Calibration"
    }
}

/// A kept map's row, in the sidebar and in Results.
struct KeptMapWording: Equatable {
    let title: String
    let help: String
    /// `help`, where Results has to show it without a hover: the map is not in its room.
    let needsSaying: Bool

    /// `notUsed` is why this window could not take the map from the file (`UnsavedWork.notUsed`).
    init(_ map: KeptMap, loaded: LoadSpecification, notUsed: String? = nil) {
        if map.isOfAnotherView(than: loaded) {
            title = "\(map.kind.title), other view"
            help = "\(map.kind.title) of \(map.view?.provenanceSummary ?? "the whole file"). It is ready to work with when the dataset is opened "
                + "at that view."
            needsSaying = true
        } else if let notUsed {
            title = "\(map.kind.title), not used"
            help = "The session file keeps this \(map.kind.name), but \(notUsed)."
            needsSaying = true
        } else {
            needsSaying = false
            title = map.kind.title
            help = "\(map.kind.title) with every value and its run's settings. It is ready to work with when the dataset opens."
        }
    }
}

/// Removing a kept map asks first: a phase map can take hours to make again. The sidebar and Results share the question.
private struct KeptMapRemovalDialog: ViewModifier {
    @Environment(AppState.self) private var appState
    let kind: StoredWorkingMap.Kind
    @Binding var pending: StoredWorkingMap.Kind?

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Remove the \(kind.name) from the session file?",
            isPresented: Binding(get: { pending == kind }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove \(kind.title)", role: .destructive) {
                pending = nil
                PendingEdits.run { await appState.removeKeptMap(kind) }
            }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: {
            Text("Saved pictures of it stay in Results. Making it again takes another run.")
        }
    }
}

extension View {
    func keptMapRemovalDialog(_ kind: StoredWorkingMap.Kind, pending: Binding<StoredWorkingMap.Kind?>) -> some View {
        modifier(KeptMapRemovalDialog(kind: kind, pending: pending))
    }
}
