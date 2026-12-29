//
//  ResultPaneHeaderTests.swift
//  The title line over the real-space result at the widths the window allows (#620): the title whole, the status never a cut word,
//  the value under the pointer shown, one height whatever it holds.
//

import ShellLayout
import AppKit
import DSTEMCore
import DSTEMSession
import SwiftUI
import XCTest
@testable import FourDSTEMStudio

@MainActor
final class ResultPaneHeaderTests: XCTestCase {

    /// What a pane gives its header: half of what the side panels leave, less the pane's inset on both sides.
    private func headerWidth(window: CGFloat, sidebar: CGFloat, inspector: CGFloat) -> CGFloat {
        let centre = window - sidebar - inspector - 2 * LayoutPolicy.splitColumnDividerAllowance
        return (centre - LayoutPolicy.sciencePaneDividerWidth) / 2 - 2 * 8
    }

    /// 1100 points wide, both side panels open at the width they open with.
    private var narrow: CGFloat {
        headerWidth(window: 1100, sidebar: LayoutPolicy.sidebarWidth.ideal, inspector: LayoutPolicy.inspectorWidth.ideal)
    }

    /// The narrowest a pane gets: both side panels dragged to their widest.
    private var narrowest: CGFloat { LayoutPolicy.imagePaneMinimum - 2 * 8 }

    private static let longStatus = "Quantitative · no ellipse · detector axes · 54% indexed"
    private static let titles = StrainComponent.allCases.map { "Strain · \($0.rawValue)" }
    private static let sample = ProductSample(x: 1023, y: 1023, value: -1.022e-05, units: "strain", quality: [:])

    private func header(title: String = "Strain · ε_xx", words: String? = ResultPaneHeaderTests.longStatus, marks: [ResultPaneHeader.Mark] = [],
                        sample: ProductSample? = nil, side: Int = 1024, units: String = "strain") -> ResultPaneHeader {
        let cursor = CursorSampleModel()
        cursor.sample = sample
        return ResultPaneHeader(
            title: title,
            status: words.map {
                ResultPaneHeader.Status(words: $0, short: "Quantitative", symbol: "exclamationmark.circle", color: .green, detail: "Why.", spoken: $0)
            },
            marks: marks, size: .init(width: side, height: side), units: units, showsDetectorAxes: false,
            offersQualityField: true, offersOrientation: true, inspectsQualityField: .constant(false),
            orientation: .constant(.identity), mirrored: .constant(false), cursor: cursor)
    }

    private let zoomed = ResultPaneHeader.Mark(kind: .panZoom, words: "Pan ×2.0", detail: "Drag to pan.", spoken: "Zoomed")
    private let earlier = ResultPaneHeader.Mark(kind: .earlierSettings, words: ResultPaneHeader.Mark.earlierSettingsWords, detail: "Run again.", spoken: "Stale")

    /// The size a view asks for when nothing holds it back: every text of it whole.
    private func whole<V: View>(_ view: V) -> CGSize {
        NSHostingController(rootView: view.fixedSize()).sizeThatFits(in: CGSize(width: 10_000, height: 10_000))
    }

    /// What the row with the symbol alone leaves for its text in a pane `width` wide: the pane less all that stands beside the text.
    private func column(in width: CGFloat) -> CGFloat {
        let header = header(title: "")
        return width - (whole(header.compactRow).width - whole(line(header.widestReadout.short)).width)
    }

    private func line(_ words: String) -> some View { Text(verbatim: words).font(.caption.monospacedDigit()) }

    /// Whether the header draws a title whole in a column: as high as the same words with no limit on their lines, in the font of a
    /// title that fits one line or else in the font of a longer one.
    private func isWhole(_ title: String, in column: CGFloat) -> Bool {
        func height<V: View>(_ view: V) -> CGFloat {
            NSHostingController(rootView: view.frame(width: column).fixedSize(horizontal: false, vertical: true))
                .sizeThatFits(in: CGSize(width: column, height: 10_000)).height
        }
        let fitsOneLine = whole(Text(title).font(.headline)).width <= column
        let free = height(Text(title).font(fitsOneLine ? .headline : ResultPaneHeader.longTitleFont))
        return abs(height(header(title: title).titleText) - free) < 0.5
    }

    /// The longest names the app words itself; a phase's own name can be longer.
    private static let longTitles = [
        "Select ACOM region · real-space reference", "Detector disagreement (unmatched peaks)",
        "Phase map (3 candidates, part of the scan)", "Parallax incoherent BF preview",
        "Ptychography object amplitude · defocus -1234.5 Å", "Orientation of Aluminium (FCC) (IPF-Z)"
    ]

    /// Mutation: the value back in the title's row, the status in words, a second control beside the symbol, or the title held to
    /// one line - red.
    func testTheTitlesAreWhole() {
        XCTAssertGreaterThan(narrow, narrowest)
        XCTAssertFalse(isWhole(String(repeating: "Phase map ", count: 12), in: column(in: narrow)), "the probe finds nothing cut")
        for title in Self.titles {
            XCTAssertTrue(isWhole(title, in: column(in: narrowest)), "\(title) in the narrowest pane")
            XCTAssertLessThanOrEqual(whole(header(title: title, sample: Self.sample).compactRow).width, narrow, "\(title) at 1100 points")
        }
        for title in Self.titles + Self.longTitles {
            XCTAssertTrue(isWhole(title, in: column(in: narrow)), "\(title) at 1100 points")
        }
        XCTAssertTrue(isWhole("Virtual detector · Annulus", in: column(in: 250 - 2 * 8)), "a virtual image in a pane of 250 points")
        XCTAssertGreaterThan(whole(header().fullRow).width, narrow, "precondition: the words of the status do not fit there")
        XCTAssertGreaterThan(whole(header().wordRow).width, narrow, "precondition: nor does the word beside the symbol")
    }

    /// In a window as wide as the app opens it, a strain map's status is a word and not only a symbol. Mutation: `wordRow` out of the
    /// body, or the status's full words in it - red.
    func testTheStatusIsAWordInAWindowOfTheUsualWidth() throws {
        let usual = headerWidth(window: LayoutPolicy.datasetWindowIdealSize.width, sidebar: LayoutPolicy.sidebarWidth.ideal,
                                inspector: LayoutPolicy.inspectorWidth.ideal)
        func drawn<V: View>(_ view: V) throws -> [UInt8] {
            let image = try XCTUnwrap(ImageRenderer(content: view.frame(width: usual)).cgImage)
            return [UInt8](try XCTUnwrap(image.dataProvider?.data) as Data)
        }
        // Two drawings of one view can differ by one gray level (`FigureExportTests.testTheEDSPanelIsTheRoomsPicture`).
        func largestStep(_ one: [UInt8], _ other: [UInt8]) -> Int {
            one.count == other.count ? zip(one, other).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) } : 256
        }
        for title in Self.titles {
            let header = header(title: title)
            XCTAssertGreaterThan(whole(header.fullRow).width, usual, "precondition: all the words do not fit")
            XCTAssertLessThanOrEqual(whole(header.wordRow).width, usual, title)
            let shown = try drawn(header)
            XCTAssertLessThanOrEqual(largestStep(shown, try drawn(header.wordRow.paneHeaderFrame())), 1, "\(title): not the row with the word")
            XCTAssertGreaterThan(largestStep(shown, try drawn(header.compactRow.paneHeaderFrame())), 1, "the probe sees no difference")
        }
    }

    /// The word never costs the value under the pointer its place, whatever the picture's size and unit. Each row is measured as one
    /// view, because a hosted view's size is rounded up to whole points. Mutation: the short readout as the row's reserve - red.
    func testTheRowWithTheWordLeavesRoomForTheValue() {
        for (side, units) in [(12, "strain"), (64, "log_intensity"), (1024, "strain"), (1024, "log_intensity"), (64, "rad")] {
            let header = header(title: "θ", side: side, units: units)
            let row = whole(header.wordRow).width
            let lines = header.widestReadout
            let named = HStack(spacing: 8) { line(lines.full); header.statusOpener(withWord: true) }
            let warned = HStack(spacing: 8) {
                Text(earlier.words).font(.caption.weight(.semibold).monospacedDigit())
                line(lines.minimal)
                header.statusOpener(withWord: true)
            }
            XCTAssertGreaterThanOrEqual(row, whole(named).width, "\(side) \(units): position with its names")
            XCTAssertGreaterThanOrEqual(row, whole(warned).width, "\(side) \(units): beside the warning")
        }
    }

    /// The pointer never picks the layout, for then a control would go from under it. Mutation: `reserve` read from the sample - red.
    func testNothingAsksForAnotherWidthWhenAValueOrAMarkComes() {
        for side in [16, 1024] {
            let idle = header(side: side)
            for other in [header(sample: Self.sample, side: side), header(marks: [earlier, zoomed], side: side),
                          header(marks: [earlier, zoomed], sample: Self.sample, side: side)] {
                XCTAssertEqual(whole(other.fullRow), whole(idle.fullRow), "\(side)")
                XCTAssertEqual(whole(other.wordRow), whole(idle.wordRow), "\(side)")
                XCTAssertEqual(whole(other.compactRow), whole(idle.compactRow), "\(side)")
            }
        }
    }

    /// The value has its place in the other two rows, also beside the warning of an old map. Mutation: the reserve not passed on, so a
    /// short title gives the full row a column the value does not fit - red.
    func testTheValueUnderThePointerFits() {
        let lines = Self.sample.headerLines
        func width(_ words: String) -> CGFloat { whole(line(words)).width }
        XCTAssertLessThanOrEqual(width(lines.full), column(in: narrow), "position with its names at 1100 points")
        XCTAssertLessThanOrEqual(width(lines.minimal), column(in: narrowest), "the value and its unit in the narrowest pane")
        let warning = whole(Text(earlier.words).font(.caption.weight(.semibold).monospacedDigit())).width
        XCTAssertLessThanOrEqual(warning + 8 + width(lines.minimal), column(in: narrow), "the value beside the warning at 1100 points")
        XCTAssertGreaterThanOrEqual(whole(header(title: "θ").compactRow).width, width(lines.short) + 44, "the layout keeps room for it")
        XCTAssertGreaterThanOrEqual(whole(header(title: "θ", words: "Quantitative").fullRow).width, width(lines.short) + 3 * 44)
    }

    /// The warning of an old map is what is left where it and the value do not both fit. Mutation: the value kept in its place - red.
    func testTheWarningOfAnOldMapStaysUnderThePointer() {
        let cursor = CursorSampleModel()
        cursor.sample = Self.sample
        let warning = whole(Text(earlier.words).font(.caption.weight(.semibold).monospacedDigit())).width
        for marks in [[earlier], [earlier, zoomed]] {
            let line = ResultPaneSecondLine(marks: marks, size: nil, showsDetectorAxes: false, cursor: cursor)
            let drawn = NSHostingController(rootView: line).sizeThatFits(in: CGSize(width: warning + 8, height: 20)).width
            XCTAssertEqual(drawn, warning, accuracy: 0.5, "\(marks.count) marks")
        }
    }

    /// Pressing the quality switch in the full row leaves the layout, so the switch stays under the pointer. Mutation: room for the words shown
    /// alone - red.
    func testTheQualitySwitchKeepsTheLayout() {
        func width(_ words: String, _ other: String) -> CGFloat {
            var status = ResultPaneHeader.Status(words: words, short: "", symbol: "circle", color: .green, detail: "", spoken: "")
            status.otherWords = other
            return whole(ResultPaneHeader(
                title: "Strain · ε_xx", status: status, marks: [], size: nil, units: "strain", showsDetectorAxes: false,
                offersQualityField: true, offersOrientation: true, inspectsQualityField: .constant(false),
                orientation: .constant(.identity), mirrored: .constant(false), cursor: CursorSampleModel()).fullRow).width
        }
        let field = "quality · fit residual (detector_px)"
        XCTAssertEqual(width("Quantitative", field), width(field, "Quantitative"))
    }

    /// One height, 44 points, whatever the header holds, and all it holds fits in that: the picture under it stays where it is.
    /// Mutation: a row's own height in place of `paneHeaderFrame`, or a long title in the font of a short one - red.
    func testTheHeaderIsOneHeight() {
        let states = [header(), header(title: "", words: nil), header(words: "Quantitative"), header(title: Self.longTitles[0]),
                      header(sample: Self.sample), header(marks: [earlier, zoomed], sample: Self.sample)]
        for (i, state) in states.enumerated() {
            for width in [narrowest, narrow, 346, 900] {
                let size = NSHostingController(rootView: state.frame(width: width)).sizeThatFits(in: CGSize(width: width, height: 10_000))
                XCTAssertEqual(size.height, LayoutPolicy.touchTarget, "state \(i) at \(width)")
            }
            XCTAssertLessThanOrEqual(whole(state.fullRow).height, LayoutPolicy.touchTarget, "state \(i)")
            XCTAssertLessThanOrEqual(whole(state.wordRow).height, LayoutPolicy.touchTarget, "state \(i)")
            XCTAssertLessThanOrEqual(whole(state.compactRow).height, LayoutPolicy.touchTarget, "state \(i)")
        }
        // A title in two lines makes the row its tallest.
        for title in Self.longTitles {
            let row = NSHostingController(rootView: header(title: title, sample: Self.sample).compactRow
                .fixedSize(horizontal: false, vertical: true)).sizeThatFits(in: CGSize(width: narrow, height: 10_000))
            XCTAssertLessThanOrEqual(row.height, LayoutPolicy.touchTarget, title)
        }
        XCTAssertEqual(LayoutPolicy.touchTarget, 44)
    }

    /// The pattern's pane says what it shows, alone and beside its controls. Up to 5.6.0 a flexible gap in the row took all the width
    /// and the title got none, at any width. The pane is drawn, for the fault was in how its row shares the width. Mutation:
    /// `Color.clear.frame(maxWidth: .infinity)` after the title in `headerText` - red.
    func testTheDiffractionPaneShowsItsTitle() throws {
        /// How far the ink of a title reaches in `view`, in points from the title's leading edge, looking no further than `limit`.
        func inkEnd(_ view: some View, limit: CGFloat) throws -> CGFloat {
            let renderer = ImageRenderer(content: view.environment(\.colorScheme, .light))
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.cgImage)
            let columns = Int(limit * 2), rows = 22 * 2   // above the line for the pointer's value
            let context = try XCTUnwrap(CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            let last = (0..<min(columns, image.width)).last { x in
                (0..<min(rows, image.height)).contains { y in bytes[(y * image.width + x) * 4 + 3] > 60 }
            }
            return CGFloat(last ?? 0) / 2
        }
        let title = Text("Diffraction (CBED)").font(.headline)
        let end = try inkEnd(title.fixedSize().padding(.leading, 8), limit: 400)
        XCTAssertGreaterThan(end, 100, "precondition: the title alone is drawn")

        let bare = AppState(), withControls = AppState()
        let pattern = DiffractionPattern(qy: 32, qx: 32, pixels: [Float](repeating: 5, count: 1024))
        withControls.currentPattern = pattern
        withControls.meanPattern = pattern
        for (name, state) in [("alone", bare), ("beside the pattern's source", withControls)] {
            for width: CGFloat in [250, 277, 365, 500, 900] {
                let pane = DiffractionPane().environment(state).environment(AppPreferences()).frame(width: width, height: 300)
                XCTAssertEqual(try inkEnd(pane, limit: end + 4), end, accuracy: 1, "\(name), \(width) points")
            }
        }
    }

    /// Each control is a finger's target. Mutation: `paneHeaderTarget` off one of them - red.
    func testTheControlsAreAFingersTargets() {
        let header = header()
        for (name, size) in [("symbol", whole(header.statusSymbol)), ("status words", whole(header.statusWords)),
                             ("status word", whole(header.statusOpener(withWord: true))),
                             ("quality field", whole(header.qualityToggle)), ("orientation", whole(header.orientationMenu)),
                             ("pattern source", whole(PatternSourceMenu(selection: .constant(.max)))),
                             ("fit overlay", whole(TargetSwitch(title: "Fit overlay", isOn: .constant(true)).controlSize(.small)))] {
            XCTAssertGreaterThanOrEqual(size.width, 44, name)
            XCTAssertGreaterThanOrEqual(size.height, 44, name)
        }
    }

    /// A status told by its symbol alone has a shape of its own, not only a colour, and the shape exists. Mutation: two statuses on
    /// one symbol, or a misspelt name - red.
    func testEachStatusHasItsOwnSymbol() {
        let statuses: [ProductQuantitativeStatus] = [.quantitative, .relative, .exploratory, .categorical]
        let symbols = statuses.map { RealSpacePane.symbol(of: $0, hasNotes: false) }
            + [RealSpacePane.symbol(of: .quantitative, hasNotes: true), RealSpacePane.outOfDateSymbol, "magnifyingglass.circle"]
        XCTAssertEqual(Set(symbols).count, symbols.count)
        for name in symbols { XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name) }
    }
}
