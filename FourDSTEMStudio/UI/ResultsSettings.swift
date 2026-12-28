import ShellControls
import ShellInspector
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

/// The Results workspace's inspector Settings tab: the saved-product chooser,
/// built on the inspector's row vocabulary (`UI/InspectorRows.swift`) because
/// a `.sidebar` List crushes `LabeledContent` onto one line.
struct ResultsSettings: View {
    @Environment(AppState.self) private var appState
    @State private var pendingResultRemoval: SessionResultDescriptor?
    @State private var pendingMapRemoval: StoredWorkingMap.Kind?

    var body: some View {
        let keptMaps = appState.sessionInventory.workingMaps
        if !keptMaps.isEmpty {
            InspectorSection("Maps to work with") {
                ForEach(keptMaps) { keptMapRow($0) }
            }
        }
        InspectorSection("Saved products") {
            if appState.sessionInventory.results.isEmpty {
                InspectorNote("\(keptMaps.isEmpty ? "Nothing saved yet" : "No picture saved yet"). Save to Session keeps the visible result "
                    + "with this dataset, available after reopening.")
                    .accessibilityIdentifier("results.nothingSaved")
            } else {
                ForEach(appState.sessionInventory.results) { result in
                    savedProductRow(result)
                }
            }
            if let controls = appState.selectedSavedControlRehydration {
                Text("Saved settings available")
                    .fontWeight(.medium)
                InspectorNote(controls.summary)
                InspectorNote("Choose Dataset → Apply Saved Controls to use these settings.")
            }
        }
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
        FigureExportSection()
    }

    /// A map the session file keeps with every value (#576), and its Remove in plain sight: the sidebar's is in a context menu.
    @ViewBuilder
    private func keptMapRow(_ map: KeptMap) -> some View {
        let kind = map.kind, text = KeptMapWording(map, loaded: appState.loadedView.specification, notUsed: appState.unsavedWork.notUsed[kind])
        Label(text.title, systemImage: "tablecells")
            .help(text.help)
            .accessibilityIdentifier("session.keptMap")
        if text.needsSaying { InspectorNote(text.help) }
        InspectorActionRow {
            InspectorAdaptiveButton("Remove", systemImage: "trash", help: "Remove the \(kind.name) from the session file", role: .destructive) {
                pendingMapRemoval = kind
            }
            .disabled(appState.isBusy || appState.gates.sidecarRewriteRefusal(removing: kind) != nil)
            .accessibilityLabel("Remove the \(kind.name)")
            .accessibilityIdentifier("session.keptMap.remove")
        }
        .keptMapRemovalDialog(kind, pending: $pendingMapRemoval)
    }

    /// The row's main tap target (select this saved result) is left as a
    /// native `Button` — its label is a multi-line composite (name, icon,
    /// dimensions, sampling caption), not a plain string, so the simple-
    /// string row API would drop that structure.
    @ViewBuilder
    private func savedProductRow(_ result: SessionResultDescriptor) -> some View {
        let isCurrent = result.id == appState.sessionInventory.currentResultID
        Button {
            PendingEdits.run { await appState.selectSavedSessionResult(result) }
        } label: {
            LabeledContent {
                if isCurrent {
                    Image(systemName: "eye.fill")
                        .foregroundStyle(Color.accentColor)
                }
            } label: {
                Label(result.displayName, systemImage: result.storage == .rgba8 ? "paintpalette" : "map")
                    .fontWeight(isCurrent ? .semibold : .regular)
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                Text("\(result.width) × \(result.height) · \(result.valueUnits)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let sampling = SessionResultPresentation.sampling(
                    row: result.pixelSizeRow, column: result.pixelSizeColumn,
                    units: result.pixelUnits
                ) {
                    Text(sampling)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(RoomAccessibilityText.shownValue(isCurrent: isCurrent))
        .accessibilityHint("Displays this saved result")
        .accessibilityIdentifier("session.savedResult")

        // Two regular-size, labelled buttons (they were bare 11-pt "A" and "B"). The two fit one row at the column minimum
        // (adaptive: the symbol alone, then stacked, before any truncation); Remove keeps its own row below.
        InspectorActionRow {
            InspectorAdaptiveButton("Set as A", systemImage: "a.square", help: "Load into comparison A") {
                PendingEdits.run { await appState.loadSavedSessionResult(result, into: .a) }
            }
            .accessibilityLabel("Set \(result.displayName) as comparison A")
            .accessibilityIdentifier("session.compareA")
            InspectorAdaptiveButton("Set as B", systemImage: "b.square", help: "Load into comparison B") {
                PendingEdits.run { await appState.loadSavedSessionResult(result, into: .b) }
            }
            .accessibilityLabel("Set \(result.displayName) as comparison B")
            .accessibilityIdentifier("session.compareB")
        }

        // Its own row: alongside the Set as buttons, "Remove" truncated to "Remo…" in the
        // 250pt capture (2026-09-03) — three controls do not fit one row at the column minimum.
        InspectorActionRow {
            InspectorAdaptiveButton("Remove", systemImage: "trash", help: "Remove saved result",
                                     role: .destructive) {
                pendingResultRemoval = result
            }
            // C4(a): removal rebuilds the sidecar too — same gate as the saves, asked for this removal (review a5:
            // removing the last result saved on another view stays possible, it is the remedy).
            .disabled(appState.isBusy || !appState.gates.mayRemoveFromSidecar(kind: result.kind))
            .accessibilityLabel("Remove \(result.displayName)")
        }
    }
}
