//
//  ResultPaneHeader.swift
//  Role: the title line over the real-space result: what the picture is, its status, and the value under the pointer (#620).
//        It reads no session state: `RealSpacePane` hands it plain values, so `ResultPaneHeaderTests` can measure it at any width.
//

import ShellControls
import ShellLayout
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
#endif

/// The text of a pane's header: a row that says what the picture is, and a line under it for the pointer's readout. The line is
/// always there, and it asks for the width of `reserve` whatever it holds, so a readout that comes, goes or grows moves nothing and
/// changes no other choice.
struct PaneHeaderText<First: View, Second: View, Reserve: View>: View {
    @ViewBuilder var first: First
    @ViewBuilder var second: Second
    @ViewBuilder var reserve: Reserve

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 8) { first }
            ZStack { reserve }
                .font(.caption.monospacedDigit())
                .lineLimit(1)
                .hidden()
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) { second }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// The one height of both panes' headers, so that their pictures start level whatever the headers hold.
    func paneHeaderFrame() -> some View { modifier(PaneHeaderFrame()) }

    /// A header control's target: at least 44 by 44 points, drawn as small as its symbol.
    func paneHeaderTarget() -> some View {
        frame(minWidth: LayoutPolicy.touchTarget, minHeight: LayoutPolicy.touchTarget).contentShape(Rectangle())
    }
}

private struct PaneHeaderFrame: ViewModifier {
    /// Grows with the reader's text size where the system has one (iPad); 44 on a Mac.
    @ScaledMetric(relativeTo: .headline) private var scaled = LayoutPolicy.touchTarget

    func body(content: Content) -> some View {
        content.frame(height: max(LayoutPolicy.touchTarget, scaled))
    }
}

/// Three layouts, the first that fits wins: the title with its status in words and the view controls beside it; the title and the
/// status's symbol with its one word, which open all of that; or the symbol alone. So the status is never a cut word.
/// Which one fits never depends on the pointer or on a passing mark, and all are one height, so the picture under the header stays
/// where it is. A title wider than its room takes two smaller lines; one longer than that (a phase's own name from a CIF file) loses
/// its middle, and the symbol's panel has it whole.
struct ResultPaneHeader: View {

    /// The interpretation status of the picture, or the quality field that stands in for it.
    struct Status: Equatable {
        var words: String
        /// What `words` turns into when the quality field is switched on or off. The full row keeps room for both, so the switch
        /// does not go from under the pointer that pressed it.
        var otherWords: String?
        /// What stands beside the symbol where `words` do not fit; the symbol says whether there is more to know.
        var short: String
        var symbol: String
        var color: Color
        /// Why the status reads as it does.
        var detail: String
        var spoken: String
    }

    /// What a passing state of the pane says in the second line (earlier settings, the zoom).
    struct Mark: Equatable, Identifiable {
        enum Kind { case earlierSettings, panZoom, zoom }
        static let earlierSettingsWords = "Earlier settings"
        static let font = Font.caption.weight(.semibold).monospacedDigit()
        var kind: Kind
        var words: String
        var detail: String
        var spoken: String
        var id: Kind { kind }
    }

    struct PixelSize: Equatable {
        var width: Int
        var height: Int
        var words: String { "\(width) × \(height)" }
    }

    let title: String
    let status: Status?
    let marks: [Mark]
    /// The size of the picture; the second line shows it while no pointer is on the picture.
    let size: PixelSize?
    /// The unit of the picture's values.
    let units: String
    let showsDetectorAxes: Bool
    let offersQualityField: Bool
    let offersOrientation: Bool
    @Binding var inspectsQualityField: Bool
    @Binding var orientation: RealSpaceDisplayOrientation
    @Binding var mirrored: Bool
    /// Read by the second line alone, so a pointer move re-evaluates nothing else.
    let cursor: CursorSampleModel

    @State private var showsStatus = false
    @State private var showsPanel = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            fullRow
            wordRow
            compactRow
        }
        .paneHeaderFrame()
        // Hung here and not on the symbol: a choice in the panel can make the full row fit, and the panel must outlive that.
        .overlay(alignment: .trailing) {
            Color.clear
                .frame(width: LayoutPolicy.touchTarget, height: LayoutPolicy.touchTarget)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .popover(isPresented: $showsPanel, arrowEdge: .bottom) { panel(withControls: true) }
        }
    }

    /// Two lines of it and the pointer's line under them fit the header's 44 points.
    static let longTitleFont = Font.subheadline.bold()

    // MARK: The three rows

    var fullRow: some View {
        HStack(spacing: 8) {
            text { Text(verbatim: widestReadout.short) }
            statusWords
            HStack(spacing: 0) {
                qualityToggle
                orientationMenu
            }
        }
    }

    /// What a window of the usual 1280 points has room for beside a strain map's name. It is taken only where the second line can
    /// show all it may have to, the value with its names or the warning of an old map with the value, for the word is worth less.
    var wordRow: some View {
        HStack(spacing: 8) {
            text {
                Text(verbatim: widestReadout.full)
                HStack(spacing: ResultPaneSecondLine.spacing) {
                    Text(verbatim: Mark.earlierSettingsWords).font(Mark.font)
                    Text(verbatim: widestReadout.minimal)
                }
            }
            statusOpener(withWord: true)
        }
    }

    var compactRow: some View {
        HStack(spacing: 8) {
            text { Text(verbatim: widestReadout.short) }
            statusSymbol
        }
    }

    private func text(@ViewBuilder reserve: () -> some View) -> some View {
        PaneHeaderText {
            titleText
        } second: {
            ResultPaneSecondLine(marks: marks, size: size, showsDetectorAxes: showsDetectorAxes, cursor: cursor)
        } reserve: {
            reserve()
        }
    }

    var titleText: some View {
        ViewThatFits(in: .horizontal) {
            Text(title).font(.headline).lineLimit(1)
            Text(title).font(Self.longTitleFont).lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
        }
        .help(title)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("result.title")
    }

    /// A position and value as wide as this picture's get, so that a row is taken only where they fit under the title.
    var widestReadout: (full: String, short: String, minimal: String) {
        guard let size else { return (" ", " ", " ") }
        return ProductSample(x: size.width - 1, y: size.height - 1, value: -0.0008888, units: units, quality: [:]).headerLines
    }

    // MARK: Status

    /// The status in its colour, not in a capsule. A click opens what its tooltip says, for a finger has no tooltip.
    @ViewBuilder
    var statusWords: some View {
        if let status {
            Button {
                showsStatus = true
            } label: {
                ZStack(alignment: .trailing) {
                    if let other = status.otherWords { Text(other).hidden() }
                    Text(status.words).foregroundStyle(status.color)
                }
                .font(.caption.weight(.semibold))
                .fixedSize()
                .paneHeaderTarget()
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showsStatus, arrowEdge: .bottom) { panel(withControls: false) }
            .onDisappear { showsStatus = false }   // the narrow layout took over: it must not open again when this one returns
            .help([status.words, status.detail].joined(separator: "\n"))
            .accessibilityLabel(status.spoken)
            .accessibilityHint("Shows what the status rests on")
            .accessibilityIdentifier("result.statusBadge")
        }
    }

    var statusSymbol: some View { statusOpener(withWord: false) }

    @ViewBuilder
    func statusOpener(withWord: Bool) -> some View {
        if let status {
            Button {
                showsPanel = true
            } label: {
                HStack(spacing: 2) {
                    Image(systemName: status.symbol).foregroundStyle(status.color)
                    if withWord { Text(status.short).font(.caption.weight(.semibold)) }
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                .fixedSize()
                .paneHeaderTarget()
            }
            .buttonStyle(.plain)
            .help([status.words, status.detail].joined(separator: "\n"))
            .accessibilityLabel(status.spoken)
            .accessibilityHint(offersQualityField || offersOrientation
                ? "Shows what the status rests on, and the display controls" : "Shows what the status rests on")
            .accessibilityIdentifier("result.statusBadge")
        }
    }

    // MARK: The panel

    private func panel(withControls: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            if let status {
                // The colour is the symbol's: green words this small are too pale on white.
                Label { Text(status.words) } icon: { Image(systemName: status.symbol).foregroundStyle(status.color) }
                    .font(.callout.weight(.semibold))
                Text(status.detail).font(.callout)
            }
            ForEach(marks) { mark in
                Text("\(mark.words). \(mark.detail)").font(.callout).foregroundStyle(.secondary)
            }
            if let size { Text("\(size.words) pixels").font(.callout).foregroundStyle(.secondary) }
            if showsDetectorAxes {
                Text("\(DetectorAxesNote.words). \(DetectorAxesNote.detail)").font(.callout).foregroundStyle(.secondary)
            }
            if withControls, offersQualityField || offersOrientation {
                Divider()
                panelControls
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding()
        .frame(width: LayoutPolicy.popoverWidth, alignment: .leading)
        // Solid: the panel hangs over the picture, and through the popover's glass a pale map leaves its words without contrast.
        .background(.windowBackground)
    }

    @ViewBuilder
    private var panelControls: some View {
        if offersQualityField { TargetSwitch(title: "Inspect quality field", isOn: $inspectsQualityField, fillsWidth: true).font(.callout) }
        if offersOrientation {
            Text("View orientation, display only").font(.callout)
            SegmentedPicker(label: "View orientation, display only",
                            items: RealSpaceDisplayOrientation.allCases.map { ($0, SegmentedControl.Segment.title($0.displayName)) },
                            selection: $orientation)
                .environment(\.roomyControls, true)
            TargetSwitch(title: "Mirror horizontally", isOn: $mirrored, fillsWidth: true).font(.callout)
        }
    }

    private var orientations: some View {
        ForEach(RealSpaceDisplayOrientation.allCases) { Text($0.displayName).tag($0) }
    }

    // MARK: The view controls of the full row

    /// Swap the viewer to the displayed product's paired quality field (strain ↔ fit residual, ACOM ↔ reliability). Display only:
    /// it never touches the retained product, exports, or persistence.
    @ViewBuilder
    var qualityToggle: some View {
        if offersQualityField {
            Button {
                inspectsQualityField.toggle()
            } label: {
                Image(systemName: inspectsQualityField ? "exclamationmark.magnifyingglass" : "checkmark.seal")
                    .foregroundStyle(inspectsQualityField ? Color.accentColor : Color.primary)
                    .paneHeaderTarget()
            }
            .buttonStyle(.plain)
            .help("Inspect the quality field paired with this result (display only: exports and saved products are unchanged)")
            .accessibilityLabel(inspectsQualityField
                ? "Showing quality field; toggle to show the result"
                : "Inspect the quality field paired with this result")
            .accessibilityAddTraits(inspectsQualityField ? .isSelected : [])
            .accessibilityIdentifier("result.qualityToggle")
        }
    }

    /// View orientation for the real-space image (backlog #17b). Offered only for scan-domain products: the diffraction pattern
    /// must never get one, because the app already carries a measured R–Q rotation and a display rotation of the CBED would be
    /// indistinguishable from it. The wording says "display only", so it cannot be read as the scientific rotation.
    @ViewBuilder
    var orientationMenu: some View {
        if offersOrientation {
            Menu {
                Picker("View orientation — display only", selection: $orientation) { orientations }
                    .pickerStyle(.inline)
                Divider()
                Toggle("Mirror horizontally", isOn: $mirrored)
            } label: {
                Image(systemName: orientation == .identity && !mirrored ? "rotate.right" : "rotate.right.fill")
                    .paneHeaderTarget()
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("View orientation of the real-space image — display only. "
                  + "This is not the measured R–Q rotation calibration.")
            .accessibilityLabel("View orientation, display only, currently " + orientation.displayName
                + (mirrored ? ", mirrored horizontally" : ""))
            .accessibilityIdentifier("result.viewOrientation")
        }
    }
}

/// A switch whose whole row is the target, 44 points high: as wide as its words in a header, as wide as the panel in a panel.
struct TargetSwitch: View {
    let title: String
    @Binding var isOn: Bool
    var fillsWidth = false

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: 8) {
                Text(title)
                if fillsWidth { Spacer(minLength: 0) }
                Toggle(title, isOn: $isOn).toggleStyle(.switch).labelsHidden().allowsHitTesting(false)
            }
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .paneHeaderTarget()
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: !fillsWidth, vertical: true)
        .accessibilityRepresentation { Toggle(title, isOn: $isOn) }
    }
}

/// NAMED, because the app and py4DSTEM disagree about which axis "qx" is: the file's order is [Ry, Rx, Qy, Qx], so the app's qx is
/// the columns, while py4DSTEM's qx is the rows. Unnamed, these two glyphs contradicted the "Qx × Qy" printed inches away and nobody
/// could tell which convention was meant.
private enum DetectorAxesNote {
    static let words = "py4DSTEM qᵧ →  ·  qₓ ↓"
    static let detail = "py4DSTEM's detector axes: its qy runs along the app's detector columns, its qx down the rows. The app's own "
        + "Qx × Qy, shown elsewhere, is columns × rows."
}

// MARK: - The second line

/// Under the title: the value under the pointer, else the picture's size, after what the pane's state has to say. The first of the
/// variants that fits is shown. The words shorten before a mark goes, and "Earlier settings" never goes: where it and the value do
/// not both fit, it stays and the value goes, for the value is an old one.
struct ResultPaneSecondLine: View {
    static let spacing: CGFloat = 8

    let marks: [ResultPaneHeader.Mark]
    let size: ResultPaneHeader.PixelSize?
    let showsDetectorAxes: Bool
    let cursor: CursorSampleModel

    var body: some View {
        if let sample = cursor.sample {
            let lines = sample.headerLines
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Self.spacing) { marksText; readout(lines.full) }
                HStack(spacing: Self.spacing) { marksText; readout(lines.short) }
                HStack(spacing: Self.spacing) { marksText; readout(lines.minimal) }
                if let stale = marks.first(where: { $0.kind == .earlierSettings }) {
                    HStack(spacing: Self.spacing) { text(of: stale); readout(lines.minimal) }
                    text(of: stale)
                } else {
                    readout(lines.full)
                    readout(lines.short)
                    readout(lines.minimal, shrinks: true)
                }
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Self.spacing) { marksText; sizeText; axesText }
                HStack(spacing: Self.spacing) { marksText; sizeText }
                HStack(spacing: Self.spacing) { marksText }
                if let first = marks.first { text(of: first) }
            }
        }
    }

    /// `shrinks`: the last resort, for a long unit in the narrowest pane.
    private func readout(_ line: String, shrinks: Bool = false) -> some View {
        Text(verbatim: line)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(shrinks ? 0.6 : 1)
            .fixedSize(horizontal: !shrinks, vertical: true)
            .accessibilityIdentifier("result.cursorReadout")
    }

    @ViewBuilder
    private var marksText: some View {
        ForEach(marks) { text(of: $0) }
    }

    @ViewBuilder
    private func text(of mark: ResultPaneHeader.Mark) -> some View {
        let words = Text(mark.words)
            .font(ResultPaneHeader.Mark.font)
            .fixedSize()
            .help(mark.detail)
            .accessibilityLabel(mark.spoken)
        switch mark.kind {
        case .earlierSettings: words.foregroundStyle(.orange).accessibilityIdentifier("result.staleBadge")
        case .panZoom: words.foregroundStyle(Color.accentColor).accessibilityIdentifier("result.zoomModeBadge")
        case .zoom: words.foregroundStyle(Color.accentColor).accessibilityIdentifier("result.zoomBadge")
        }
    }

    @ViewBuilder
    private var sizeText: some View {
        if let size {
            Text(size.words).font(.caption.monospaced()).foregroundStyle(.secondary).fixedSize()
        }
    }

    @ViewBuilder
    private var axesText: some View {
        if showsDetectorAxes {
            Text(DetectorAxesNote.words)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .fixedSize()
                .help(DetectorAxesNote.detail)
                .accessibilityLabel("Detector axes: q y increases right, q x increases down")
        }
    }
}

extension ProductSample {
    /// The readout as the header prints it, longest first. The shorter ones drop the names of the axes, then the position; the
    /// number and its unit stay whole in each.
    var headerLines: (full: String, short: String, minimal: String) {
        guard let value else { return (accessibilityText, "\(x), \(y): no data", "no data") }
        let number = "\(String(format: "%.4g", value)) \(units)"
        return (accessibilityText, "\(x), \(y): \(number)", number)
    }
}
