//
//  ResultPaneHeaderTests.swift
//  The title line over the real-space result at the widths the window allows (#620): the title whole, the status whole or a symbol,
//  the value under the pointer shown, one height whatever it holds.
//

import ShellLayout
import AppKit
import DSTEMCore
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
                        sample: ProductSample? = nil, side: Int = 1024) -> ResultPaneHeader {
        let cursor = CursorSampleModel()
        cursor.sample = sample
        return ResultPaneHeader(
            title: title,
            status: words.map { ResultPaneHeader.Status(words: $0, symbol: "exclamationmark.circle", color: .green, detail: "Why.", spoken: $0) },
            marks: marks, size: .init(width: side, height: side), units: "strain", showsDetectorAxes: false,
            offersQualityField: true, offersOrientation: true, inspectsQualityField: .constant(false),
            orientation: .constant(.identity), mirrored: .constant(false), cursor: cursor)
    }

    private let zoomed = ResultPaneHeader.Mark(kind: .panZoom, words: "Pan ×2.0", detail: "Drag to pan.", spoken: "Zoomed")
    private let earlier = ResultPaneHeader.Mark(kind: .earlierSettings, words: "Earlier settings", detail: "Run again.", spoken: "Stale")

    /// The size a view asks for when nothing holds it back: every text of it whole.
    private func whole<V: View>(_ view: V) -> CGSize {
        NSHostingController(rootView: view.fixedSize()).sizeThatFits(in: CGSize(width: 10_000, height: 10_000))
    }

    private func titleWidth(_ title: String) -> CGFloat { whole(Text(title).font(.headline)).width }

    /// What the text column of the narrow layout has: the pane less the symbol and the gap before it.
    private func column(in width: CGFloat) -> CGFloat { width - whole(header().statusSymbol).width - 8 }

    /// Mutation: the value back in the title's row, the status in words, or a second control beside the symbol - red.
    func testEveryStrainTitleIsWholeInTheNarrowestPane() {
        XCTAssertGreaterThan(narrow, narrowest)
        for title in Self.titles {
            XCTAssertGreaterThan(titleWidth(title), 30, "the probe measured nothing")
            XCTAssertLessThanOrEqual(titleWidth(title) * ResultPaneHeader.smallestTitle, column(in: narrowest), title)
        }
    }

    /// The narrow layout is the last one, so it is taken whether it fits or not: at 1100 points it does, whole. Mutation: as above.
    func testTheNarrowLayoutFitsAt1100() {
        for title in Self.titles {
            XCTAssertLessThanOrEqual(whole(header(title: title).compactRow).width, narrow, title)
        }
        XCTAssertGreaterThan(whole(header().fullRow).width, narrow, "precondition: the words of the status do not fit there")
    }

    /// The pointer never picks the layout, for then a control would go from under it. Mutation: `reserve` read from the sample - red.
    func testNothingAsksForAnotherWidthWhenAValueOrAMarkComes() {
        for side in [16, 1024] {
            let idle = header(side: side)
            for other in [header(sample: Self.sample, side: side), header(marks: [earlier, zoomed], side: side),
                          header(marks: [earlier, zoomed], sample: Self.sample, side: side)] {
                XCTAssertEqual(whole(other.fullRow), whole(idle.fullRow), "\(side)")
                XCTAssertEqual(whole(other.compactRow), whole(idle.compactRow), "\(side)")
            }
        }
    }

    /// The value has its place in both layouts. Mutation: the reserve dropped, so a short title gives the full row a column the
    /// value does not fit - red.
    func testTheValueUnderThePointerFits() {
        let lines = Self.sample.headerLines
        func width(_ line: String) -> CGFloat { whole(Text(verbatim: line).font(.caption.monospacedDigit())).width }
        XCTAssertLessThanOrEqual(width(lines.full), column(in: narrow), "position with its names at 1100 points")
        XCTAssertLessThanOrEqual(width(lines.minimal), column(in: narrowest), "the value and its unit in the narrowest pane")
        XCTAssertLessThanOrEqual(width(lines.short), width(header().widestReadout) + 0.5, "the full row keeps room for it")
        XCTAssertGreaterThanOrEqual(whole(PaneHeaderText(reserve: header().widestReadout) { Text("θ") } second: { EmptyView() }).width,
                                    width(lines.short))
    }

    /// One height, 44 points, whatever the header holds, and all it holds fits in that: the picture under it stays where it is.
    /// Mutation: a row's own height in place of `paneHeaderFrame`, or a third line of text - red.
    func testTheHeaderIsOneHeight() {
        let states = [header(), header(title: "", words: nil), header(words: "Quantitative"), header(title: "Select ACOM region · real-space reference"),
                      header(sample: Self.sample), header(marks: [earlier, zoomed], sample: Self.sample)]
        for (i, state) in states.enumerated() {
            for width in [narrowest, narrow, 346, 900] {
                let size = NSHostingController(rootView: state.frame(width: width)).sizeThatFits(in: CGSize(width: width, height: 10_000))
                XCTAssertEqual(size.height, LayoutPolicy.touchTarget, "state \(i) at \(width)")
            }
            XCTAssertLessThanOrEqual(whole(state.fullRow).height, LayoutPolicy.touchTarget, "state \(i)")
            XCTAssertLessThanOrEqual(whole(state.compactRow).height, LayoutPolicy.touchTarget, "state \(i)")
        }
        XCTAssertEqual(LayoutPolicy.touchTarget, 44)
    }

    /// The symbol is a finger's target. Mutation: `paneHeaderTarget` off it - red.
    func testTheSymbolIsAFingersTarget() {
        let symbol = whole(header().statusSymbol)
        XCTAssertGreaterThanOrEqual(symbol.width, 44)
        XCTAssertGreaterThanOrEqual(symbol.height, 44)
    }

    /// A status told by its symbol alone has a shape of its own, not only a colour, and the shape exists. Mutation: two statuses on
    /// one symbol, or a misspelt name - red.
    func testEachStatusHasItsOwnSymbol() {
        let statuses: [ProductQuantitativeStatus] = [.quantitative, .relative, .exploratory, .categorical]
        let symbols = statuses.map { RealSpacePane.symbol(of: $0, hasNotes: false) }
            + [RealSpacePane.symbol(of: .quantitative, hasNotes: true), "magnifyingglass.circle"]
        XCTAssertEqual(Set(symbols).count, symbols.count)
        for name in symbols { XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name) }
    }
}
