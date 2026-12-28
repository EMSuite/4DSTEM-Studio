//
//  ScientificHistoryPlot.swift
//  A small plot of a value over the iterations of a reconstruction.
//

import ShellControls
import ShellInspector
import ShellLayout
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import CuboPhase
import DSTEMCore
import DSTEMSession
#endif

// MARK: - Diagnostic history plot

/// Compact interactive plot for a retained analysis history — the alignment
/// mismatch, the ptychography error, the position-correction score.
///
/// Scientific drawing, so it draws: dragging selects an existing finite
/// sample, and gaps stay visible where a sample is not finite (or not
/// positive on a log scale) rather than being interpolated over. The geometry
/// itself is `Core`'s `ScientificSeriesGeometry`, so what is plotted is
/// decided outside the view. Its one height comes from `LayoutPolicy`.
struct ScientificHistoryPlot: View {
    let title: String
    let values: [Float]
    var scale: ScientificSeriesScale = .linear
    /// What one sample is (the x axis): "iteration", "alignment iteration".
    var xName = "iteration"
    @State private var selectedIndex: Int?

    private var geometry: ScientificSeriesGeometry {
        ScientificSeriesGeometry.make(values: values, scale: scale)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.caption)
                Spacer()
                Text(selectionLabel)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                Canvas { context, size in
                    let inset = CGRect(x: 3, y: 3, width: max(0, size.width - 6),
                                       height: max(0, size.height - 6))
                    for fraction in [0.0, 0.5, 1.0] {
                        let y = inset.maxY - inset.height * fraction
                        context.stroke(Path { path in
                            path.move(to: CGPoint(x: inset.minX, y: y))
                            path.addLine(to: CGPoint(x: inset.maxX, y: y))
                        }, with: .color(.secondary.opacity(0.15)), lineWidth: 0.5)
                    }
                    for segment in geometry.segments where !segment.isEmpty {
                        let path = Path { path in
                            for (offset, point) in segment.enumerated() {
                                let mapped = CGPoint(
                                    x: inset.minX + inset.width * point.x,
                                    y: inset.maxY - inset.height * point.y
                                )
                                offset == 0 ? path.move(to: mapped) : path.addLine(to: mapped)
                            }
                        }
                        context.stroke(path, with: .style(PlotInk.measured), lineWidth: 1.5)
                    }
                    if let point = geometry.point(at: effectiveSelection) {
                        let center = CGPoint(x: inset.minX + inset.width * point.x,
                                             y: inset.maxY - inset.height * point.y)
                        context.fill(
                            Path(ellipseIn: CGRect(x: center.x - 3, y: center.y - 3,
                                                   width: 6, height: 6)),
                            with: .style(PlotInk.measured)
                        )
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    let x = min(1, max(0, value.location.x / max(1, proxy.size.width)))
                    selectedIndex = geometry.nearestIndex(toUnitX: x)
                })
            }
            .frame(height: LayoutPolicy.diagnosticPlotHeight)
            // Full keyboard access: Tab to the plot (the system focus ring shows), Left / Right step the selected sample, as the
            // VoiceOver adjustable action below does. A held key repeats.
            .focusable()
            .onKeyPress(phases: [.down, .repeat]) { press in
                switch press.key {
                case .leftArrow: return stepSelection(by: -1)
                case .rightArrow: return stepSelection(by: 1)
                default: return .ignored
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(selectionLabel)
            .accessibilityHint("Adjust to inspect finite samples")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: _ = stepSelection(by: 1)
                case .decrement: _ = stepSelection(by: -1)
                @unknown default: break
                }
            }
            // The axes in words, under the plot: the y range of the finite samples (the plot's bottom and top) and the x name.
            HStack(spacing: 8) {
                Text(HistoryAxisText.yRange(geometry, scale: scale) ?? "No finite samples")
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 4)
                Text(HistoryAxisText.xCount(geometry.points.count, name: xName))
                    .lineLimit(1)
                    .fixedSize()
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("history.axes")
        }
        .onChange(of: values) { selectedIndex = nil }
    }

    private var effectiveSelection: Int? { selectedIndex ?? geometry.points.last?.index }

    /// Move the selection by one finite sample; `.ignored` when the plot has none (the key then passes on).
    private func stepSelection(by offset: Int) -> KeyPress.Result {
        guard let next = RoomAccessibilityText.steppedSample(
            finiteIndices: geometry.points.map(\.index), current: effectiveSelection, offset: offset) else { return .ignored }
        selectedIndex = next
        return .handled
    }

    private var selectionLabel: String {
        guard let point = geometry.point(at: effectiveSelection) else { return "No finite samples" }
        return "#\(point.index)  \(String(format: "%.5g", locale: .autoupdatingCurrent, point.value))"
    }
}

/// The history plot's axes as words: the y range (the plot spans the finite samples' minimum to maximum, on a log scale of their
/// log) and what the x axis counts. Pure, so a test pins the numbers; the plot only prints them.
nonisolated enum HistoryAxisText {
    /// "0.0021 – 0.84 · log scale", or nil when no sample is finite (and positive, on a log scale).
    static func yRange(_ geometry: ScientificSeriesGeometry, scale: ScientificSeriesScale) -> String? {
        let values = geometry.points.map(\.value)
        guard let low = values.min(), let high = values.max() else { return nil }
        let range = "\(String(format: "%.3g", locale: .autoupdatingCurrent, low)) – \(String(format: "%.3g", locale: .autoupdatingCurrent, high))"
        return scale == .logarithmic ? "\(range) · log scale" : "\(range) · linear"
    }

    /// "42 iterations", "1 iteration" (the samples plotted, gaps not counted).
    static func xCount(_ count: Int, name: String) -> String {
        "\(count) \(name)\(count == 1 ? "" : "s")"
    }
}
