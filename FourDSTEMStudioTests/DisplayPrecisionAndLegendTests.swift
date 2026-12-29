//
//  DisplayPrecisionAndLegendTests.swift
//  Polish lane B1 (2026-10-02): the map panes' categorical legends and the phase-mapping inspector's
//  number format. Each test names the mutation it catches.
//

import AppKit
import ShellControls
import XCTest
import DSTEMCore
import DSTEMSession
import DiffractoOrientation
@testable import FourDSTEMStudio
@testable import ShellMetal

@MainActor
final class DisplayPrecisionAndLegendTests: XCTestCase {
    private let german = Locale(identifier: "de_DE")

    private func shown(_ printf: String, _ value: Double) -> String {
        DecimalEntryFormat(PhaseMappingSections.displayFormat(printf).locale(german), locale: german).format(value)
    }

    /// Mutation: `displayFormat` ignores the printf precision (the old hard-coded 3 decimals) — "1,600"
    /// would read as sixteen hundred to an English eye.
    func testGermanDisplayKeepsTheCallersPrecision() {
        XCTAssertEqual(shown("%.2f", 1.6), "1,60")
        XCTAssertEqual(shown("%.1f", 2.0), "2,0")
        XCTAssertEqual(shown("%.3f", 0.5), "0,500")
    }

    /// Mutation: the format's maximum drops to the minimum (`fractionLength(p...p)`) — a stored 0.0275 would be
    /// SHOWN as 0,03 (display only since lane N: the field no longer commits the text it shows).
    func testDisplayNeverRoundsBelowTheStoredDigits() throws {
        for value in [0.0275, 1.234, 0.123456] {
            let text = shown("%.2f", value)
            let entry = DecimalEntryFormat(PhaseMappingSections.displayFormat("%.2f").locale(german), locale: german)
            XCTAssertEqual(try entry.parseStrategy.parse(text), value, accuracy: 1e-12, "\(value) shown as \(text)")
        }
    }

    private func map() -> PhaseMap {
        var map = PhaseMap(width: 4, height: 1, matrixEntryIndex: 0,
                           phaseNames: ["Al", "beta 0 1 0", "beta 0 0 1"], matrixPhaseIndex: 0)
        map.results[0].verdict = .matrix; map.results[0].phaseIndex = 0
        map.results[1].verdict = .indexed; map.results[1].phaseIndex = 1
        map.results[2].verdict = .notIndexed
        map.results[3].verdict = .noData
        return map
    }

    /// Mutation: the rows drop the "Not indexed" entry (the hatched swatch the map paints) or keep the
    /// "of which challenged" subset row.
    func testPhaseLegendRowsNameEveryPhaseAndTheHatchedUnmatched() {
        let rows = CategoricalLegendRows.phaseMap(map())
        XCTAssertEqual(rows.map(\.label), ["Al (matrix)", "beta 0 1 0", "beta 0 0 1", "Not indexed", "No peaks"])
        XCTAssertEqual(Set(rows.map(\.label)).count, rows.count, "no two rows read the same")
        XCTAssertNotNil(rows.first { $0.label == "Not indexed" }?.stripe, "the hatched swatch")
        XCTAssertNil(rows[0].stripe)
    }

    /// Mutation: group g paints with the colormap's start for every group, or the labels are 0-based.
    func testGroupLegendHasOneDistinctSwatchPerGroupInTheMapsColours() {
        let rows = CategoricalLegendRows.groups(count: 4, colormap: .viridis, low: 0, high: 3, gamma: 1)
        XCTAssertEqual(rows.map(\.label), ["1", "2", "3", "4"])
        let lut = Colormaps.lutRGBA(.viridis, count: 256)
        XCTAssertEqual(rows[0].color.r, lut[0]); XCTAssertEqual(rows[0].color.b, lut[2])
        XCTAssertEqual(rows[3].color.r, lut[255 * 4]); XCTAssertEqual(rows[3].color.g, lut[255 * 4 + 1])
        XCTAssertEqual(Set(rows.map { "\($0.color.r),\($0.color.g),\($0.color.b)" }).count, 4)
        XCTAssertTrue(CategoricalLegendRows.groups(count: 0, colormap: .viridis, low: 0, high: 0, gamma: 1).isEmpty)
    }

    // MARK: the exported figure's legend (#541)

    /// The points around the image in an exported figure: 18 pt margins, the legend's column 14 pt after the image.
    private static let margin = 18, legendGap = 14

    /// A figure's pixels, (0, 0) the top left corner.
    private struct Pixels {
        let width: Int, height: Int
        private let bytes: [UInt8]

        init(_ image: CGImage) throws {
            var raw = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let drawn = raw.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(
                    data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                return true
            }
            guard drawn else { throw CocoaError(.fileReadUnknown) }
            width = image.width; height = image.height; bytes = raw
        }

        func rgb(_ x: Int, _ y: Int) -> [Int] {
            let i = (y * width + x) * 4
            return [Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2])]
        }

        func hasInk(x: Range<Int>, y: Range<Int>) -> Bool {
            y.contains { row in x.contains { column in rgb(column, row).max()! > 60 } }
        }
    }

    private func assertColour(_ got: [Int], _ want: PhaseMapPresentation.RGB, _ message: String, line: UInt = #line) {
        let expected = [Int(want.r), Int(want.g), Int(want.b)]
        XCTAssertTrue(zip(got, expected).allSatisfy { abs($0 - $1) <= 3 }, "\(message): \(got), not \(expected)", line: line)
    }

    /// Four columns: matrix, first candidate, second candidate, not indexed.
    private func columnsMap(_ names: [String]) -> PhaseMap {
        var map = PhaseMap(width: 4, height: 4, matrixEntryIndex: 0, phaseNames: names, matrixPhaseIndex: 0)
        for i in map.results.indices {
            switch i % 4 {
            case 0: map.results[i].verdict = .matrix; map.results[i].phaseIndex = 0
            case 1: map.results[i].verdict = .indexed; map.results[i].phaseIndex = 1
            case 2: map.results[i].verdict = .indexed; map.results[i].phaseIndex = 2
            default: map.results[i].verdict = .notIndexed
            }
        }
        return map
    }

    private func publish(_ map: PhaseMap, in state: AppState) {
        state.phaseMapping.publish(map, ranWith: PhaseMappingProduct.RunRecord(
            phaseSignature: "fixture", reference: PhaseReferenceSettings(),
            matching: PhaseVectorSettings(), libraryEntryCount: 1,
            matrixEntryIndex: 0, matrixInPlaneDegrees: .nan,
            worstChanceMatchPercent: 0, invAngstromPerPixel: 0.01,
            qScaleIsPhysical: false, peakCount: 0,
            calibration: PhaseMappingProduct.CalibrationStamp(calibration: Calibration(), referenceOrigin: (0, 0))))
        state.publishPhaseMapProduct()
    }

    /// Mutation: `resultExportImage` passes no legend (the shipped 5.5.0: a 548 px figure without a key), the rows are drawn in
    /// another order, or a swatch takes a colour the map does not have.
    func testTheExportedPhaseMapCarriesItsLegend() throws {
        let state = AppState()
        let map = columnsMap(["Al", "T1", "S"])
        publish(map, in: state)
        let legend = FigureLegend(title: nil, rows: CategoricalLegendRows.phaseMap(map))
        XCTAssertEqual(legend.rows.map { $0.label }, ["Al (matrix)", "T1", "S", "Not indexed"])

        for scale in 1...2 {
            let pixels = try Pixels(state.resultExportImage(scale: scale).image)
            let imageRight = Self.margin + 512
            XCTAssertEqual(pixels.width, (imageRight + Self.margin + Int(legend.columnWidth)) * scale, "the figure grew by the legend")
            let left = imageRight + Self.legendGap
            for (index, row) in legend.placedRows.enumerated() {
                let top = Self.margin + Int(row.top)
                let swatch = try XCTUnwrap(row.swatch)
                // Row 0 of the hatch: the first tone on its first three points, the second on the next three.
                assertColour(pixels.rgb((left + 1) * scale, top * scale), swatch.color, row.label)
                assertColour(pixels.rgb((left + 4) * scale, top * scale), swatch.stripe ?? swatch.color, row.label)
                XCTAssertTrue(pixels.hasInk(x: (left + 19) * scale..<pixels.width, y: top * scale..<(top + 14) * scale), "\(row.label) is written")
                // The first three rows are the first three columns of the map, 128 px each.
                if index < 3 {
                    assertColour(pixels.rgb((Self.margin + index * 128 + 64) * scale, (Self.margin + 64) * scale), swatch.color,
                                 "the map's own \(row.label)")
                }
            }
        }
    }

    /// Mutation: the labels are drawn in a fixed width, or on one line cut at the column's edge.
    func testALongPhaseNameIsWrappedNotCut() throws {
        let long = "eta prime precipitate with a very long structure name taken from its CIF file and the zone axis 0 1 0"
        let map = columnsMap(["Al", long, "S"])
        let legend = FigureLegend(title: nil, rows: CategoricalLegendRows.phaseMap(map))
        let short = FigureLegend(title: nil, rows: CategoricalLegendRows.phaseMap(columnsMap(["Al", "T1", "S"])))
        XCTAssertGreaterThan(legend.columnWidth, short.columnWidth)
        let name = legend.placedRows[1]
        XCTAssertGreaterThan(name.textHeight, 1.5 * short.placedRows[1].textHeight, "the name takes more than one line")

        let state = AppState()
        publish(map, in: state)
        let pixels = try Pixels(state.resultExportImage(scale: 1).image)
        let top = Self.margin + Int(name.top), bottom = top + Int(name.height)
        let textLeft = Self.margin + 512 + Self.legendGap + 19
        XCTAssertTrue(pixels.hasInk(x: textLeft..<pixels.width, y: bottom - Int(short.placedRows[1].textHeight)..<bottom), "the last line is drawn")
        XCTAssertFalse(pixels.hasInk(x: pixels.width - Self.margin + 1..<pixels.width, y: top..<bottom), "nothing runs to the figure's edge")

        // One word longer than the wrap width widens the column instead.
        let word = String(repeating: "M", count: 80)
        let wide = FigureLegend(title: nil, rows: CategoricalLegendRows.phaseMap(columnsMap(["Al", word, "S"])))
        XCTAssertGreaterThan(wide.textWidth, FigureLegend.wrapWidth)
        XCTAssertEqual(wide.placedRows[1].textHeight, short.placedRows[1].textHeight, "the word stays on one line")
    }

    /// Mutation: the figure keeps the image's height, and the last rows fall into the caption.
    func testALegendTallerThanTheImageMakesTheFigureTaller() throws {
        let image = try XCTUnwrap(AppState.cgImage(rgba: [UInt8](repeating: 200, count: 40 * 10 * 4), width: 40, height: 10))
        let legend = FigureLegend(title: nil, rows: CategoricalLegendRows.phaseMap(columnsMap(["Al", "T1", "S"])))
        func figure(_ legend: FigureLegend?) throws -> Pixels {
            try Pixels(AppState.publicationFigure(image: image, title: "t", caption: "c", valueRange: nil, valueUnits: "phase",
                                                  colormap: .viridis, legend: legend))
        }
        let with = try figure(legend), without = try figure(nil)
        XCTAssertEqual(with.height - without.height, Int(legend.height) - 10)
        let last = try XCTUnwrap(legend.placedRows.last)
        let tone = try XCTUnwrap(last.swatch).color
        assertColour(with.rgb(Self.margin + 40 + Self.legendGap + 1, Self.margin + Int(last.top)), tone, "the last row is whole")
    }

    /// #571: a phase map in a figure of several images carries its legend too. Red before: the figure had only the map.
    func testAPhaseMapInAFigureCarriesItsLegend() throws {
        let state = AppState()
        let map = columnsMap(["Al", "T1", "S"])
        publish(map, in: state)
        let made = try state.figureImage(chosen: [FigureChoice.resultID], scale: 1)
        guard case .legend(let legend)? = made.panels.first?.key else { return XCTFail("the phase map has no legend") }
        XCTAssertEqual(legend.rows.map { $0.label }, ["Al (matrix)", "T1", "S", "Not indexed"])
        let image = try XCTUnwrap(FigureRendering.plan(made.panels).cells.first).imageRect
        let pixels = try Pixels(made.image)
        for row in legend.placedRows {
            let swatch = try XCTUnwrap(row.swatch)
            assertColour(pixels.rgb(Int(image.maxX + FigurePanelKey.gap) + 1, Int(image.minY + row.top) + 1), swatch.color, row.label)
        }
    }

    /// The group map is keyed by swatches in its pane, so its figure is too. Mutation: the figure keeps the colorbar.
    func testTheExportedGroupMapCarriesItsLegend() throws {
        let state = AppState()
        state.diffractionGroups.publish(
            DiffractionEmbedding.Result(scanWidth: 2, scanHeight: 2, coordinates: [0, 1, 1, 0], mean: [0], basis: [1],
                                        explainedVariance: [0.5], groupOf: [0, 1, 1, 0], groupCentroids: [0, 1]),
            ranWith: DiffractionEmbedding.Settings(binnedSize: 8, components: 1, groups: 2, seed: 7))
        state.publishDiffractionGroupsProduct()
        let product = try XCTUnwrap(state.displayedProduct)
        let legend = try XCTUnwrap(state.resultFigureLegend(for: product))
        XCTAssertEqual(legend.title, "Group")
        XCTAssertEqual(legend.rows.map { $0.label }, ["1", "2"])
        let pixels = try Pixels(state.resultExportImage(scale: 1).image)
        let left = Self.margin + 512 + Self.legendGap
        for row in legend.placedRows {
            guard let swatch = row.swatch else { continue }
            assertColour(pixels.rgb(left + 7, Self.margin + Int(row.top) + 7), swatch.color, "group \(row.label)")
        }
    }

    /// Mutation: the legend is taken from the run in hand whatever map is shown (a reopened phase map beside a newer run).
    func testAPhaseMapOfAnotherRunGetsNoWrongLegend() throws {
        let state = AppState()
        publish(columnsMap(["Al", "T1", "S"]), in: state)
        state.publishProduct(kind: "phase_map", displayName: "Phase map", valueUnits: "phase",
                             payload: .rgba(RGBAImage(width: 4, height: 4, rgba: [UInt8](repeating: 90, count: 64))))
        let shown = try XCTUnwrap(state.displayedProduct)
        XCTAssertNil(state.resultFigureLegend(for: shown))
        XCTAssertEqual(try state.resultExportImage(scale: 1).image.width, 2 * Self.margin + 512)
    }
}
