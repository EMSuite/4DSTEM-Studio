//
//  MapKeysPlacementTests.swift
//  Where a map's colour bar stands (`UI/MapKeysPlacement.swift`).
//

@testable import FourDSTEMStudio
import XCTest

final class MapKeysPlacementTests: XCTestCase {
    private let bar = CGSize(width: 180, height: 44)

    /// Whatever the pane, the bar lies inside it and off the map, unless there is no strip that holds it. Mutation: the picture is not
    /// moved, or moved out of the pane - red.
    func testTheBarStandsInTheFreeStripAndInsideThePane() {
        for pane in [CGSize(width: 900, height: 600), CGSize(width: 800, height: 600), CGSize(width: 600, height: 700), CGSize(width: 600, height: 660), CGSize(width: 620, height: 610)] {
            let box = CGSize(width: min(pane.width, pane.height), height: min(pane.width, pane.height))
            let at = MapKeysPlacement(pane: pane, picture: box, keys: bar)
            let map = CGRect(x: (pane.width - box.width) / 2 + at.picture.width, y: (pane.height - box.height) / 2 + at.picture.height,
                             width: box.width, height: box.height)
            let keys = CGRect(x: map.maxX - bar.width + at.keys.width, y: map.maxY - bar.height + at.keys.height, width: bar.width, height: bar.height)
            let whole = CGRect(origin: .zero, size: pane)
            XCTAssertTrue(whole.contains(map), "\(pane)"); XCTAssertTrue(whole.contains(keys), "\(pane)")
            XCTAssertEqual(keys.intersects(map), at.place == .over, "\(pane)")
        }
        XCTAssertEqual(MapKeysPlacement(pane: CGSize(width: 900, height: 600), picture: CGSize(width: 600, height: 600), keys: bar).place, .beside)
        XCTAssertEqual(MapKeysPlacement(pane: CGSize(width: 600, height: 700), picture: CGSize(width: 600, height: 600), keys: bar).place, .under)
        XCTAssertEqual(MapKeysPlacement(pane: CGSize(width: 620, height: 610), picture: CGSize(width: 610, height: 610), keys: bar).place, .over)
    }

    /// The map does not move when the strip on one side is wide enough, and never for a map without keys. Mutation: always shifted - red.
    func testTheMapStaysInTheMiddleWhereItCan() {
        let wide = MapKeysPlacement(pane: CGSize(width: 1_000, height: 600), picture: CGSize(width: 600, height: 600), keys: bar)
        XCTAssertEqual(wide.picture, .zero); XCTAssertEqual(wide.place, .beside)
        XCTAssertEqual(MapKeysPlacement(pane: CGSize(width: 1_000, height: 600), picture: CGSize(width: 600, height: 600), keys: .zero).place, .over)
    }
}
