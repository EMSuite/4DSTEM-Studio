//
//  ScientificHistoryPlot.swift
//  A small plot of a value over the iterations of a reconstruction, in the look every plot of the two apps has (ShellControls' `plotAxes`).
//

import Charts
import ShellControls
import ShellInspector
import ShellLayout
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

/// The alignment mismatch, the ptychography error or the position-correction score over the iterations. A click, a drag or the arrow keys
/// pick a sample; its value is read out under the plot. A sample that is not finite is a gap, never a line across.
struct ScientificHistoryPlot: View {
    /// What the curve shows: the vertical axis's name.
    let title: String
    let values: [Float]
    /// `.logarithmic` for a loss: its axis is logarithmic where the loss falls over a decade or more.
    var scale: ScientificSeriesScale = .linear
    /// What one sample is: the horizontal axis's name.
    var xName = "Iteration"
    @State private var selectedIndex: Int?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let history = HistoryCurve(values: values, scale: scale)
        let selected = history.geometry.point(at: selectedIndex ?? history.geometry.points.last?.index)
        VStack(alignment: .leading, spacing: 4) {
            if let selected {
                chart(history, selected: selected)
                Text(reading(selected))
                    .font(PlotLook.numberFont)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            } else {
                Text(title).font(PlotLook.nameFont).foregroundStyle(.secondary)
                InspectorNote("No finite value to draw.")
            }
        }
        .onChange(of: values) { selectedIndex = nil }
    }

    private func chart(_ history: HistoryCurve, selected: ScientificSeriesPoint) -> some View {
        Chart {
            curve(history)
            lone(history)
            pick(selected)
        }
        .plotAxes(x: history.x(xName), y: history.y(title))
        .chartOverlay { chart in
            GeometryReader { space in picker(history, chart: chart, space: space) }
        }
        .frame(height: LayoutPolicy.diagnosticPlotHeight)
        // Full keyboard access: Tab to the plot (the system focus ring shows), Left and Right step the selected sample, as the VoiceOver
        // adjustable action below does. A held key repeats.
        .focusable()
        .onKeyPress(phases: [.down, .repeat]) { press in
            switch press.key {
            case .leftArrow: return step(history, by: -1)
            case .rightArrow: return step(history, by: 1)
            default: return .ignored
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(reading(selected))
        .accessibilityHint("Adjust to inspect finite samples")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: _ = step(history, by: 1)
            case .decrement: _ = step(history, by: -1)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("history.axes")
    }

    // One builder for each kind of mark: Xcode's compiler gives up on all of them in one expression.

    @ChartContentBuilder
    private func curve(_ history: HistoryCurve) -> some ChartContent {
        ForEach(history.lines) { line in part(line) }
    }

    @ChartContentBuilder
    private func part(_ line: HistoryCurve.Line) -> some ChartContent {
        let strong = contrast == .increased
        ForEach(line.samples, id: \.index) { sample in
            LineMark(x: place(sample), y: height(sample), series: .value("Part", line.id)).plotInk(.measured, increasedContrast: strong)
        }
    }

    /// A sample with a gap on both sides has no line to stand on.
    @ChartContentBuilder
    private func lone(_ history: HistoryCurve) -> some ChartContent {
        ForEach(history.lone, id: \.index) { sample in
            PointMark(x: place(sample), y: height(sample)).plotInk(.measured).symbolSize(12)
        }
    }

    @ChartContentBuilder
    private func pick(_ sample: ScientificSeriesPoint) -> some ChartContent {
        PointMark(x: place(sample), y: height(sample)).plotInk(.selected).symbolSize(36)
    }

    private func place(_ sample: ScientificSeriesPoint) -> PlottableValue<Double> { .value(xName, Double(sample.index)) }
    private func height(_ sample: ScientificSeriesPoint) -> PlottableValue<Double> { .value(title, sample.value) }

    private func picker(_ history: HistoryCurve, chart: ChartProxy, space: GeometryProxy) -> some View {
        Rectangle().fill(.clear).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                guard let plot = chart.plotFrame, let index = chart.value(atX: drag.location.x - space[plot].minX, as: Double.self) else { return }
                selectedIndex = history.nearest(to: index)
            })
    }

    /// Moves the selection by one finite sample; `.ignored` when the plot has none (the key then passes on).
    private func step(_ history: HistoryCurve, by offset: Int) -> KeyPress.Result {
        let indices = history.geometry.points.map(\.index)
        guard let next = RoomAccessibilityText.steppedSample(finiteIndices: indices, current: selectedIndex ?? indices.last, offset: offset)
        else { return .ignored }
        selectedIndex = next
        return .handled
    }

    private func reading(_ sample: ScientificSeriesPoint) -> String { "\(xName) \(sample.index): \(ReadingNumber.text(sample.value))" }
}

/// What a history plot draws, worked out before anything is drawn, so a test reads what a person will see.
nonisolated struct HistoryCurve {
    /// A run of samples without a gap.
    struct Line: Identifiable {
        let id: Int
        let samples: [ScientificSeriesPoint]
    }

    let geometry: ScientificSeriesGeometry
    let isLog: Bool
    private let count: Int

    init(values: [Float], scale: ScientificSeriesScale) {
        isLog = scale == .logarithmic && Self.spansADecade(values)
        count = values.count
        geometry = ScientificSeriesGeometry.make(values: values, scale: isLog ? .logarithmic : .linear)
    }

    var lines: [Line] { geometry.segments.enumerated().map { Line(id: $0.offset, samples: $0.element) } }
    var lone: [ScientificSeriesPoint] { geometry.segments.filter { $0.count == 1 }.flatMap { $0 } }

    /// The sample beside the place `index` on the horizontal axis.
    func nearest(to index: Double) -> Int? { geometry.nearestIndex(toUnitX: index / Double(max(count - 1, 1))) }

    /// On a logarithmic axis, over whole decades, a mismatch that goes from 0.084 to 0.061 is a flat line; it gets an axis close around
    /// its values instead.
    private static func spansADecade(_ values: [Float]) -> Bool {
        let sizes = values.filter { $0.isFinite && $0 > 0 }
        guard let low = sizes.min(), let high = sizes.max() else { return false }
        return high >= 10 * low
    }

    /// Whole samples: half an iteration is no place on this axis.
    func x(_ name: String) -> PlotAxis {
        let last = max(count - 1, 1), axis = PlotAxis.spanning(name, 0...Double(last), about: 4)
        guard axis.ticks.contains(where: { $0.value != $0.value.rounded() }) else { return axis }
        return PlotAxis(name: name, domain: axis.domain, ticks: (0...last).map { PlotAxis.Tick(Double($0), label: "\($0)") })
    }

    func y(_ name: String) -> PlotAxis {
        let values = geometry.points.map(\.value)
        return isLog ? .log(name, values, about: 4) : .fitting(name, values, includesZero: false, about: 4)
    }
}
