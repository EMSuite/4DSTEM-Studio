//
//  PatternMarksTests.swift
//  Tier 2 (drawing policy; no number): which mark a disk of the pattern gets, where it stands at any zoom, when a predicted place gets its dot,
//  and what the key says.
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

    /// Where a disk is found at its predicted place the ring says both; a dot is drawn where the two lie visibly apart, which more places do
    /// when the pattern is enlarged. Mutation: the dots always drawn, or judged in detector pixels - red.
    func testAPredictedPlaceGetsItsDotOnlyWhereNoDiskStandsOnIt() {
        let found = [CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 100)]
        let predicted = [CGPoint(x: 101, y: 100), CGPoint(x: 204, y: 100), CGPoint(x: 150, y: 30)]
        XCTAssertEqual(PatternMarks.shownPredictions(predicted, found: found), [1, 2])
        XCTAssertEqual(PatternMarks.shownPredictions(predicted, found: []), [0, 1, 2], "nothing found: every place is worth a look")
        let near = placement(zoom: 1), enlarged = placement(zoom: 8)
        XCTAssertEqual(PatternMarks.shownPredictions([near.point(30.25, 34)], found: [near.point(30, 34)]), [])
        XCTAssertEqual(PatternMarks.shownPredictions([enlarged.point(30.25, 34)], found: [enlarged.point(30, 34)]), [0])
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
