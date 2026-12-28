//
//  PatternMarks.swift
//  The marks on the diffraction pattern: where a detector point stands in the pane, which mark it gets, and the key that names the marks.
//

import Foundation
import ShellControls
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

// MARK: - Where a mark stands

/// Where the pattern's points stand in the pane: the pattern fitted into `box`, enlarged by `zoom` about the box's middle and moved by
/// `offset`, which is the map the image's shader applies. The marks are laid out in screen points through it and not scaled with the
/// picture, so a line is as wide and as sharp at ×16 as at the fit. Only what the pointer drags (the virtual detector) stays in the zoomed
/// layer.
nonisolated struct PatternPlacement: Equatable, Sendable {
    var patternWidth: Int
    var patternHeight: Int
    var box: CGSize
    var zoom: CGFloat = 1
    var offset: CGSize = .zero

    /// A point of the unzoomed box, on screen.
    func placed(_ point: CGPoint) -> CGPoint {
        let middle = CGPoint(x: box.width / 2, y: box.height / 2)
        return CGPoint(x: middle.x + (point.x - middle.x) * zoom + offset.width,
                       y: middle.y + (point.y - middle.y) * zoom + offset.height)
    }

    /// The centre of detector pixel (x, y), on screen.
    func point(_ x: Float, _ y: Float) -> CGPoint {
        placed(PeakOverlayGeometry.center(x: x, y: y, patternWidth: patternWidth, patternHeight: patternHeight, box: box))
    }

    /// The probe's radius on screen; nil without a probe kernel.
    func radius(_ probeRadius: Float?) -> CGFloat? {
        PeakOverlayGeometry.radius(probeRadius: probeRadius, patternWidth: patternWidth, patternHeight: patternHeight, box: box).map { $0 * zoom }
    }
}

// MARK: - Which mark

/// The policy of the pattern's marks, and the shapes that EMSuiteUI has no mark for. The pane and the exported figures
/// (`FigureRendering.drawPeaks`) take the same.
nonisolated enum PatternMarks {
    /// The smallest ring that still reads as one. A disk that is smaller on screen is marked at its centre, as one without a probe kernel is:
    /// a ring of a point's radius would look like the dot of a predicted disk.
    static let smallestRing: CGFloat = 3
    /// The cross that marks a disk at its centre: from the free middle to the end of an arm, in screen points. It says where, never how large.
    static let centreFree: CGFloat = 3.2
    static let centreReach: CGFloat = 8
    /// The fitted or the measured origin.
    static let originReach: CGFloat = 9
    /// The reference lattice: a broad pale band the fitted arrow lies on, so that a strain or a rotation of a few per cent shows beside it.
    static let referenceWidth: CGFloat = 5
    static let referenceOpacity = 0.5
    static let arrowHead: CGFloat = 8
    /// An annulus the reader is setting: paler than a measurement, stronger than a guide.
    static let editedOpacity = 0.8

    /// The radius a disk's ring is drawn with; nil where the disk is marked at its centre.
    static func ring(_ radius: CGFloat?) -> CGFloat? { radius.flatMap { $0 >= smallestRing ? $0 : nil } }

    /// The disks' outlines: a ring round each at `radius`, or a cross with a free middle where there is none to draw. One path for all of
    /// them: a pattern can hold hundreds (#304).
    static func outline(at points: [CGPoint], radius: CGFloat?) -> Path {
        Path { path in
            for p in points {
                if let radius {
                    path.addEllipse(in: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius))
                } else {
                    for (x, y) in [(1, 0), (-1, 0), (0, 1), (0, -1)] as [(CGFloat, CGFloat)] {
                        path.move(to: CGPoint(x: p.x + x * centreFree, y: p.y + y * centreFree))
                        path.addLine(to: CGPoint(x: p.x + x * centreReach, y: p.y + y * centreReach))
                    }
                }
            }
        }
    }

    /// Which of the predicted places get their dot: those no found disk stands on. Where a disk is found at its predicted place the ring says
    /// both; a dot beside a ring, or alone, is what the reader has to look at.
    static func shownPredictions(_ predicted: [CGPoint], found: [CGPoint]) -> [Int] {
        predicted.indices.filter { i in found.allSatisfy { SpotMark.showsPrediction(predicted[i], foundAt: $0) } }
    }

    static func spokenDisks(count: Int, hasProbe: Bool, ringed: Bool) -> String {
        if !hasProbe { return "\(count) detected peaks, marked at their centres; no probe kernel, so no disk radius is drawn" }
        return ringed ? "\(count) detected disks at the probe radius"
            : "\(count) detected disks, marked at their centres; zoom in to see them at the probe radius"
    }

    /// An arrow from `from` to `to`: the shaft and two strokes back from the tip.
    static func arrow(from: CGPoint, to: CGPoint, head: CGFloat = arrowHead) -> Path {
        Path { path in
            path.move(to: from)
            path.addLine(to: to)
            let angle = atan2(to.y - from.y, to.x - from.x)
            for side in [CGFloat(1), -1] {
                let back = angle + .pi + side * 0.45
                path.move(to: to)
                path.addLine(to: CGPoint(x: to.x + head * cos(back), y: to.y + head * sin(back)))
            }
        }
    }
}

extension GraphicsContext {
    /// A vector of the fitted lattice.
    func drawFittedVector(from: CGPoint, to: CGPoint, head: CGFloat = PatternMarks.arrowHead) {
        strokeOnPicture(PatternMarks.arrow(from: from, to: to, head: head), with: MarkInk.measure.color, cap: .round)
    }

    /// The same vector of the reference lattice, drawn before the fitted one.
    func drawReferenceVector(from: CGPoint, to: CGPoint) {
        let line = Path { $0.move(to: from); $0.addLine(to: to) }
        strokeOnPicture(line, with: .white.opacity(PatternMarks.referenceOpacity), width: PatternMarks.referenceWidth, cap: .round)
    }
}

// MARK: - The detected disks and the reader's labels

/// The detected disks of the pattern on screen (Disks task).
struct DetectedDisksOverlay: View {
    let peaks: [BraggPeak]
    /// nil when no probe kernel exists: the disks are then marked at their centres, not ringed.
    let probeRadius: Float?
    let placement: PatternPlacement

    var body: some View {
        let radius = placement.radius(probeRadius)
        let ring = PatternMarks.ring(radius)
        let marks = PatternMarks.outline(at: peaks.map { placement.point($0.x, $0.y) }, radius: ring)
        Canvas { context, _ in
            context.strokeOnPicture(marks, with: SpotMark.found.ink.color, cap: .round)
        }
        .pictureMarks()
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PatternMarks.spokenDisks(count: peaks.count, hasProbe: radius != nil, ringed: ring != nil))
    }
}

/// The disk centres the reader clicked: the cross of a reading, in the ink of what the reader measures, so a labelled centre is never taken
/// for a detected one. Centres are stored as (row, col) = (y, x) in detector pixels.
struct DiskLabelOverlay: View {
    let centres: [DiskCentreLabelStore.Centre]
    let placement: PatternPlacement

    var body: some View {
        let points = centres.map { placement.point($0.col, $0.row) }
        Canvas { context, _ in
            for point in points { context.drawPoint(at: point) }
        }
        .pictureMarks()
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(centres.count) hand-clicked disk-centre labels at this scan position")
    }
}

// MARK: - The key

/// One entry of the pattern's key: a mark as the pattern shows it, and its words.
nonisolated struct PatternKeyEntry: Equatable, Sendable {
    nonisolated enum Sample: Equatable, Sendable {
        /// Words alone.
        case none
        case disk, diskCentre, predicted, label
        case fittedVector, referenceVector, ellipse, origin
        case claim(ClaimMark)
    }

    let sample: Sample
    let text: String
    /// How long the entry stays when the key gets narrow: the lowest goes first.
    let weight: Int

    /// The key at each length, the longest first: the entry of the lowest weight goes, the last of equals; then no key at all. An entry goes
    /// whole, never a cut word.
    static func levels(_ entries: [PatternKeyEntry]) -> [[PatternKeyEntry]] {
        var out = [entries]
        while let last = out.last, let least = last.map(\.weight).min(), let index = last.lastIndex(where: { $0.weight == least }) {
            var shorter = last
            shorter.remove(at: index)
            out.append(shorter)
        }
        return out
    }

    /// The whole key in words, for the tooltip and VoiceOver.
    static func spoken(_ entries: [PatternKeyEntry]) -> String {
        entries.map { $0.text.replacingOccurrences(of: " · ", with: " ") }.joined(separator: ", ")
    }

    /// The Disks task's key: the detected disks, and the reader's own labels where there are some.
    static func disks(detected: Bool, ringed: Bool, labels: Bool) -> [PatternKeyEntry] {
        (detected ? [PatternKeyEntry(sample: ringed ? .disk : .diskCentre, text: "detected disk", weight: 0)] : [])
            + (labels ? [PatternKeyEntry(sample: .label, text: "your label", weight: 1)] : [])
    }
}

/// What stands on the free ground under the picture, by its height: the key, and with it the colour bar where that fits too. A pane without
/// the room keeps both on the picture. The picture's own size and place never change for them.
nonisolated enum PatternGround: Equatable {
    case none, key, keyAndColorbar

    /// The gap between the picture and what stands under it.
    static let gap: CGFloat = 6
    static let keyHeight: CGFloat = 22
    static let colorbarHeight: CGFloat = 40

    static func under(_ box: CGSize, in available: CGSize) -> PatternGround {
        let free = (available.height - box.height) / 2 - gap
        return free >= colorbarHeight ? .keyAndColorbar : free >= keyHeight ? .key : .none
    }
}

/// The key of the marks: under the picture one row in the window's own colours, which gives up whole entries when it is narrow; on the picture
/// a plate with one row an entry. The marks' own views speak the words, so the key is silent.
struct PatternKey: View {
    let entries: [PatternKeyEntry]
    let onPicture: Bool

    var body: some View {
        if onPicture {
            VStack(alignment: .leading, spacing: 3) { rows(entries) }
                .fixedSize()
                .picturePlate()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            ViewThatFits(in: .horizontal) {
                ForEach(Array(PatternKeyEntry.levels(entries).enumerated()), id: \.offset) { _, level in
                    HStack(spacing: 14) { rows(level) }.fixedSize()
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .help(PatternKeyEntry.spoken(entries))
            .accessibilityHidden(true)
        }
    }

    private func rows(_ entries: [PatternKeyEntry]) -> some View {
        ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
            HStack(spacing: 5) {
                if entry.sample != .none { PatternKeySample(sample: entry.sample) }
                Text(entry.text).lineLimit(1)
            }
        }
    }
}

/// The mark of one entry, drawn as on the pattern.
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
                context.strokeOnPicture(Path(ellipseIn: CGRect(x: 2, y: 4, width: size.width - 4, height: size.height - 8)), with: MarkInk.measure.color)
            case .origin: context.drawPoint(at: middle, color: .white, reach: 7)
            case .claim(let mark): context.drawClaim(mark, at: [middle], radius: 5.5)
            }
        }
        .frame(width: Self.side, height: Self.side)
        .pictureMarks()
        .accessibilityHidden(true)
    }
}
