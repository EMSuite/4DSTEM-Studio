//
//  PatternKey.swift
//  The key of the marks on the diffraction pattern: its entries, where it stands, and how its rows are laid out.
//

import ShellControls
import SwiftUI

// MARK: - Entries

/// One entry of the pattern's key: a mark as the pattern shows it, and its words.
nonisolated struct PatternKeyEntry: Equatable, Sendable {
    nonisolated enum Sample: Equatable, Sendable {
        /// Words alone.
        case none
        case disk, diskCentre, predicted, label
        case fittedVector, referenceVector, ellipse, origin
        /// A disk of a phase map: its ring, or the cross of a disk that is marked at its centre.
        case claim(ClaimMark, ringed: Bool)
    }

    let sample: Sample
    let text: String

    /// The whole key in words, for VoiceOver.
    static func spoken(_ entries: [PatternKeyEntry]) -> String {
        entries.map { $0.text.replacingOccurrences(of: " · ", with: " ") }.joined(separator: ", ")
    }

    /// The Disks task's key: the detected disks, and the reader's own labels where there are some.
    static func disks(detected: Bool, ringed: Bool, labels: Bool) -> [PatternKeyEntry] {
        (detected ? [PatternKeyEntry(sample: ringed ? .disk : .diskCentre, text: "detected disk")] : [])
            + (labels ? [PatternKeyEntry(sample: .label, text: "your label")] : [])
    }
}

// MARK: - Where it stands

/// What stands on the free ground under the picture, by its height: the colour bar, always at the same place, and the key of the marks below
/// it. Where only one of them fits it is the key, because the bar covers less of the picture. What finds no room stands on the picture. The
/// picture's own size and place never change for them.
nonisolated struct PatternGround: Equatable {
    var bar: Bool
    var key: Bool

    /// The gap between the picture and what stands under it, and between the bar and the key.
    static let gap: CGFloat = 6
    static let between: CGFloat = 8
    /// The bar's plate: the colours, their ticks, the numbers and the unit. Kept whole for a bar with its unit between the numbers, which is
    /// one line lower: a pattern a million counts bright writes a power of ten under them, and the key below stays where it is.
    static let colorbarHeight: CGFloat = 52

    /// How far the bar's place under the picture is from the footer's lower right corner, where the bar is built.
    var barFromFooter: CGSize {
        bar ? CGSize(width: MapKeysPlacement.footerInset, height: MapKeysPlacement.footerInset + Self.gap + Self.colorbarHeight) : .zero
    }
    /// How far the key stands from the picture, below the bar where that is there too.
    var keyFromPicture: CGFloat { Self.gap + (bar ? Self.colorbarHeight + Self.between : 0) }

    /// `keyHeight` is the height of everything the key can say in this task (0 without marks), not of what it says now: a step to another scan
    /// position changes the words, and must not move the bar or the key.
    static func under(_ box: CGSize, in available: CGSize, keyHeight: CGFloat) -> PatternGround {
        let free = (available.height - box.height) / 2 - gap
        guard keyHeight > 0 else { return PatternGround(bar: colorbarHeight <= free, key: false) }
        if colorbarHeight + between + keyHeight <= free { return PatternGround(bar: true, key: true) }
        if keyHeight <= free { return PatternGround(bar: false, key: true) }
        return PatternGround(bar: colorbarHeight <= free, key: false)
    }
}

// MARK: - How it is laid out

/// The entries of the key, each of them whole: side by side with a new row where the next one has no room, or one below the other. An entry
/// wider than the room takes all of it and breaks its words into lines, so a name is never cut and never left out.
struct PatternKeyRows: Layout {
    /// One entry a row: the plate on the picture.
    var stacked = false

    nonisolated static let between: CGFloat = 14
    nonisolated static let line: CGFloat = 4
    /// The height of one row, until the key is measured.
    nonisolated static let oneRow: CGFloat = 16

    /// Where each entry stands in rows of `width`, and how large they are together.
    nonisolated static func arrange(_ sizes: [CGSize], in width: CGFloat, stacked: Bool) -> (places: [CGPoint], size: CGSize) {
        var places: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for size in sizes {
            // Half a point of tolerance: the width comes back rounded to the screen's pixels.
            if !places.isEmpty, stacked || x + size.width > width + 0.5 {
                y += row + line
                x = 0
                row = 0
            }
            places.append(CGPoint(x: x, y: y))
            widest = max(widest, x + size.width)
            x += size.width + between
            row = max(row, size.height)
        }
        return (places, CGSize(width: widest, height: y + row))
    }

    private func sizes(_ subviews: Subviews, in width: CGFloat) -> [CGSize] {
        subviews.map { entry in
            let whole = entry.sizeThatFits(.unspecified)
            return whole.width <= width ? whole : entry.sizeThatFits(ProposedViewSize(width: width, height: nil))
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        return Self.arrange(sizes(subviews, in: width), in: width, stacked: stacked).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = proposal.width ?? .infinity
        let sizes = sizes(subviews, in: width)
        let places = Self.arrange(sizes, in: width, stacked: stacked).places
        for (index, entry) in subviews.enumerated() {
            entry.place(at: CGPoint(x: bounds.minX + places[index].x, y: bounds.minY + places[index].y), proposal: ProposedViewSize(sizes[index]))
        }
    }
}

/// The key of the marks: under the picture rows as wide as the picture, in the window's own colours; on the picture a plate with one row an
/// entry. The marks' own views speak the words, so the key is silent.
struct PatternKey: View {
    let entries: [PatternKeyEntry]
    let onPicture: Bool

    var body: some View {
        if onPicture {
            rows.picturePlate().allowsHitTesting(false).accessibilityHidden(true)
        } else {
            rows.font(.callout).foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }

    private var rows: some View {
        PatternKeyRows(stacked: onPicture) {
            ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if entry.sample != .none {
                        // The mark's middle at the middle of the first line's letters.
                        PatternKeySample(sample: entry.sample).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                    }
                    Text(entry.text).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// The mark of one entry, drawn as on the pattern. Every one has the marks' dark edge here, the faintest too: it has to show on the window's
/// light ground.
private struct PatternKeySample: View {
    let sample: PatternKeyEntry.Sample
    private static let side: CGFloat = 16

    var body: some View {
        Canvas { context, size in
            let middle = CGPoint(x: size.width / 2, y: size.height / 2)
            let low = CGPoint(x: 2.5, y: size.height - 4), high = CGPoint(x: size.width - 2.5, y: 4)
            switch sample {
            case .none: break
            case .disk: context.drawSpots(.found, at: [middle], radius: 5.5)
            case .diskCentre: context.drawPoint(at: middle, color: SpotMark.found.ink.color, reach: 7)
            case .predicted: context.drawSpots(.predicted, at: [middle])
            case .label: context.drawPoint(at: middle, reach: 7)
            case .fittedVector: context.drawFittedVector(from: low, to: high, head: 6)
            case .referenceVector: context.drawReferenceVector(from: low, to: high)
            case .ellipse:
                context.strokeOnPicture(Path(ellipseIn: CGRect(x: 2, y: 4, width: size.width - 4, height: size.height - 8)),
                                        with: PatternMarks.calibrationInk)
            case .origin: context.drawPoint(at: middle, color: PatternMarks.calibrationInk, reach: 7)
            case .claim(var mark, let ringed):
                mark.edged = true
                context.drawClaim(mark, at: [middle], radius: ringed ? 5.5 : nil, reach: 7)
            }
        }
        .frame(width: Self.side, height: Self.side)
        .pictureMarks()
        .accessibilityHidden(true)
    }
}
