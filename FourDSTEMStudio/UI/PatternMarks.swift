//
//  PatternMarks.swift
//  The marks on the diffraction pattern: where a detector point stands in the pane, and which mark it gets. `PatternKey` names them.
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
    /// What the calibration found, the origin and the ellipse: white, because the yellow is the detector's, whose own centre and circle can
    /// stand on the same place.
    static let calibrationInk = Color.white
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
    static func outline(at points: [CGPoint], radius: CGFloat?, reach: CGFloat = centreReach) -> Path {
        Path { path in
            for p in points {
                if let radius {
                    path.addEllipse(in: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius))
                } else {
                    for (x, y) in [(1, 0), (-1, 0), (0, 1), (0, -1)] as [(CGFloat, CGFloat)] {
                        path.move(to: CGPoint(x: p.x + x * centreFree, y: p.y + y * centreFree))
                        path.addLine(to: CGPoint(x: p.x + x * reach, y: p.y + y * reach))
                    }
                }
            }
        }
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
