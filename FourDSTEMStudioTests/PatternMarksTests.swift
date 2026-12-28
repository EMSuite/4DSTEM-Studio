//
//  PatternMarksTests.swift
//  Tier 2 (drawing policy; no number): which mark a disk of the pattern gets, where it stands at any zoom, which marks tell apart what the fit
//  explains and what the calibration found, and that the key names every one of them at any width.
//

import DiffractoOrientation
import DSTEMCore
import ShellControls
import SwiftUI
import XCTest
@testable import FourDSTEMStudio

@MainActor
final class PatternMarksTests: XCTestCase {
    private let box = CGSize(width: 320, height: 256)

    private func placement(zoom: CGFloat = 1, offset: CGSize = .zero) -> PatternPlacement {
        PatternPlacement(patternWidth: 80, patternHeight: 64, box: box, zoom: zoom, offset: offset)
    }

    // MARK: where

    /// The marks are laid out in screen points, not scaled with the picture, so they must take the image's own map: enlarged about the middle
    /// of the box, then moved. Mutation: the zoom about the corner, or the offset scaled with it - red.
    func testAMarkStandsWhereTheZoomedPictureShowsItsPixel() {
        XCTAssertEqual(placement().point(30, 34), CGPoint(x: 122, y: 138), "at the fit: pixel (30, 34)'s centre, 4 points a pixel")
        XCTAssertEqual(placement(zoom: 8).placed(CGPoint(x: 160, y: 128)), CGPoint(x: 160, y: 128), "the middle stays")
        XCTAssertEqual(placement(zoom: 4, offset: CGSize(width: 10, height: -6)).point(30, 34),
                       CGPoint(x: 160 + (122 - 160) * 4 + 10, y: 128 + (138 - 128) * 4 - 6))
    }

    func testARingGrowsWithThePictureAndNeedsAProbe() {
        XCTAssertEqual(placement().radius(2.5), 10)
        XCTAssertEqual(placement(zoom: 4).radius(2.5), 40, "the disk's own size on the enlarged pattern")
        XCTAssertNil(placement().radius(nil), "no probe kernel: no radius to claim")
    }

    // MARK: which mark

    /// A ring of a point's radius would look like the dot of a predicted disk. Mutation: the guard dropped, or `>` for `>=` - red.
    func testADiskTooSmallForARingIsMarkedAtItsCentre() {
        XCTAssertEqual(PatternMarks.ring(3), 3)
        XCTAssertNil(PatternMarks.ring(2.9))
        XCTAssertNil(PatternMarks.ring(nil))
        XCTAssertEqual(PatternMarks.spokenDisks(count: 4, hasProbe: true, ringed: true), "4 detected disks at the probe radius")
        XCTAssertTrue(PatternMarks.spokenDisks(count: 4, hasProbe: true, ringed: false).contains("zoom in"))
        XCTAssertTrue(PatternMarks.spokenDisks(count: 4, hasProbe: false, ringed: false).contains("no probe kernel"))
    }

    /// The cross says where, not how large, and leaves the pixel under it in sight. Mutation: arms through the middle - red.
    func testTheOutlineIsARingOrACrossWithAFreeMiddle() {
        let middle = CGPoint(x: 50, y: 40)
        let ring = PatternMarks.outline(at: [middle], radius: 12).boundingRect
        XCTAssertEqual(ring.midX, 50, accuracy: 1e-6); XCTAssertEqual(ring.midY, 40, accuracy: 1e-6)
        XCTAssertEqual(ring.width, 24, accuracy: 1e-6); XCTAssertEqual(ring.height, 24, accuracy: 1e-6)
        let cross = PatternMarks.outline(at: [middle], radius: nil)
        XCTAssertEqual(cross.boundingRect.width, 2 * PatternMarks.centreReach, accuracy: 1e-6)
        let ink = cross.strokedPath(StrokeStyle(lineWidth: PictureLook.markWidth + 2 * PictureLook.edge))
        XCTAssertFalse(ink.contains(middle))
        XCTAssertTrue(ink.contains(CGPoint(x: 56, y: 40)))
    }

    /// What the reader checks a fit for: a disk it explains has a dot in its ring, one it does not reach has none, and a dot alone is a disk that
    /// was not found. Mutation: the dot left out where a disk is found (an explained disk then looks like any other) - red.
    func testAnExplainedDiskHasADotInItsRing() throws {
        let explained = FitOverlays.Marker(x: 20, y: 20, weight: 1), missing = FitOverlays.Marker(x: 60, y: 44, weight: 1)
        let picture = try Pixels(PatternFitOverlay(
            strain: nil, template: FitOverlays.TemplateOverlay(originX: 40, originY: 32, predicted: [explained, missing], reliability: 0.8, score: 0.5),
            originPoint: nil, ellipse: [],
            measuredPeaks: [BraggPeak(x: 20, y: 20, intensity: 1), BraggPeak(x: 60, y: 12, intensity: 1)],
            probeRadius: 2.5, placement: placement()), size: box)
        let place = placement()
        XCTAssertGreaterThan(picture.at(place.point(20, 20)).blue, 150, "found where the fit puts it: a dot in the ring")
        XCTAssertLessThan(picture.at(place.point(60, 12)).blue, 30, "found, and not where the fit puts a disk: the ring alone")
        XCTAssertGreaterThan(picture.at(place.point(60, 44)).blue, 150, "not found: the dot alone")
        XCTAssertGreaterThan(picture.at(CGPoint(x: place.point(60, 12).x + 10, y: place.point(60, 12).y)).blue, 150, "the ring, at the probe radius")
    }

    /// The claim of a phase map is the one place where the app decides that nothing explains a disk, and it takes the suite's mark for it.
    func testOnlyAClaimCallsADiskUnexplained() {
        let mark = ClaimMark.mark(for: .unexplained, matrixPhaseIndex: 0)
        XCTAssertEqual(mark.color, MarkInk.unexplained.color)
        XCTAssertFalse(mark.dash.isEmpty, "told apart without its colour")
        for claim in [PhaseDiskClaim.matrix, .phase(1), .notMatched] {
            XCTAssertTrue(ClaimMark.mark(for: claim, matrixPhaseIndex: 0).dash.isEmpty, "\(claim)")
        }
        XCTAssertGreaterThan(ClaimMark.mark(for: .phase(1), matrixPhaseIndex: 0).width, ClaimMark.matrix.width, "a phase's rings stand out")
        XCTAssertFalse(ClaimMark.notMatched.edged, "a disk the map never judged stays behind the others")
    }

    // MARK: the key

    /// An entry goes whole, the least needed first, then the key itself. Mutation: the last entry always first, or a cut word - red.
    func testANarrowKeyGivesUpWholeEntries() {
        let entries = PhaseClaimKey.entries(
            claims: [.matrix, .phase(1), .unexplained, .phase(1), .notMatched, .phase(2)], phaseNames: ["Al", "θ′", "S"], matrixPhaseIndex: 0)
        XCTAssertEqual(entries.map(\.text), ["θ′ · 2", "S · 1", "Al (matrix) · 1", "Unexplained · 1", "Not matched (direct beam / range) · 1"])
        XCTAssertEqual(PatternKeyEntry.levels(entries).map { $0.map(\.text) }, [
            ["θ′ · 2", "S · 1", "Al (matrix) · 1", "Unexplained · 1", "Not matched (direct beam / range) · 1"],
            ["θ′ · 2", "S · 1", "Al (matrix) · 1", "Unexplained · 1"],
            ["θ′ · 2", "S · 1", "Unexplained · 1"],
            ["θ′ · 2", "S · 1"],
            ["θ′ · 2"],
            [],
        ])
        XCTAssertEqual(PatternKeyEntry.spoken(entries), "θ′ 2, S 1, Al (matrix) 1, Unexplained 1, Not matched (direct beam / range) 1")
        XCTAssertEqual(PatternKeyEntry.levels([]), [[]])
    }

    func testTheKeyShowsTheMarkThatIsDrawn() {
        XCTAssertEqual(PatternKeyEntry.disks(detected: true, ringed: true, labels: false).map(\.sample), [.disk])
        XCTAssertEqual(PatternKeyEntry.disks(detected: true, ringed: false, labels: true).map(\.sample), [.diskCentre, .label])
        XCTAssertEqual(PatternKeyEntry.disks(detected: false, ringed: true, labels: false), [])
        let origin = PatternFitOverlay.key(strain: nil, template: nil, originPoint: (x: 1, y: 2), ellipse: [])
        XCTAssertEqual(origin.map(\.sample), [.origin])
    }

    /// The key and the colour bar leave the picture where the pane has free ground under it, the bar (the higher) only where it fits too.
    func testWhatStandsUnderThePictureFollowsTheFreeGround() {
        func ground(_ free: CGFloat) -> PatternGround { .under(box, in: CGSize(width: 400, height: box.height + 2 * (free + PatternGround.gap))) }
        XCTAssertEqual(ground(PatternGround.colorbarHeight), .keyAndColorbar)
        XCTAssertEqual(ground(PatternGround.colorbarHeight - 1), .key)
        XCTAssertEqual(ground(PatternGround.keyHeight), .key)
        XCTAssertEqual(ground(PatternGround.keyHeight - 1), PatternGround.none)
        XCTAssertEqual(PatternGround.under(box, in: box), PatternGround.none, "a picture that fills the pane keeps them on it")
    }
}

/// A view drawn on black, or a picture, and the colour at a point of it.
@MainActor
private struct Pixels {
    private let width: Int, height: Int, scale: CGFloat
    private let bytes: [UInt8]

    init(_ view: some View, size: CGSize) throws {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height).background(Color.black))
        renderer.scale = 2
        try self.init(XCTUnwrap(renderer.cgImage), scale: 2)
    }

    init(_ image: CGImage, scale: CGFloat) throws {
        width = image.width; height = image.height; self.scale = scale
        var bytes = [UInt8](repeating: 0, count: 4 * image.width * image.height)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: 4 * image.width, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard drawn else { throw CocoaError(.featureUnsupported) }
        self.bytes = bytes
    }

    /// The colour at a point, from the top left.
    func at(_ point: CGPoint) -> (red: Int, green: Int, blue: Int) {
        let x = min(max(Int(point.x * scale), 0), width - 1), y = min(max(Int(point.y * scale), 0), height - 1)
        let start = 4 * (y * width + x)
        return (Int(bytes[start]), Int(bytes[start + 1]), Int(bytes[start + 2]))
    }

    /// The box round everything brighter than `minimum` in the blue of a found disk.
    func inked(minimum: Int) -> CGRect {
        var box = CGRect.null
        for y in 0..<height { for x in 0..<width where Int(bytes[4 * (y * width + x) + 2]) > minimum {
            box = box.union(CGRect(x: x, y: y, width: 1, height: 1))
        } }
        return box
    }
}
