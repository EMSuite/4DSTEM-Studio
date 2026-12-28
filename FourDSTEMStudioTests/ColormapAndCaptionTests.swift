//
//  ColormapAndCaptionTests.swift
//  Lane A (Slot 4½ polish, 2026-10-02): the reconstruction display and the text of its numbers.
//

import XCTest
import DSTEMCore
import DSTEMSession
@testable import FourDSTEMStudio

@MainActor
final class ColormapAndCaptionTests: XCTestCase {
    private func result() -> SingleslicePtychographyResult {
        let array = PtychographyComplexArray(width: 2, height: 2, real: [1, 1, 1, 1], imaginary: [0, 0, 0, 0])
        return SingleslicePtychographyResult(
            object: array, probe: array, positions: [], errorHistory: [0.5],
            objectSamplingRowAngstrom: 0.25, objectSamplingColumnAngstrom: 0.25,
            options: SingleslicePtychographyOptions(), probeAberrations: PtychographyProbeAberrations())
    }

    /// A signed phase product leaves the diverging map on screen; the next brightness product must not inherit it.
    /// Gray since the new look (viridis before): an amplitude is a brightness.
    /// Mutation: drop `takeLook` in `ResultPresentation.publish` -> the amplitude stays .rdbu (solid red).
    func testABrightnessProductDoesNotInheritADivergingColormap() {
        let state = AppState()
        state.changeMode(.singleslicePtychography)
        state.phaseContrast.singleslicePtychography = result()
        state.showParallaxProduct(.iterativePhase)
        XCTAssertEqual(state.resultPresentation.resultColormap, .rdbu)
        state.showParallaxProduct(.iterativeAmplitude)
        XCTAssertEqual(state.resultPresentation.resultColormap, .gray)
        // The probe's phase is wrapped, so it is drawn over its whole turn on the map that closes on itself; it was .rdbu before.
        state.showParallaxProduct(.iterativeProbePhase)
        XCTAssertEqual(state.resultPresentation.resultColormap, .twilight)
        XCTAssertEqual(state.resultDisplayedValueRange?.low ?? 0, -Double.pi, accuracy: 1e-9)
        XCTAssertEqual(state.resultDisplayedValueRange?.high ?? 0, Double.pi, accuracy: 1e-9)
    }

    /// A tiny negative angle prints "0.00°", never "-0.00°". Mutation: a raw "%.2f°" -> "-0.00°".
    func testATinyNegativeRotationPrintsWithoutASign() {
        let tiny = -0.00001 * 180 / Double.pi   // -1e-5 rad = -0.00057 deg in degrees
        XCTAssertEqual(RQRotationConvention.degreesText(tiny, decimals: 2), "0.00°")
        XCTAssertEqual(String(format: "%.2f°", tiny), "-0.00°", "the raw format this replaced")
    }

    /// Mutation: the raw stored unit "A" -> "A/px".
    func testThePublicationCaptionNamesAngstromWithItsSymbol() {
        let state = AppState()
        state.publishProduct(kind: "t", displayName: "t", valueUnits: "rad", payload: .scalar(FloatImage(width: 2, height: 2, pixels: [0, 1, 2, 3])),
                             sampling: ProductSampling(row: 0.5, column: 0.5, units: "A"))
        XCTAssertTrue(state.publicationCaption.contains("0.5 Å/px"), state.publicationCaption)
    }

    /// A picture says itself that its colours leave values out, in the caption and at the ends of the bar; one that shows every value says
    /// nothing. Mutation: the window left out of the caption - red.
    func testAnExportedMapSaysThatValuesLieBeyondItsBar() {
        let state = AppState()
        let strain: [Float] = (0..<1_000).map { $0 == 7 ? 0.4 : Float($0 % 21 - 10) * 0.001 }
        state.publishProduct(kind: "strain_exx", displayName: "Strain", valueUnits: "strain", payload: .scalar(FloatImage(width: 40, height: 25, pixels: strain)))
        XCTAssertTrue(state.publicationCaption.contains("of the points lie beyond the colour bar"), state.publicationCaption)
        XCTAssertFalse(state.resultValuesBeyond.low)
        XCTAssertTrue(state.resultValuesBeyond.high, "the one bad fit is above the bar's top")
        state.publishProduct(kind: "acom_full_score", displayName: "Score", valueUnits: "dimensionless", payload: .scalar(FloatImage(width: 2, height: 2, pixels: [0, 1, 2, 3])))
        XCTAssertFalse(state.publicationCaption.contains("beyond"), state.publicationCaption)
        XCTAssertFalse(state.resultValuesBeyond.high)
    }

    /// Mutation: always print both steps -> "5 × 5"; or always one -> "5" for 5 × 6.
    func testSquareSamplingCollapsesAndUnequalKeepsBoth() {
        XCTAssertEqual(SessionResultPresentation.sampling(row: 5, column: 5, units: "A"), "sampling 5 Å/px")
        XCTAssertEqual(SessionResultPresentation.sampling(row: 5, column: 6, units: "A"), "sampling 5 × 6 Å/px")
    }
}
