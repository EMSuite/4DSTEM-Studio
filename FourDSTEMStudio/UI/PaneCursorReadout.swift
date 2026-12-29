//
//  PaneCursorReadout.swift
//  The value under the pointer, in both panes. The models are separate so that a moving pointer redraws only the readout.
//

import ShellControls
import ShellLayout
import ShellMetal
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DiffractoCore
import DSTEMCore
import DSTEMSession
#endif

// MARK: - Cursor readout

/// The real-space pointer's current sample. A reference, so the pane can hold
/// it without reading it; see `RealSpacePane.cursor`.
@Observable
final class CursorSampleModel {
    var sample: ProductSample?
}

extension ProductSample {
    /// The sample as a header shows it and VoiceOver speaks it: "X 12, Y 4: −1.23 × 10⁻⁶ log intensity". Four significant digits, as the
    /// colour bar and the inspector have: a raw `Float` prints seven, a precision the number does not have.
    var readout: String {
        guard let value else { return "X \(x), Y \(y): no data" }
        return "X \(x), Y \(y): \(ReadingNumber.text(Double(value))) \(ResultWords.unit(units))"
    }
}

/// The header's pointer readout: the only view (besides the accessibility
/// value) that re-evaluates when the pointer moves.
struct CursorReadout: View {
    let model: CursorSampleModel

    var body: some View {
        if let sample = model.sample {
            Text(sample.readout)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .accessibilityIdentifier("result.cursorReadout")
        }
    }
}

/// VoiceOver value of the viewer: the sample under the pointer, else the
/// pane's static description. A modifier so the read happens here, not in the
/// pane's body.
struct CursorAccessibilityValue: ViewModifier {
    let model: CursorSampleModel
    let fallback: String

    func body(content: Content) -> some View {
        content.accessibilityValue(model.sample?.readout ?? fallback)
    }
}

// MARK: - Diffraction cursor readout

/// The diffraction pointer's current sample: a reference, so the pane can hold it without reading it (as `CursorSampleModel`
/// for the real-space pane). `pixel` is the pointer's last pixel, kept so a new pattern under a resting pointer can be re-read;
/// it is not observed.
@Observable
final class DiffractionCursorModel {
    var sample: DiffractionPointerReadout.Sample?
    @ObservationIgnored var pixel: DiffractionPointerReadout.Pixel?

    func clear() {
        pixel = nil
        if sample != nil { sample = nil }
    }

    /// Re-reads the resting pointer's pixel against `basis` — a new Q scale (or origin, or mrad mode) under a pointer that has not
    /// moved must not leave the old q on screen. Nothing when no pointer is on the pattern.
    func refresh(pattern: DiffractionPattern, basis: DiffractionPointerReadout.Basis?) {
        guard let pixel else { return }
        sample = basis.flatMap { DiffractionPointerReadout.sample(at: pixel, in: pattern, basis: $0) }
    }
}

/// The header's pointer readout: the longest of its variants that fits the gap it is laid over, nothing when none does. The only
/// view (besides the accessibility value) that re-evaluates when the pointer moves.
struct DiffractionCursorReadout: View {
    let model: DiffractionCursorModel

    var body: some View {
        if let sample = model.sample {
            let lines = sample.lines()
            ViewThatFits(in: .horizontal) {
                chip(lines.full)
                chip(lines.short)
                chip(lines.minimal)
                EmptyView()
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityLabel(sample.spoken())
            .accessibilityIdentifier("pattern.cursorReadout")
        }
    }

    private func chip(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
    }
}

/// VoiceOver value of the diffraction pane: the pixel under the pointer, else the pane's static description. A modifier so the
/// read happens here, not in the pane's body.
struct DiffractionCursorAccessibilityValue: ViewModifier {
    let model: DiffractionCursorModel
    let fallback: String

    func body(content: Content) -> some View {
        content.accessibilityValue(model.sample?.spoken() ?? fallback)
    }
}
