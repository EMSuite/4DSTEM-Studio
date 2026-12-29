import ShellControls
import ShellInspector
import ShellLayout
import SwiftUI
import ShellMetal
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

/// The UI inspector: the window's right column, in two tabs.
///
/// **Settings** is every control the selected workspace owns, preceded by the
/// one readiness surface in the app — what still has to happen before the
/// selected task may run, and, when it may, what its numbers will and will
/// not mean. **Info** is what the dataset and the displayed product actually
/// *are*: the descriptive halves of the old `DatasetInspector` and
/// `ProductInspector`, merged.
///
/// **Why they merged.** The old pair was chosen by which pane held the focus
/// ring, so the dataset's dimensions and the product's units were never on
/// screen together and the user had to click a pane to change what the
/// inspector described. UI has no pane focus model: the dataset sections are
/// always shown, and the product sections join them whenever a product is
/// displayed. (That routing model and its types were deleted 2026-09-04;
/// `git show d5786e2^:mac4DSTEM/UI/InspectorPanels.swift` has the old pair.)
///
/// **Restyle (ADR 034, owner 2026-09-21).** Both tabs used to be a boxed
/// `.grouped` `Form`; each is now a `ScrollView` over a flat `VStack` of
/// `InspectorSection`s (`UI/InspectorRows.swift`) — "Lightroom adjustment
/// panel meets Xcode utility pane". This is placement/presentation only: no
/// string, `.help`, accessibility identifier, binding, default or
/// computation moved (Gate D: not applicable — no scientific number moves).
struct WorkspaceInspector: View {
    @Environment(AppState.self) private var appState

    /// The tab's storage key is the shell's (`ShellStorageKeys.inspectorTab`). The first generation was `ui2.inspectorTab`, a
    /// relic of the UI rebuild's working name; `migrateLegacyTab` carries a saved choice over once so nobody's inspector resets
    /// to Settings. App-side: macTEM never had the legacy key.
    static let tabKey = ShellStorageKeys.inspectorTab
    static let legacyTabKey = "ui2.inspectorTab"

    init() {
        Self.migrateLegacyTab()
    }

    /// Copies the legacy key's value to `tabKey` when the new key has none,
    /// then drops the legacy key. Idempotent; a value under the new key wins.
    static func migrateLegacyTab(in defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: tabKey) == nil,
              let legacy = defaults.string(forKey: legacyTabKey) else { return }
        defaults.set(legacy, forKey: tabKey)
        defaults.removeObject(forKey: legacyTabKey)
    }

    var body: some View {
        WorkspaceInspectorFrame(
            navigation: appState.navigation.panels,
            infoHelp: "Info — what the dataset and the product are",
            settings: { InspectorSettingsTab() },
            info: { InspectorInfoTab() })
    }
}

// MARK: - Settings tab

/// Readiness first, then the selected workspace's own controls.
private struct InspectorSettingsTab: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if appState.hasDataset {
            InspectorScrollColumn(lead: {
                RequirementsSection()
                GuidanceSection()
            }, content: {
                WorkspaceSettings()
                DatasetActionSections()
            })
            // The Settings tab's own base scope — everything here that isn't
            // one workspace room's own controls (Requirements, Interpretation,
            // the Dataset actions). A room below overrides this to its own,
            // more specific scope. Display moved into each pane's own header
            // popover and "Computed this session" moved to the Info tab
            // (owner decisions — see `DisplaySettingsSections`'s deletion
            // note and `SessionProductsSections` below).
            .environment(\.inspectorScope, "settings")
        } else if appState.isSpectrumOnly {
            // A spectrum-only window (v5.0 WP2): the room's step, or one line, never "No dataset loaded".
            SpectrumOnlySettingsTab()
        } else {
            ContentUnavailableView(
                "No dataset loaded",
                systemImage: "square.stack.3d.up.slash",
                description: Text("Open a 4D-STEM dataset; the controls for each step appear here.")
            )
        }
    }
}

/// **Ownership.** Readiness lives here and only here — the rows come from
/// `ProductWorkflow.prerequisiteItems(for:)` by way of
/// `AppState.unmetRequirements`, which is the same list that disables the
/// primary action, so the checklist can never disagree with the gate.
private struct RequirementsSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let unmet = appState.unmetRequirements
        if !unmet.isEmpty {
            InspectorSection("Requirements") {
                ForEach(unmet) { item in
                    // The row's identity is a colour-coded status icon, not
                    // a caption — the same idiom the sidebar's task rows
                    // use, so it stays outside `InspectorRow`'s fixed label
                    // column rather than losing its colour to it.
                    VStack(alignment: .leading, spacing: 2) {
                        InspectorWarning(item.title, systemImage: "exclamationmark.circle.fill",
                                         font: .subheadline)
                        // A `taskPanel` resolution is a pointer, not a
                        // destination: it names the control in this task's
                        // own settings, so it carries no action row.
                        if case .taskPanel(let hint) = item.resolution {
                            InspectorNote(hint)
                                .accessibilityIdentifier("workspace.prerequisite.\(item.id).hint")
                        }
                        InspectorActionRow { action(for: item) }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("workspace.prerequisite.\(item.id)")
                }
            }
            .accessibilityIdentifier("workspace.prerequisites")
        }
    }

    @ViewBuilder
    private func action(for item: TaskPrerequisite) -> some View {
        switch item.resolution {
        case .prepare:
            InspectorAdaptiveButton("Open Prepare", systemImage: "wrench.and.screwdriver") {
                appState.selectWorkspace(.prepare)
            }
            .accessibilityIdentifier("workspace.prerequisite.\(item.id).action")
        case .task(let mode):
            InspectorAdaptiveButton("Open \(mode.productTitle)", systemImage: "arrow.right.circle") {
                appState.changeMode(mode)
            }
            .accessibilityIdentifier("workspace.prerequisite.\(item.id).action")
        case .taskPanel:
            EmptyView()
        }
    }
}

/// Non-blocking scientific context: the task may run, and this is what its
/// numbers will and will not mean. Shown only once every requirement is met —
/// while something is missing, the missing thing is the message.
private struct GuidanceSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let guidance = appState.taskGuidance
        if appState.unmetRequirements.isEmpty, !guidance.isEmpty {
            InspectorSection("Interpretation") {
                Label("Ready · limited interpretation", systemImage: "checkmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                ForEach(guidance, id: \.self) { item in
                    InspectorNote(item)
                }
                InspectorActionRow {
                    InspectorAdaptiveButton("Improve in Prepare", systemImage: "wrench.and.screwdriver") {
                        appState.selectWorkspace(.prepare)
                    }
                    .accessibilityIdentifier("workspace.guidance.improve")
                }
            }
            .accessibilityIdentifier("workspace.guidance")
        }
    }
}

// MARK: - Info tab

/// What the dataset and the displayed product actually are.
private struct InspectorInfoTab: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if let descriptor = appState.descriptor {
            InspectorScrollColumn {
                    DatasetInfoSections(descriptor: descriptor)
                    ProductInfoSections()
                    // Moved here from the Settings tab ("Computed this
                    // session" decision): what has been computed and can be
                    // shown again belongs with what the dataset and the
                    // displayed product ARE, not with a room's controls, and
                    // it now shows once per session rather than once per room.
                    SessionProductsSections()
                    InspectorDiagnosticsSections()
            }
            // Scoped distinctly from the Settings tab's own "settings" (and
            // its per-room children), so e.g. this tab's "Dataset" section
            // and the Settings tab's own "Dataset" actions section — two
            // different facts that happen to share a title — remember their
            // expansion separately.
            .environment(\.inspectorScope, "info")
        } else if let metadata = appState.spectroscopy.metadata {
            InspectorScrollColumn {
                SpectrumImageInfoSection(metadata: metadata)
            }
            .environment(\.inspectorScope, "info")
        } else {
            ContentUnavailableView(
                "No dataset loaded",
                systemImage: "square.stack.3d.up.slash"
            )
        }
    }
}

// MARK: Info — the dataset

struct DatasetInfoSections: View {
    @Environment(AppState.self) private var appState
    let descriptor: DatasetDescriptor

    var body: some View {
        datasetSection
        dimensionsSection
        DatasetPreviewSection()
        loadedViewSection
        // Its own view: it alone reads the scan position, so a scrub
        // invalidates this child and not the parent body (see the struct).
        CurrentScanPositionSection()
        apertureSection
    }

    @ViewBuilder
    private var datasetSection: some View {
        InspectorSection("Dataset") {
            InspectorValueRow("File", descriptor.fileName)
            InspectorValueRow("Path", descriptor.datasetPath, mono: true)
            InspectorValueRow("Shape", descriptor.shapeString, mono: true)
            InspectorValueRow("dtype", descriptor.dtypeDescription, mono: true)
            InspectorValueRow(
                "Chunks",
                descriptor.chunkShape.map { $0.isEmpty ? "size not stated" : $0.map(String.init).joined(separator: " x ") } ?? "contiguous",
                mono: true
            )
            InspectorValueRow("Size as float32", displayByteString(descriptor.byteCountAsFloat32))
            if let note = descriptor.openingNote {
                InspectorNote(note)
                    .accessibilityIdentifier("dataset.openingNote")
            }
        }
    }

    @ViewBuilder
    private var dimensionsSection: some View {
        InspectorSection("Dimensions") {
            // Columns × rows, the order the image is drawn in and the one
            // every other surface prints. The file's own axis order is
            // [Ry, Rx, Qy, Qx], so `rx`/`qx` ARE the columns; py4DSTEM names
            // the other axis qx, which is why anything printing py4DSTEM's
            // convention says so (`RealSpacePane`).
            InspectorValueRow("Scan (Rx × Ry)", "\(descriptor.rx) × \(descriptor.ry)")
            InspectorValueRow("Detector (Qx × Qy)", "\(descriptor.qx) × \(descriptor.qy)")
            if let acceleratingVoltage = appState.calibrationSession.acceleratingVoltage {
                InspectorValueRow("Accel. voltage", String(format: "%.0f kV", locale: .autoupdatingCurrent, acceleratingVoltage))
            }
        }
    }

    /// WHAT IS ACTUALLY LOADED, and what that cost the calibration: a cropped
    /// or binned cube is a DIFFERENT MEASUREMENT. Absent at full extent,
    /// deliberately — the section's presence is itself the signal that
    /// something was reduced.
    @ViewBuilder
    private var loadedViewSection: some View {
        if !appState.loadedView.isFullExtent {
            InspectorSection("Loaded view") {
                if let summary = appState.loadedView.summary {
                    Text(summary)
                        .accessibilityIdentifier("inspector.loadedViewSummary")
                }
                if let notice = appState.loadedView.binningNotice {
                    // The intensity consequence, said plainly: binning SUMS,
                    // so every absolute-intensity threshold moves with the
                    // factor.
                    InspectorNote(notice)
                        .accessibilityIdentifier("inspector.binningNotice")
                }
                InspectorValueRow("Source shape", appState.loadedView.sourceShapeString, mono: true)
                InspectorValueRow("Loaded shape", descriptor.shapeString, mono: true)
                InspectorValueRow("Size as float32", displayByteString(descriptor.byteCountAsFloat32))
            }
        }
    }

    @ViewBuilder
    private var apertureSection: some View {
        InspectorSection("Aperture (detector px)") {
            InspectorValueRow("Center x", String(format: "%.1f", locale: .autoupdatingCurrent, appState.aperture.centerX))
            InspectorValueRow("Center y", String(format: "%.1f", locale: .autoupdatingCurrent, appState.aperture.centerY))
            InspectorValueRow("Inner r", String(format: "%.1f", locale: .autoupdatingCurrent, appState.aperture.inner))
            InspectorValueRow("Outer r", String(format: "%.1f", locale: .autoupdatingCurrent, appState.aperture.outer))
        }
    }
}

/// The sampled preview an open leaves. A view of its own because its three images are normalised when its body runs: here that is once
/// per preview, not on every tick of an aperture drag (#304).
private struct DatasetPreviewSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if let preview = appState.datasetSession.preview {
            InspectorSection("Preview") {
                // INVARIANT I4: a sampled preview is not a result. The
                // summary states the stride and is drawn FIRST, above the
                // images, so nothing here can be read as a virtual image.
                InspectorNote(preview.summary)
                    .accessibilityIdentifier("preview.summary")
                previewImage(
                    "Real space", pixels: preview.realSpace.normalized(),
                    width: preview.realSpace.width,
                    height: preview.realSpace.height, colormap: .gray
                )
                previewImage(
                    "Mean pattern", pixels: preview.meanDP.normalized(useLog: true),
                    width: preview.meanDP.qx, height: preview.meanDP.qy,
                    colormap: .viridis
                )
                previewImage(
                    "Max pattern", pixels: preview.maxDP.normalized(useLog: true),
                    width: preview.maxDP.qx, height: preview.maxDP.qy,
                    colormap: .viridis
                )
                if preview.isSampled {
                    InspectorNote("Not a result — cannot be exported or saved.")
                }
            }
        }
    }

    /// One preview thumbnail. LETTERBOXED: `MetalImageView` maps the image to
    /// normalized view UVs, so a height-only frame stretches it to the
    /// column's full width — a 128x128 mean pattern drawn 2.5x wider than
    /// tall renders every Bragg disk as a horizontal ellipse, in the app that
    /// has an ellipse-calibration feature for measuring exactly that.
    @ViewBuilder
    private func previewImage(
        _ label: String, pixels: [Float], width: Int, height: Int,
        colormap: ColormapKind
    ) -> some View {
        Text(label).font(.caption2).foregroundStyle(.secondary)
        MetalImageView(
            pixels: pixels, width: width, height: height,
            // `datasetSession.preview` is written exactly once per open, so the
            // dataset epoch IS this image's version — it changes precisely
            // when the preview does, including a same-shape swap.
            contentVersion: appState.datasetSession.epoch,
            colormap: colormap
        )
        .aspectRatio(
            CGFloat(width) / CGFloat(max(height, 1)), contentMode: .fit
        )
        .thumbnailCapped()
        .clipShape(.rect(cornerRadius: 4))
        .accessibilityIdentifier("preview.\(label.replacingOccurrences(of: " ", with: ""))")
    }
}

/// The one part of the Info tab that depends on the scan position: the
/// position itself and the min/max of the pattern on screen, which is the
/// pattern AT that position in Point mode. Kept out of `DatasetInfoSections`'
/// body on purpose. A body reads every `@Observable` property it touches, so
/// the parent re-evaluated on every scrub tick even though only these rows
/// change. Here the scrub invalidates this child alone; the rows drawn are
/// unchanged.
private struct CurrentScanPositionSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        InspectorSection("Current scan position") {
            InspectorValueRow("x (Rx)", "\(appState.selectedScan.x)")
            InspectorValueRow("y (Ry)", "\(appState.selectedScan.y)")
            // The statistics are of the pattern ON SCREEN, which in Mean, Max
            // or ROI mode is not this position's pattern; the row says which
            // (UI review finding b — the only other flag was the pane
            // header, one tab away).
            if let (lowerBound, upperBound) = appState.patternMinMax {
                let noun = PatternSourceLabel.noun(
                    mode: appState.patternDisplayMode,
                    roiSummed: appState.realSpaceShape != .point
                        && appState.resultPresentation.virtualDiffractionPattern != nil)
                InspectorValueRow("\(noun) min", String(format: "%.3g", locale: .autoupdatingCurrent, lowerBound))
                InspectorValueRow("\(noun) max", String(format: "%.3g", locale: .autoupdatingCurrent, upperBound))
            }
        }
    }
}

/// Moved into each image pane's own header popover ("Pane header popover"
/// decision): the real-space histogram + gamma now live in the
/// result pane's popover, the diffraction histogram + gamma in the
/// diffraction pane's, both built from this kit
/// (`InspectorRow`/`AdjustmentSlider`/`InspectorNote`) — see
/// `PaneOverlays.swift`'s `ColormapChip.popoverContent`. This section, its
/// `@SceneStorage`, and its `subHeader` helper are deleted rather than kept
/// dead; the `Binding<Float>.asDouble` bridge moved with the sliders that use
/// it, to `PaneOverlays.swift`.
private struct DatasetActionSections: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if !appState.loadedView.isFullExtent || appState.residency.isResident
            || appState.residency.reason != nil || sessionViewDiffers {
            InspectorSection("Dataset") {
                if !appState.loadedView.isFullExtent {
                    InspectorActionRow {
                        InspectorAdaptiveButton(
                            "Reopen at Full Extent", systemImage: "arrow.up.left.and.arrow.down.right"
                        ) {
                            PendingEdits.run { await appState.reopenAtFullExtent() }
                        }
                        .disabled(appState.isBusy || appState.datasetSession.isLoading || appState.replayRun.isRunning)
                        .accessibilityIdentifier("inspector.promoteToFullExtent")
                    }
                    // The price of the button it sits under. C4(c) emptied Info
                    // of actions but left this sentence and a SECOND
                    // PromoteRunCaption behind there, describing a control no
                    // longer on that tab (`docs/open-items.md`).
                    // Moved here rather than the button moved back: the
                    // configurator prices the same cube through
                    // `displayByteString`, UI's only byte formatter, so the two
                    // surfaces a user compares cannot render it differently.
                    if let source = appState.datasetSession.loadView?.source {
                        InspectorNote(
                            "Reloads the whole cube — "
                            + displayByteString(source.byteCountAsFloat32)
                            + " as float32. Analyses re-run against the full dataset."
                        )
                    }
                    PromoteRunCaption(record: appState.replay.record, frame: appState.replay.parameterFrame)
                }
                if sessionViewDiffers {
                    InspectorActionRow {
                        InspectorAdaptiveButton(
                            "Reopen Without This Session", systemImage: "arrow.counterclockwise.circle",
                            help: "Reopen without restoring the saved session; its file stays on disk."
                        ) {
                            appState.reopenIgnoringSessionSidecar()
                        }
                        .disabled(appState.isBusy)
                        .accessibilityIdentifier("inspector.reopenWithoutSession")
                    }
                }
                // Held or streamed, and why (#314): the open's decision in one sentence.
                if let reason = appState.residency.reason {
                    InspectorNote(reason)
                        .accessibilityIdentifier("inspector.residencyReason")
                }
                if appState.residency.isResident {
                    InspectorActionRow {
                        InspectorAdaptiveButton("Release cube", systemImage: "memorychip") {
                            PendingEdits.run { await appState.releaseResidentCube() }
                        }
                        .disabled(appState.isBusy)
                        .accessibilityIdentifier("performance.releaseCube")
                    }
                }
            }
        }
    }

    private var sessionViewDiffers: Bool {
        appState.sessionLoadSpecification.map { $0 != appState.loadedView.specification } ?? false
    }
}

// MARK: Info — the displayed product

/// What the displayed product IS — units, frame, sampling, validity, quality
/// fields, overlays, provenance. Present whenever a product is displayed;
/// there is no focus pane to choose it.
struct ProductInfoSections: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if let product = appState.displayedProduct {
            InspectorSection("Product") {
                InspectorValueRow("Name", product.displayName)
                InspectorValueRow("Kind", product.kind.replacingOccurrences(of: "_", with: " "))
                InspectorValueRow("Origin", product.origin == .computed
                                ? "Computed this session" : "Restored from the session file")
                InspectorValueRow("Size", "\(product.width) × \(product.height) px", mono: true)
                InspectorValueRow("Frame", Self.frameLabel(product.domain))
                InspectorValueRow("Values", product.valueUnits)
                InspectorValueRow("Status", appState.displayedResultOutOfDate == nil ? Self.statusLabel(product.quantitativeStatus) : AppState.outOfDateWords)
                if let note = appState.displayedStatusNote { InspectorNote(note) }
                // One wording authority for sampling, shared with the
                // saved-result rows: a product's pixel size reads the same
                // everywhere it appears.
                InspectorValueRow(
                    "Sampling",
                    SessionResultPresentation.sampling(
                        row: product.sampling.row, column: product.sampling.column,
                        units: product.sampling.units
                    ) ?? "not calibrated",
                    mono: true
                )
                InspectorValueRow("Valid", Self.validityLabel(product))
            }
            .accessibilityIdentifier("inspector.product")

            if !product.qualityFields.isEmpty {
                InspectorSection("Quality fields") {
                    ForEach(product.qualityFields, id: \.name) { field in
                        InspectorValueRow(field.name, field.units, mono: true)
                    }
                }
            }

            if !product.overlays.isEmpty {
                InspectorSection("Overlays") {
                    ForEach(product.overlays, id: \.kind) { overlay in
                        InspectorValueRow(
                            overlay.kind.replacingOccurrences(of: "_", with: " "),
                            overlay.provenance
                        )
                    }
                }
            }

            InspectorSection("Provenance") {
                ForEach(product.provenance.keys.sorted(), id: \.self) { key in
                    InspectorValueRow(ProvenanceKeyLabel.text(key), product.provenance[key] ?? "", mono: true)
                        .help(key)
                }
            }
        }
    }

    static func frameLabel(_ domain: ProductDomain) -> String {
        switch domain {
        case .scan: "Scan (real space)"
        case .detector: "Detector (diffraction)"
        case .reconstruction: "Reconstruction"
        }
    }

    static func statusLabel(_ status: ProductQuantitativeStatus) -> String {
        switch status {
        case .quantitative: "Quantitative"
        case .relative: "Relative units"
        case .exploratory: "Exploratory"
        case .categorical: "Categorical"
        }
    }

    /// "N of M positions" — the validity mask is the product's own statement
    /// of where it has a value; an all-valid product says so in one word.
    static func validityLabel(_ product: DisplayedProduct) -> String {
        let total = product.validityMask.count
        let valid = product.validityMask.reduce(0) { $0 + ($1 ? 1 : 0) }
        guard total > 0 else { return "no positions" }
        if valid == total { return "all \(CalibrationUnitConversion.displayCount(total)) positions" }
        return String(format: "%@ of %@ positions (%.0f%%)", locale: .autoupdatingCurrent, CalibrationUnitConversion.displayCount(valid), CalibrationUnitConversion.displayCount(total),
                      Double(valid) / Double(total) * 100)
    }
}

// MARK: Info — products computed and saved

/// The in-memory products only. The sidecar's own contents — its filename,
/// Calibration, BraggVectors, the saved results and the actions on them —
/// moved to the LEFT sidebar's `Session` section, so that after loading a
/// dataset the user sees on the left what came with it. What stays
/// on this side is Info: the two sections that explain a sidecar the app
/// could not read or could not fit, and the way out of each.
private struct SessionProductsSections: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        // A row says what is in memory AND where it came from: a value restored
        // from a file or the session sidecar is not something this session
        // computed (S12; the title used to claim it was).
        InspectorSection("In memory") {
            let calibration = appState.calibrationSession.calibration
            product("Origin calibration", done: SessionProductOrigin.hasOrigin(calibration),
                    detail: SessionProductOrigin.originCalibration(calibration.originProvenance))
            product("R–Q rotation", done: calibration.hasRotation,
                    detail: calibration.hasRotation
                        ? SessionProductOrigin.rotation(appState.calibrationSession.provenance.rotation) : nil)
            let disksState = ProductWorkflow.productState(
                for: .disks, hasProduct: appState.resultPresentation.braggVectors != nil,
                recordedStep: appState.recordedReplayStep(for: .disks),
                currentSignature: appState.currentReplaySignature(for: .disks))
            product(
                "Bragg disks",
                state: disksState,
                detail: disksState.staleReason != nil
                    ? "settings changed · rerun"
                    : SessionProductOrigin.braggDisks(
                        peakCount: appState.resultPresentation.braggPeakCount,
                        computedThisSession: appState.completedDiskSummary != nil)
            )
            // Clickable when retained: these are held in memory
            // simultaneously, so bringing one back needs no recompute. Their
            // state is the sidebar's rule: a map computed from disks whose
            // settings have since changed says so, instead of staying green.
            showableProduct(.strain, mode: .strain, done: appState.strain.map != nil)
            showableProduct(.orientation, mode: .acom, done: appState.acomSession.hasOrientationMap)
        }
    }

    /// A computed product that can be put back in the viewer on click.
    @ViewBuilder
    private func showableProduct(
        _ kind: AppState.ComputedProduct, mode: AnalysisMode, done: Bool
    ) -> some View {
        let state = ProductWorkflow.productState(
            for: mode, hasProduct: done,
            recordedStep: appState.recordedReplayStep(for: mode),
            currentSignature: appState.currentReplaySignature(for: mode))
        if done {
            Button {
                appState.showComputedProduct(kind)
            } label: {
                product(kind.displayName, state: state,
                        detail: state.staleReason != nil ? "earlier settings · show" : "show")
            }
            .buttonStyle(.plain)
            .help(state.staleReason ?? "Display this result again — it is still in memory, nothing is recomputed")
            .accessibilityIdentifier("computed.\(kind.rawValue)")
        } else {
            product(kind.displayName, done: false)
        }
    }

    private func product(_ name: String, done: Bool, detail: String? = nil) -> some View {
        product(name, state: done ? .current : .none, detail: detail)
    }

    /// Same glyphs and colours as the sidebar's task rows, for the same
    /// three states — one verdict on both surfaces — on the kit's status
    /// row: colour on the glyph, the name in the primary label colour.
    private func product(_ name: String, state: TaskProductState, detail: String? = nil) -> some View {
        let glyph: (String, Color) = switch state {
        case .none: ("circle", .secondary)
        case .current: ("checkmark.circle.fill", .green)
        case .stale: ("clock.arrow.circlepath", .orange)
        }
        return InspectorStatusRow(title: name, systemImage: glyph.0, tint: glyph.1, status: detail ?? "")
            .help(state.staleReason ?? "")
    }
}

// MARK: Info — diagnostics

/// Promote run, calibration not carried into the view, the rotation curve,
/// and the session-vs-view warnings.
///
/// **Performance moved out** (ADR 034): the live numbers this
/// section used to print (`PerformanceRows` — status, elapsed, throughput,
/// ETA, memory, GPU) split two ways. Memory now lives in the status strip's
/// glance slot. Status, elapsed, throughput, ETA and engine now live in the
/// bottom pane's Run tab, which has a timer of its own. Either way, the Info
/// tab is durable description, not a second ticking readout.
private struct InspectorDiagnosticsSections: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        promoteRunSection
        invalidatedCalibrationSection
        rotationDiagnosticsSection
        sessionProvenanceSection
        sidecarUnreadableSection
        sidecarDoesNotFitSection
    }

    /// Live progress while the recipe replays, and the morning summary
    /// afterwards. Outside the reduced-view condition on purpose: a finished
    /// promote IS full extent, and the summary is exactly what the user reads
    /// then.
    @ViewBuilder
    private var promoteRunSection: some View {
        if appState.replayRun.phase != .idle {
            InspectorSection("Promote run") {
                if let headline = appState.replayRun.summaryHeadline {
                    Text(headline)
                        .font(.callout.weight(.medium))
                        .accessibilityIdentifier("inspector.promoteRunHeadline")
                }
                if let halt = appState.replayRun.haltReason {
                    InspectorWarning("Halted — \(halt)", systemImage: "xmark.octagon.fill", tint: .red)
                        .accessibilityIdentifier("inspector.promoteRunHalt")
                }
                if let note = appState.replayRun.frameNote {
                    InspectorNote(note)
                        .accessibilityIdentifier("inspector.promoteRunFrameNote")
                }
                // A long step title beside a short status glyph is the
                // opposite proportion from a settings row's short caption
                // and wide control, so this stays `LabeledContent` rather
                // than truncating the title into `InspectorRow`'s
                // fixed-width label column.
                ForEach(appState.replayRun.steps) { step in
                    LabeledContent("\(step.index + 1). \(step.title)") {
                        Text(Self.symbol(for: step.outcome))
                    }
                    .font(.subheadline)
                    if let detail = Self.detail(for: step.outcome) {
                        InspectorNote(detail)
                    }
                }
            }
        }
    }

    /// Calibration values that could NOT be carried into this view. Shown
    /// separately from the loaded-view summary because these are refusals,
    /// not descriptions: something the file provided is now absent, and the
    /// reason is the actionable part.
    @ViewBuilder
    private var invalidatedCalibrationSection: some View {
        if !appState.loadedView.invalidatedCalibration.isEmpty {
            InspectorSection("Not carried into this view") {
                ForEach(appState.loadedView.invalidatedCalibration) { item in
                    Text(item.field.rawValue)
                        .font(.callout.weight(.medium))
                    InspectorNote(item.reason)
                }
            }
            .accessibilityIdentifier("inspector.invalidatedCalibration")
        }
    }

    @ViewBuilder
    private var rotationDiagnosticsSection: some View {
        if let rotation = appState.lastRotationResult {
            InspectorSection("Rotation diagnostics") {
                RotationCurveView(result: rotation)
                // A refused fit still draws its curves — the marker is then
                // the minimum the fit FOUND, not a value that was written
                // (the caption used to say the opposite). The refusal
                // sentence lives here in full; the status bar carries one
                // line and points at this section.
                if let refusal = rotation.refusalMessage {
                    InspectorWarning(refusal)
                    InspectorNote("Mean |curl| vs angle — solid: as-is, dashed: transposed. The marker is the minimum the fit found; it was not written.")
                } else {
                    InspectorNote("Mean |curl| vs angle — solid: as-is, dashed: transposed. The marker is the chosen minimum.")
                }
            }
        }
    }

    /// PROVENANCE. A result restored from a session was computed under some
    /// view; if the app is now showing a different one, the numbers on screen
    /// and the numbers in the sidecar are about different data.
    @ViewBuilder
    private var sessionProvenanceSection: some View {
        if let recorded = appState.sessionLoadSpecification,
           recorded != appState.loadedView.specification {
            InspectorSection("Session provenance") {
                Text("The saved session was computed on a different view of this file.")
                    .font(.callout)
                InspectorValueRow("Session view", recorded.provenanceSummary ?? "whole file")
                InspectorValueRow("Loaded view",
                                appState.loadedView.specification.provenanceSummary ?? "whole file")
                InspectorNote("Restored results describe the session's view, not the one loaded now.")
            }
            .accessibilityIdentifier("inspector.sessionProvenanceMismatch")
        }
    }

    /// A SIDECAR THAT IS THERE AND UNREADABLE. Distinct from the mismatch
    /// above, and it has to be: that one compares two KNOWN views, while this
    /// is the case where the recorded view is unknown because the file could
    /// not be opened. The dataset then loaded at full extent, which looks
    /// exactly like a dataset that never had a session.
    @ViewBuilder
    private var sidecarUnreadableSection: some View {
        if let reason = appState.sessionSidecar.unreadableReason {
            InspectorSection("Session file") {
                Text("A saved session sits beside this dataset and could not be read.")
                    .font(.callout)
                InspectorNote(reason)
                InspectorNote("The whole file is loaded. If that session recorded a crop, what is on screen is a different extent from what it saved.")
            }
            .accessibilityIdentifier("inspector.sessionSidecarUnreadable")
        }
    }

    /// A RECORDED VIEW THIS FILE DOES NOT HAVE. The sibling failure — the
    /// sidecar was READ, and the region it records does not fit the file.
    /// While either failure stands, sidecar rewrites are refused.
    @ViewBuilder
    private var sidecarDoesNotFitSection: some View {
        if appState.sessionSidecar.unreadableReason == nil,
           let failure = appState.gates.sidecarRestoreFailure,
           failure.kind == .doesNotFit {
            InspectorSection("Session file") {
                Text("The saved session beside this dataset describes a region this file does not have.")
                    .font(.callout)
                InspectorNote(failure.message)
                InspectorNote("The whole file is loaded, and session saves are disabled so the session file's recorded view and results are not relabelled.")
            }
            .accessibilityIdentifier("inspector.sessionSidecarDoesNotFit")
        }
    }

    // MARK: Promote run rendering

    private static func symbol(for outcome: ReplayRun.Outcome) -> String {
        switch outcome {
        case .notReached: "· not reached"
        case .running: "… running"
        case .succeeded: "✓"
        case .failed: "✕ failed"
        case .cancelled: "⊘ cancelled"
        case .refused: "— refused"
        }
    }

    private static func detail(for outcome: ReplayRun.Outcome) -> String? {
        switch outcome {
        case .notReached, .running, .cancelled:
            nil
        case .succeeded(let detail, let seconds):
            seconds >= 1
                ? "\(detail)  (\(Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))))"
                : detail
        case .failed(let reason), .refused(let reason):
            reason
        }
    }
}

// MARK: - Supporting views

/// The promote button's replay price tag. Its own view so the plan is
/// re-derived only when the recipe or its frame changes, and so the caption
/// and the executor read the SAME pure plan: a promise the run is already
/// known to break is stated as the halt it will be, before the click.
struct PromoteRunCaption: View {
    let record: SessionReplayRecord
    let frame: ReplayParameterFrame?

    /// The caption's sentence. It says nothing about keeping the Mac awake:
    /// that happens only when Settings › General's keep-awake is on, and it is
    /// off by default, so the old clause was false before the click on a
    /// default install (polish lane F, P6d-1).
    static func replaySentence(count: Int, titles: String) -> String {
        "Then replays this session's \(count) recorded "
            + (count == 1 ? "analysis" : "analyses")
            + " in order (\(titles)). A step that fails halts the run."
    }

    var body: some View {
        if !record.steps.isEmpty {
            let planned = ReplayPlanner.plan(record, frame: frame ?? .unknown)
            let titles = planned.map(\.title).joined(separator: ", ")
            let count = planned.count
            Text(Self.replaySentence(count: count, titles: titles))
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("inspector.promoteReplayCaption")
            // A re-referenced replay is never a silent substitution: the
            // numbers the entry points will receive are exact re-expressions
            // of the rehearsal's, and the caption says so BEFORE the click —
            // shown only when a step actually carries detector numbers (DPC
            // about fitted origins carries none).
            if let note = frame?.reReferenceDescription,
               planned.contains(where: {
                   if case .success(let plan) = $0.result {
                       plan.usesDetectorFrameParameters
                   } else { false }
               }) {
                Text("Recipe \(note) — the exact inverse of the load-time re-reference.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("inspector.promoteReplayReReference")
            }
            if let firstRefused = planned.firstIndex(where: {
                if case .failure = $0.result { true } else { false }
            }), case .failure(let refusal) = planned[firstRefused].result {
                InspectorWarning(firstRefused == 0
                     ? "This recipe cannot replay here — \(planned[0].title): \(refusal.reason). The button reopens at full extent and re-runs the current analysis instead."
                     : "The run will halt at step \(firstRefused + 1) (\(planned[firstRefused].title)): \(refusal.reason)")
                    .accessibilityIdentifier("inspector.promoteReplayRefusal")
            }
        }
    }
}

/// Line plot of the rotation-calibration objective curves — a flat or
/// multi-minimum curve is an untrustworthy calibration, and this is where it
/// becomes visible. Scientific drawing, so it sets its own height.
private struct RotationCurveView: View {
    let result: RotationCalibration.Result

    var body: some View {
        Canvas { context, size in
            let all = result.objectiveCurve + result.objectiveCurveTransposed
            guard let lo = all.min(), let hi = all.max(), hi > lo,
                  result.anglesDeg.count > 1 else { return }
            let n = result.anglesDeg.count

            func path(_ curve: [Float]) -> Path {
                Path { p in
                    for i in 0..<n {
                        let x = CGFloat(i) / CGFloat(n - 1) * size.width
                        let y = size.height * (1 - CGFloat((curve[i] - lo) / (hi - lo)))
                        i == 0 ? p.move(to: CGPoint(x: x, y: y))
                               : p.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }

            context.stroke(path(result.objectiveCurve),
                           with: .color(.accentColor), lineWidth: 1.2)
            context.stroke(path(result.objectiveCurveTransposed),
                           with: .color(.secondary),
                           style: StrokeStyle(lineWidth: 1, dash: [3, 2]))

            // Marker at the chosen angle.
            let chosenDeg = result.rotationRad * 180 / .pi
            if let first = result.anglesDeg.first, let last = result.anglesDeg.last, last > first {
                let fx = CGFloat((chosenDeg - first) / (last - first)) * size.width
                context.stroke(
                    Path { p in
                        p.move(to: CGPoint(x: fx, y: 0))
                        p.addLine(to: CGPoint(x: fx, y: size.height))
                    },
                    with: .color(.red), lineWidth: 1)
            }
        }
        .frame(height: LayoutPolicy.diagnosticPlotHeight)   // science: the rotation curve
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rotation calibration objective")
        .accessibilityValue(String(
            format: "chosen angle %.2f degrees, %@ detector axes",
            RQRotationConvention.displayDegrees(fromApp: result.rotationRad),   // ADR 040: py4DSTEM's sign
            result.transpose ? "transposed" : "untransposed"
        ))
    }
}
