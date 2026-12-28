import XCTest
import DSTEMCore
import DSTEMSession
@testable import FourDSTEMStudio

/// The paper's workflow on the public Al-Mg-Si demo (`AlMgSi_demo.h5`, 100 x 100 scan, 128 x 128 detector, planted
/// truth in `truth.json`): open, origin, virtual images, disk detection and the Bragg map, then phase mapping with
/// the Al library model. Needs the file: `TEST_RUNNER_MAC4DSTEM_DEMO_H5=<path>`; skipped without it (CI has no data).
/// Open a COPY: opening writes a session file beside it.
///
/// Truth (`grain_label_map`): grain A, columns 0-54, Al [001]; grain B, columns 55-99 and rows 0-49, Al [011]; grain C,
/// columns 55-99 and rows 50-99, Al [111]; vacuum rows 90-99 and columns 0-9. The demo blends the grain borders: every
/// pattern of column 54 (A) and of row 49 in columns 55-99 (B) is half its own grain and half the neighbour across the
/// border (least squares on the three grains' mean patterns: 0.5 and 0.5, the residual the noise). A one-phase match
/// names one of the two, and either is right. Which one wins follows the plan's k range: at the fixed 1.2 Å⁻¹ of
/// 31 October 2026 [111] won next to C and [001] in column 54 next to B; at the detector's reach (0.762 Å⁻¹, #76) A or B
/// wins next to C and [011] in column 54 next to B, by 0.03 to 0.11 in score.
@MainActor
final class AlMgSiDemoWorkflowTests: XCTestCase {

    private enum Region { case grainA, grainB, grainC, borderAB, borderAC, borderBC, vacuum }

    private func region(row: Int, column: Int) -> Region {
        if row >= 90 && column <= 9 { return .vacuum }
        if column == 54 { return row <= 49 ? .borderAB : .borderAC }
        if column < 54 { return .grainA }
        if row == 49 { return .borderBC }
        return row < 49 ? .grainB : .grainC
    }

    func testVirtualImagingDiskDetectionAndPhaseMapping() async throws {
        guard let path = ProcessInfo.processInfo.environment["MAC4DSTEM_DEMO_H5"] else {
            throw XCTSkip("MAC4DSTEM_DEMO_H5 not set")
        }
        let state = AppState()
        await state.openFileAsync(url: URL(fileURLWithPath: path))
        let d = try XCTUnwrap(state.descriptor, "not opened: \(state.statusText)")
        XCTAssertEqual([d.ry, d.rx, d.qy, d.qx], [100, 100, 128, 128])
        await state.calibrateOrigin()
        let origin = try XCTUnwrap(state.calibrationSession.calibration.meanOrigin, state.statusText)
        XCTAssertEqual(Double(origin.x), 63.5, accuracy: 0.001)
        XCTAssertEqual(Double(origin.y), 63.5, accuracy: 0.001)

        // Virtual imaging against py4DSTEM `get_virtual_image` (almgsi_demo_workflow_reference.py): exact.
        let fourD = try XCTUnwrap(state.datasetSession.fourD)
        let bf = try await VirtualDetector.tiledImage(data: fourD, descriptor: d,
                                                      shape: .circle(centerX: 63.5, centerY: 63.5, radius: 5))
        let adf = try await VirtualDetector.tiledRun(data: fourD, descriptor: d,
                                                     aperture: Aperture(centerX: 63.5, centerY: 63.5, inner: 10, outer: 60))
        XCTAssertEqual(bf.pixels.reduce(0) { $0 + Double($1) }, 14305896753)
        XCTAssertEqual(bf.pixels[0], 1433517)
        XCTAssertEqual(bf.pixels[50 * 100 + 50], 1430119)
        XCTAssertEqual(adf.pixels.reduce(0) { $0 + Double($1) }, 66569290321)
        XCTAssertEqual(adf.pixels[0], 6659457)
        XCTAssertEqual(adf.pixels[50 * 100 + 50], 6656536)

        // Disk detection, full scan: the direct beam alone in vacuum, seven disks everywhere in grain C, none refused.
        state.navigation.analysisMode = .disks
        let outcome = await state.runDiskDetection()
        let bragg = try XCTUnwrap(state.resultPresentation.braggVectors, "no Bragg vectors: \(outcome) \(state.statusText)")
        XCTAssertEqual(bragg.failedPatternCount, 0)
        for y in 0..<d.ry { for x in 0..<d.rx {
            let n = bragg.peaks[y * d.rx + x].count
            switch region(row: y, column: x) {
            case .vacuum: XCTAssertEqual(n, 1, "row \(y) col \(x)")
            case .grainC: XCTAssertEqual(n, 7, "row \(y) col \(x)")
            case .grainA, .grainB: XCTAssertGreaterThanOrEqual(n, 9, "row \(y) col \(x)")
            // Two grains' disks: 9 of A or B and the neighbour's, the direct beam shared.
            case .borderAB, .borderAC, .borderBC: XCTAssertGreaterThanOrEqual(n, 15, "row \(y) col \(x)")
            }
        } }

        // Phase mapping: ACOM full scan with the Al library model; the zone-axis family at every position,
        // on a border that of one of its two grains.
        state.acomSession.modelSelection = .library("al_fcc")
        state.acomSession.scope = .fullScan
        let acom = await state.runACOM()
        let map = try XCTUnwrap(state.acomSession.orientationMap, "no ACOM map: \(acom) \(state.statusText)")
        let plan = try XCTUnwrap(state.acomSession.orientationPlan)
        func family(_ v: SIMD3<Double>) -> String {
            let a = [abs(v.x), abs(v.y), abs(v.z)].sorted()
            let n = (a[0] * a[0] + a[1] * a[1] + a[2] * a[2]).squareRoot()
            let u = a.map { $0 / n }
            if u[2] > 0.98 { return "001" }
            if u[1] > 0.66 && u[0] < 0.15 { return "011" }
            if u[0] > 0.52 { return "111" }
            return "other"
        }
        let expected: [Region: Set<String>] = [
            .grainA: ["001"], .grainB: ["011"], .grainC: ["111"], .vacuum: ["none"],
            .borderAB: ["001", "011"], .borderAC: ["001", "111"], .borderBC: ["011", "111"],
        ]
        var misses = 0
        for y in 0..<d.ry { for x in 0..<d.rx {
            let result = map[x, y]
            let f = result.templateIndex >= 0 ? family(plan.zoneAxes[result.templateIndex]) : "none"
            let truth = expected[region(row: y, column: x)]!
            if !truth.contains(f) {
                misses += 1
                if misses <= 10 { XCTFail("row \(y) col \(x): \(f), truth \(truth.sorted().joined(separator: " or "))") }
            }
        } }
        XCTAssertEqual(misses, 0)
    }
}
