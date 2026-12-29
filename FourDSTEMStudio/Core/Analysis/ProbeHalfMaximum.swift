//
//  ProbeHalfMaximum.swift
//  Role: the beam's radius at half its height, read from the scan's mean pattern around the origin in force (#611): a second
//        measure beside py4DSTEM's `get_probe_size`, which the Origin & probe row shows, and offers, when the two disagree. Pure;
//        it changes no default.
//
//  py4DSTEM counts every pixel above its thresholds as one disk, so strong Bragg disks beside the beam make its radius too large
//  (15.3 px on a public ZrNb scan whose beam ends at 11), and it averages up to the brightest pixels, so a speckled disk comes out
//  too small (20.5 px on a public SrTiO3 scan whose disk ends at 27.7). Half maximum is where a sharp edge lies after a
//  symmetric blur; around the beam's own centre the two scans read 10.9 and 27.8 px there. It is only as good as that centre: a
//  few pixels beside the beam it reads too small, or nothing. The scans and the numbers are on issue 611.
//

import Foundation

package nonisolated enum ProbeHalfMaximum {

    /// The radius where the mean over a ring around the centre falls to half the beam's plateau, in detector pixels, or nil where
    /// the pattern has no such single disk. The plateau is the median within half that radius, so the radius is found in rounds;
    /// a third or two thirds in place of the half move the result by 0.05 px or less on disks wider than 10 px, by 0.4 on small beams.
    ///
    /// nil: the centre is off the pattern; the rings never fall to half within a quarter of the detector's smaller side (the
    /// largest probe radius the app takes, `AppState.probeRadiusRefusal`), or rise above it again there, as those of a ring-shaped
    /// probe or of neighbours as strong as the beam do; the rounds do not settle to a tenth of a pixel (the plateau's pixels change
    /// with the radius, so the last rounds can alternate between two values a few hundredths apart).
    package static func radius(meanDP dp: [Float], qy: Int, qx: Int, centreX: Float, centreY: Float) -> Float? {
        let (cx, cy) = (Double(centreX), Double(centreY))
        guard dp.count == qy * qx, cx.isFinite, cy.isFinite, cx >= 0, cy >= 0, cx <= Double(qx - 1), cy <= Double(qy - 1) else { return nil }
        let limit = Int(min(cx, cy, Double(qx - 1) - cx, Double(qy - 1) - cy, Double(min(qx, qy)) / 4))
        guard limit >= 2 else { return nil }

        /// Every finite pixel in the square around the centre that holds the circle of this radius.
        func forEachPixel(within radius: Double, _ body: (_ r: Double, _ value: Double) -> Void) {
            let reach = Int(radius) + 1
            for y in max(0, Int(cy) - reach)...min(qy - 1, Int(cy) + reach) {
                for x in max(0, Int(cx) - reach)...min(qx - 1, Int(cx) + reach) where dp[y * qx + x].isFinite {
                    let (dx, dy) = (Double(x) - cx, Double(y) - cy)
                    body((dx * dx + dy * dy).squareRoot(), Double(dp[y * qx + x]))
                }
            }
        }
        // The means over rings one pixel wide; ring 0 is empty when the centre lies between pixels, and is left out.
        var sum = [Double](repeating: 0, count: limit + 1), count = [Int](repeating: 0, count: limit + 1)
        forEachPixel(within: Double(limit)) { r, value in
            let ring = Int(r.rounded())
            guard ring <= limit else { return }
            sum[ring] += value
            count[ring] += 1
        }
        let rings = (1...limit).filter { count[$0] > 0 }
        let means = rings.map { sum[$0] / Double(count[$0]) }

        var radius = 1.0, step = Double.infinity
        for _ in 0..<50 where step >= 0.001 {
            let inner = max(1, radius / 2)
            var plateau: [Double] = []
            forEachPixel(within: inner) { r, value in if r <= inner { plateau.append(value) } }
            plateau.sort()
            guard !plateau.isEmpty else { return nil }
            let half = (plateau[(plateau.count - 1) / 2] + plateau[plateau.count / 2]) / 4
            guard half > 0,
                  let below = means.firstIndex(where: { $0 < half }), below > 0,
                  !means[below...].contains(where: { $0 >= half }) else { return nil }
            let next = Double(rings[below - 1])
                + (means[below - 1] - half) / (means[below - 1] - means[below]) * Double(rings[below] - rings[below - 1])
            step = abs(next - radius)
            radius = next
        }
        return step < 0.1 ? Float(radius) : nil
    }
}
