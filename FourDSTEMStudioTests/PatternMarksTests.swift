//
//  PatternMarksTests.swift
//  Tier 2 (drawing policy; no number): which mark a disk of the pattern gets, where it stands at any zoom, which marks tell apart what the fit
//  explains and what the calibration found, and that the key names every one of them at any width.
//

import DiffractoOrientation
import DSTEMCore
import DSTEMSession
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

    /// The fitted origin and the detector's centre can stand a pixel apart, and so can the fitted ellipse and the detector's edge: what the
    /// calibration found is white, the detector yellow, its centre too, and the annulus of the ellipse fit adds no third cross. Mutation: the
    /// centre's handle white again, the ellipse yellow, or the cross back in the annulus - red.
    func testTheDetectorIsYellowAndTheCalibrationWhite() throws {
        let place = placement()
        let detector = try Pixels(ApertureOverlay(aperture: Aperture(centerX: 40, centerY: 32, inner: 8, outer: 20), shape: .annulus,
                                                  patternWidth: 80, patternHeight: 64, onEdited: { _ in }, onCommit: {}), size: box)
        let arm = CGPoint(x: place.point(40, 32).x, y: place.point(40, 32).y - 6)
        XCTAssertGreaterThan(detector.at(arm).red, 200); XCTAssertLessThan(detector.at(arm).blue, 90, "the centre's cross is the detector's own yellow")

        let ring = (0...72).map { step -> FitOverlays.Marker in
            let angle = Float(step) / 72 * 2 * .pi
            return FitOverlays.Marker(x: 40 + 20 * cos(angle), y: 32 + 20 * sin(angle), weight: 1)
        }
        let found = try Pixels(PatternFitOverlay(strain: nil, template: nil, originPoint: (x: 40, y: 32), ellipse: ring, measuredPeaks: [],
                                                 probeRadius: nil, placement: place), size: box)
        XCTAssertGreaterThan(found.at(arm).blue, 200, "the fitted origin")
        XCTAssertGreaterThan(found.at(place.point(60, 32)).blue, 200, "the fitted ellipse")

        let metrics = try XCTUnwrap(EllipseFitAnnulus.metrics(centerX: 40, centerY: 32, inner: 8, outer: 20, patternWidth: 80, patternHeight: 64, box: box))
        let fit = try Pixels(EllipseFitAnnulusOverlay(metrics: metrics, placement: place, spoken: ""), size: box)
        XCTAssertLessThan(fit.at(arm).blue, 30, "where the fit looks has no cross of its own")
    }

    /// The centre's drag disc is its cross and no more, so it ends before the parked inner handle begins. Mutation: a handle's diameter for its
    /// radius again - red.
    func testTheCentresDragDiscLeavesTheRadiusHandlesFree() {
        let one = ApertureOutline.Strokes(zoom: 1)
        XCTAssertEqual(one.centre, PatternMarks.centreReach)
        XCTAssertEqual(ApertureOutline.Strokes(zoom: 4).centre * 4, one.centre, accuracy: 1e-9, "the same on screen at any zoom")
        XCTAssertLessThan(one.centre, ApertureHandleRules.parkingDiameters * one.handle - one.handle / 2)
    }

    /// An agent judges the probe radius by the circles it sees, so its picture draws every one at its size, the smallest too. Mutation: the
    /// pane's limit of 3 points back in the picture (a cross 16 points wide) - red.
    func testTheAgentsPictureRingsASmallDiskToo() throws {
        func inked(_ probeRadius: Float?) throws -> CGRect {
            let context = try XCTUnwrap(CGContext(data: nil, width: 320, height: 256, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.translateBy(x: 0, y: 256); context.scaleBy(x: 1, y: -1)
            FigureRendering.drawPeaks([BraggPeak(x: 40, y: 32, intensity: 1)], probeRadius: probeRadius, scheme: .dark,
                                      patternWidth: 80, patternHeight: 64, box: box, in: context)
            return try Pixels(XCTUnwrap(context.makeImage()), scale: 1).inked(minimum: 120)
        }
        XCTAssertLessThan(try inked(0.6).width, 9, "2.4 points of radius: a ring")
        XCTAssertGreaterThan(try inked(nil).width, 13, "no probe kernel: a cross at the centre")
        XCTAssertEqual(try inked(5).width, 41, accuracy: 3, "20 points of radius")
    }

    /// The claim of a phase map is the one place where the app decides that nothing explains a disk. Its mark has no phase's colour: the suite's
    /// orange for it is nearly the first phase's. Mutation: `SpotMark.unexplained`'s ink back - red.
    func testOnlyAClaimCallsADiskUnexplained() {
        let mark = ClaimMark.mark(for: .unexplained, matrixPhaseIndex: 0)
        XCTAssertEqual(mark.color, .white)
        for phase in 1...8 {
            let rgb = PhaseMapPresentation.color(phaseIndex: phase, matrixPhaseIndex: 0)
            XCTAssertLessThan(min(rgb.r, rgb.g, rgb.b), 160, "phase \(phase) is a colour, so white is nobody's")
        }
        XCTAssertFalse(mark.dash.isEmpty, "told apart without its colour")
        XCTAssertLessThan(ClaimMark.crossDash.reduce(0, +), PatternMarks.centreReach - PatternMarks.centreFree, "and a cross's arm shows a gap")
        for claim in [PhaseDiskClaim.matrix, .phase(1), .notMatched] {
            XCTAssertTrue(ClaimMark.mark(for: claim, matrixPhaseIndex: 0).dash.isEmpty, "\(claim)")
        }
        XCTAssertGreaterThan(ClaimMark.mark(for: .phase(1), matrixPhaseIndex: 0).width, ClaimMark.matrix.width, "a phase's rings stand out")
        XCTAssertFalse(ClaimMark.notMatched.edged, "a disk the map never judged stays behind the others")
    }

    // MARK: the key

    private let names = ["Al", "θ′", "S"]

    /// Every class is named, whatever room there is. Mutation: an entry left out - red.
    func testTheKeyNamesEveryClassOfDisk() {
        let entries = PhaseClaimKey.entries(
            claims: [.matrix, .phase(1), .unexplained, .phase(1), .notMatched, .phase(2)], phaseNames: names, matrixPhaseIndex: 0)
        XCTAssertEqual(entries.map(\.text), ["θ′ · 2", "S · 1", "Al (matrix) · 1", "Unexplained · 1", "Not matched (direct beam / range) · 1"])
        XCTAssertEqual(PatternKeyEntry.spoken(entries), "θ′ 2, S 1, Al (matrix) 1, Unexplained 1, Not matched (direct beam / range) 1")
    }

    /// The room kept for the key holds what it says at any position, and depends on none. Mutation: the reserve taken from what the key says
    /// now, or without a class - red.
    func testTheRoomForTheKeyHoldsWhatAnyPositionSays() {
        let longest = PhaseClaimKey.longest(phaseNames: names, matrixPhaseIndex: 0, ringed: true)
        XCTAssertEqual(longest.map(\.text), ["θ′ · 88", "S · 88", "Al (matrix) · 88", "Unexplained · 88", "Not matched (direct beam / range) · 88"])
        let strain = { (residual: Float?) in FitOverlays.StrainOverlay(
            originX: 1, originY: 1, predicted: [], localG1: nil, localG2: nil, referenceG1: .init(fromX: 0, fromY: 0, toX: 1, toY: 0),
            referenceG2: .init(fromX: 0, fromY: 0, toX: 0, toY: 1), localResidualPixels: residual) }
        let template = FitOverlays.TemplateOverlay(originX: 1, originY: 1, predicted: [], reliability: 0.31, score: 1)
        for ringed in [true, false] {
            let lattice = PatternFitOverlay.key(strain: strain(0.0312), template: nil, originPoint: nil, ellipse: [], ringed: ringed)
            let match = PatternFitOverlay.key(strain: nil, template: template, originPoint: nil, ellipse: [], ringed: ringed)
            // The same marks and as many letters, from the task alone: a position without a fit or without a match changes neither.
            for (task, now) in [(FitOverlayPresentation.Analysis.strain, lattice), (.acom, match)] {
                let room = PatternFitOverlay.longestKey(task, ringed: ringed)
                XCTAssertEqual(room.map(\.sample), now.map(\.sample)); XCTAssertEqual(room.map(\.text.count), now.map(\.text.count))
            }
        }
        XCTAssertGreaterThan(PatternFitOverlay.longestKey(.strain, ringed: true).count,
                             PatternFitOverlay.key(strain: strain(nil), template: nil, originPoint: nil, ellipse: []).count)
        XCTAssertEqual(PatternFitOverlay.longestKey(nil, ringed: true), [], "no fit on screen")
    }

    /// Entries stand side by side and begin a new row where the next has no room, whole. Mutation: one dropped, or one over the edge - red.
    func testTheKeysRowsHoldEveryEntryInsideThePicture() {
        // A phase map's key in points: θ′, S, the matrix, unexplained, not matched.
        let sizes = [56, 52, 104, 118, 232].map { CGSize(width: $0, height: 16) }
        let usual = PatternKeyRows.arrange(sizes, in: 350, stacked: false)
        XCTAssertEqual(usual.places, [CGPoint(x: 0, y: 0), CGPoint(x: 70, y: 0), CGPoint(x: 136, y: 0), CGPoint(x: 0, y: 20), CGPoint(x: 0, y: 40)])
        XCTAssertEqual(usual.size, CGSize(width: 240, height: 56))
        for width in stride(from: CGFloat(232), through: 700, by: 13) {
            let rows = PatternKeyRows.arrange(sizes, in: width, stacked: false)
            let frames = zip(rows.places, sizes).map { CGRect(origin: $0, size: $1) }
            XCTAssertEqual(frames.count, sizes.count)
            XCTAssertLessThanOrEqual(frames.map(\.maxX).max() ?? 0, width + 0.5, "\(width)")
            XCTAssertEqual(rows.size.height, frames.map(\.maxY).max())
            for (i, one) in frames.enumerated() { for other in frames[(i + 1)...] { XCTAssertFalse(one.intersects(other), "\(width)") } }
        }
        XCTAssertEqual(PatternKeyRows.arrange(sizes, in: 350, stacked: true).places.map(\.y), [0, 20, 40, 60, 80], "on the picture: one a row")
        // A long name took the whole width and broke into two lines: the next entry stands below both.
        XCTAssertEqual(PatternKeyRows.arrange([CGSize(width: 350, height: 31), CGSize(width: 80, height: 16)], in: 350, stacked: false).places[1],
                       CGPoint(x: 0, y: 35))
        XCTAssertEqual(PatternKeyRows.arrange([], in: 350, stacked: false).size, .zero)
    }

    /// The same as drawn: a name longer than the picture is wide goes on in a second line, at every width, and is never cut. Mutation: a line
    /// limit, or `fixedSize()` on the words - red.
    func testALongPhaseNameBreaksIntoLines() throws {
        let long = PhaseClaimKey.entries(claims: [.phase(1)], phaseNames: ["Al", "β″ Mg5Si6 monoclinic, needles along the three ⟨001⟩ of the aluminium matrix"],
                                         matrixPhaseIndex: 0)
        func drawn(_ width: CGFloat, onPicture: Bool) throws -> CGSize {
            let renderer = ImageRenderer(content: PatternKey(entries: long, onPicture: onPicture))
            renderer.proposedSize = ProposedViewSize(width: width, height: nil)
            let image = try XCTUnwrap(renderer.cgImage)
            return CGSize(width: image.width, height: image.height)
        }
        for onPicture in [false, true] {
            let wide = try drawn(900, onPicture: onPicture), usual = try drawn(350, onPicture: onPicture), narrow = try drawn(180, onPicture: onPicture)
            XCTAssertLessThanOrEqual(usual.width, 350); XCTAssertLessThanOrEqual(narrow.width, 180)
            XCTAssertGreaterThan(usual.height, wide.height + 10, "a second line")
            XCTAssertGreaterThan(narrow.height, usual.height + 10, "and a third")
        }
    }

    func testTheKeyShowsTheMarkThatIsDrawn() {
        XCTAssertEqual(PatternKeyEntry.disks(detected: true, ringed: true, labels: false).map(\.sample), [.disk])
        XCTAssertEqual(PatternKeyEntry.disks(detected: true, ringed: false, labels: true).map(\.sample), [.diskCentre, .label])
        XCTAssertEqual(PatternKeyEntry.disks(detected: false, ringed: true, labels: false), [])
        let origin = PatternFitOverlay.key(strain: nil, template: nil, originPoint: (x: 1, y: 2), ellipse: [])
        XCTAssertEqual(origin.map(\.sample), [.origin])
        for ringed in [true, false] {
            let claims = PhaseClaimKey.entries(claims: [.unexplained], phaseNames: [], matrixPhaseIndex: 0, ringed: ringed)
            XCTAssertEqual(claims.map(\.sample), [.claim(.unexplained, ringed: ringed)], "crosses on the pattern, a cross in its key")
        }
    }

    /// The bar and the key leave the picture where the pane has the ground for both under it, in the usual windows with room to spare; where only
    /// one fits it is the key. Mutation: the bar's height without its padding, or the gap between the two left out - red.
    func testWhatStandsUnderThePictureFollowsTheFreeGround() {
        func ground(_ free: CGFloat, key: CGFloat) -> PatternGround {
            .under(box, in: CGSize(width: 400, height: box.height + 2 * (free + PatternGround.gap)), keyHeight: key)
        }
        XCTAssertEqual(ground(144, key: 56), PatternGround(bar: true, key: true), "a window of 1280 or 1512 points, a key of three rows")
        XCTAssertEqual(ground(116, key: 56), PatternGround(bar: true, key: true), "52 + 8 + 56")
        XCTAssertEqual(ground(115, key: 56), PatternGround(bar: false, key: true))
        XCTAssertEqual(ground(55, key: 56), PatternGround(bar: true, key: false))
        XCTAssertEqual(ground(51, key: 56), PatternGround(bar: false, key: false))
        XCTAssertEqual(ground(144, key: 170), PatternGround(bar: true, key: false), "large text and many phases: on the picture, whole")
        XCTAssertEqual(ground(52, key: 0), PatternGround(bar: true, key: false), "no marks, no key")
        XCTAssertEqual(PatternGround.under(box, in: box, keyHeight: 16), PatternGround(bar: false, key: false), "a picture that fills the pane")
    }

    /// The bar is one view, built in the footer on the picture and moved under it, so its popover stays open. The key's place below it does not
    /// depend on the lines the bar has now. Mutation: the footer's inset forgotten, or the bar's own height - red.
    func testTheBarAndTheKeyHaveFixedPlacesUnderThePicture() {
        let both = PatternGround(bar: true, key: true)
        // The bar's lower right corner starts at the footer's, 8 points inside the picture's.
        XCTAssertEqual(both.barFromFooter.width - 8, 0, "flush with the picture's right edge, for a frame as wide as the picture")
        XCTAssertEqual(both.barFromFooter.height - 8 - PatternGround.colorbarHeight, PatternGround.gap, "its top is the gap below the picture")
        XCTAssertEqual(both.keyFromPicture, PatternGround.gap + PatternGround.colorbarHeight + PatternGround.between)
        XCTAssertEqual(PatternGround(bar: false, key: true).barFromFooter, .zero, "on the picture")
        XCTAssertEqual(PatternGround(bar: false, key: true).keyFromPicture, PatternGround.gap)
    }

    /// The room the bar is given holds it with every line it can have. Mutation: a height without the unit's own line - red.
    func testTheBarsRoomHoldsItsTallestForm() throws {
        for (high, unit) in [(900.0, "intensity"), (4_600_000, "intensity"), (6.7, "intensity · log display")] {
            let renderer = ImageRenderer(content: Colorbar(colormap: .gray, low: 0, high: high, unitLabel: unit))
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.cgImage)
            XCTAssertLessThanOrEqual(CGFloat(image.height), PatternGround.colorbarHeight, "0 to \(high) \(unit)")
        }
    }

    // MARK: the pattern's bar

    /// Mutation: the flags swapped, or true for the whole range - red.
    func testThePatternsBarSaysWhereValuesLieBeyondIt() {
        let state = AppState()
        XCTAssertFalse(state.patternValuesBeyond.low); XCTAssertFalse(state.patternValuesBeyond.high)
        state.patternDisplayRangeHi = 0.4
        XCTAssertFalse(state.patternValuesBeyond.low); XCTAssertTrue(state.patternValuesBeyond.high)
        state.patternDisplayRangeHi = 1; state.patternDisplayRangeLo = 0.1
        XCTAssertTrue(state.patternValuesBeyond.low); XCTAssertFalse(state.patternValuesBeyond.high)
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
