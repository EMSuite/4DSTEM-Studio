//
//  ZoneAxisFamiliesTests.swift
//  #341: the zone-axis ranking shows one row per symmetry-equivalent family.
//

import XCTest
import DSTEMSession
import DiffractoCore
import DiffractoOrientation

final class ZoneAxisFamiliesTests: XCTestCase {
    private func fit(_ u: Int, _ v: Int, _ w: Int, matched: Int) -> PhaseVectorMatcher.ZoneAxisFit {
        PhaseVectorMatcher.ZoneAxisFit(zoneAxis: SIMD3(u, v, w), inPlaneRotationRad: 0, matchedVectors: matched, totalVectors: 100,
                                       meanDistance: 0.0069, chanceMatchedVectors: 1, sweepMedianFraction: 0.4)
    }

    private func axes(_ fits: [PhaseVectorMatcher.ZoneAxisFit]) -> [SIMD3<Int>] { fits.map(\.zoneAxis) }

    /// The case seen on screen: three tied rows of ⟨100⟩ filled the list. Mutation: return the fits as given - red.
    func testACubicFamilyIsOneRowAndTheRunnersUpAreOtherFamilies() {
        let fits = [fit(-1, 0, 0, matched: 75), fit(0, -1, 0, matched: 75), fit(0, 0, -1, matched: 75),
                    fit(-1, -1, 0, matched: 50), fit(-1, 0, 1, matched: 50), fit(-2, -1, 0, matched: 45)]
        let kept = ZoneAxisFamilies.onePerFamily(fits, symmetry: .holohedry(of: .cubic))
        XCTAssertEqual(axes(kept), [SIMD3(-1, 0, 0), SIMD3(-1, -1, 0), SIMD3(-2, -1, 0)])
    }

    /// Only equivalent axes merge. Mutation: merge by the sorted absolute indices, or by equal scores - red.
    func testAxesOfALowerSymmetryStayApart() {
        let fits = [fit(1, 0, 0, matched: 75), fit(0, 1, 0, matched: 75), fit(0, 0, 1, matched: 75)]
        XCTAssertEqual(axes(ZoneAxisFamilies.onePerFamily(fits, symmetry: .holohedry(of: .orthorhombic))), axes(fits),
                       "equal scores, three different axes")
        XCTAssertEqual(axes(ZoneAxisFamilies.onePerFamily(fits, symmetry: .holohedry(of: .tetragonal(uniqueAxis: .c)))),
                       [SIMD3(1, 0, 0), SIMD3(0, 0, 1)])
    }

    /// Directions, not planes: with a 120° between a and b, [1 1 0] is equivalent to [1 0 0], and [1 -1 0] is not.
    /// Mutation: act on the indices as on (hkl), with the transposed matrix - red.
    func testHexagonalDirectionsTransformAsDirections() {
        let fits = [fit(1, 0, 0, matched: 75), fit(1, 1, 0, matched: 70), fit(1, -1, 0, matched: 60)]
        XCTAssertEqual(axes(ZoneAxisFamilies.onePerFamily(fits, symmetry: .holohedry(of: .hexagonal))),
                       [SIMD3(1, 0, 0), SIMD3(1, -1, 0)])
    }
}
