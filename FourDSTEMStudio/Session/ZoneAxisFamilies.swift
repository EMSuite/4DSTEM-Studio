//
//  ZoneAxisFamilies.swift
//  Role: one row per symmetry-equivalent family of zone axes in the Find Matrix Zone Axis ranking (#341). The kit's sweep fits
//        every low-index axis on its own; ⟨100⟩ of a cubic crystal is three of them, tied, and a tie inside one family is no
//        ambiguity. orix and MTEX reduce directions to the fundamental sector by the Laue group the same way.
//

import DiffractoCore
import DiffractoOrientation

package enum ZoneAxisFamilies {
    /// The first fit of each family, in the order given (the kit's ranking), so a family is named by its best axis.
    ///
    /// A symmetry rotation W acts on fractional coordinates, so it takes the direction [uvw] to W·[uvw]; the Laue group holds
    /// the inversion, so [uvw] and its opposite are one family, as they are in the kit's list of axes.
    package nonisolated static func onePerFamily(_ fits: [PhaseVectorMatcher.ZoneAxisFit],
                                                 symmetry: PointSymmetry) -> [PhaseVectorMatcher.ZoneAxisFit] {
        var seen = Set<SIMD3<Int>>()
        var kept: [PhaseVectorMatcher.ZoneAxisFit] = []
        for fit in fits where !seen.contains(fit.zoneAxis) {
            kept.append(fit)
            seen.insert(fit.zoneAxis)
            for w in symmetry.rotations { seen.insert(image(of: fit.zoneAxis, under: w)) }
        }
        return kept
    }

    private nonisolated static func image(of axis: SIMD3<Int>, under w: IntegerMatrix) -> SIMD3<Int> {
        func component(_ row: SIMD3<Int>) -> Int { row.x * axis.x + row.y * axis.y + row.z * axis.z }
        return SIMD3(component(w.rows[0]), component(w.rows[1]), component(w.rows[2]))
    }
}
