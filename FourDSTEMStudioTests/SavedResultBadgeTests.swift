//
//  SavedResultBadgeTests.swift
//  #570: 5.5.0 saved a strain or DPC result as "quantitative" by its kind alone. A result that does not record that its calibration was
//  checked opens as exploratory and says why; one that does keeps its badge.
//

import XCTest
import DSTEMCore
import DSTEMSession
@testable import FourDSTEMStudio

@MainActor
final class SavedResultBadgeTests: XCTestCase {
    private let status = "quantitative_status"
    private let fallback = ProductQuantitativeVerdict(reasons: ["No calibration."])

    /// Mutations: the badge repeated without the rule; the other statuses touched; a stored reason thrown away.
    func testOnlyACheckedQuantitativeIsRepeated() {
        let unchecked = ProductQuantitativeVerdict.saved([status: "quantitative", "method": "strain"], otherwise: fallback)
        XCTAssertEqual(unchecked.status, .exploratory)
        XCTAssertEqual(unchecked.provenance[status], "exploratory", "what is saved again says the same as the badge")
        XCTAssertEqual(unchecked.provenance["method"], "strain")
        XCTAssertNil(unchecked.provenance["quantitative"], "only an iDPC phase has this key")
        XCTAssertEqual(unchecked.provenance[ProductQuantitativeVerdict.reasonKey]?.contains("without recording what it had checked"), true)

        let phase = ProductQuantitativeVerdict.saved([status: "quantitative", "quantitative": "true"], otherwise: fallback)
        XCTAssertEqual(phase.provenance["quantitative"], "false", "an iDPC phase in rad says it a second time, and must not contradict its badge")

        let checked = [status: "quantitative", ProductQuantitativeVerdict.ruleKey: ProductQuantitativeVerdict.checkedRule]
        XCTAssertEqual(ProductQuantitativeVerdict.saved(checked, otherwise: fallback).status, .quantitative)
        XCTAssertEqual(ProductQuantitativeVerdict.saved(checked, otherwise: fallback).provenance, checked)

        let weak = [status: "exploratory", ProductQuantitativeVerdict.reasonKey: "The origin is weak."]
        XCTAssertEqual(ProductQuantitativeVerdict.saved(weak, otherwise: fallback).status, .exploratory)
        XCTAssertEqual(ProductQuantitativeVerdict.saved(weak, otherwise: fallback).provenance, weak)

        let silent = ProductQuantitativeVerdict.saved([:], otherwise: fallback)
        XCTAssertEqual(silent.status, fallback.status)
        XCTAssertEqual(silent.provenance[ProductQuantitativeVerdict.reasonKey], "No calibration.")
    }

    /// In the window: the restored result's badge, and what a new save of it would say. Mutation: `publishRestoredProduct` repeating
    /// the recorded status.
    func testARestoredResultFromBeforeSaysItWasNotChecked() throws {
        func restored(_ provenance: [String: String]) throws -> DisplayedProduct {
            let state = AppState()
            state.publishRestoredProduct(kind: "strain_exx", displayName: "Strain εxx", valueUnits: "strain",
                                         payload: .scalar(FloatImage(width: 1, height: 1, pixels: [0.01])),
                                         pixelSizeRow: nil, pixelSizeColumn: nil, pixelUnits: nil, provenance: provenance)
            return try XCTUnwrap(state.displayedProduct)
        }
        let old = try restored([status: "quantitative"])
        XCTAssertEqual(old.quantitativeStatus, .exploratory)
        XCTAssertEqual(old.provenance[status], "exploratory")
        let new = try restored([status: "quantitative", ProductQuantitativeVerdict.ruleKey: ProductQuantitativeVerdict.checkedRule])
        XCTAssertEqual(new.quantitativeStatus, .quantitative)
    }

    /// A quantitative verdict made here is marked; a status that a saved result brought along is not. Mutations: the mark left out
    /// (every strain and DPC result saved from now on would open as unchecked); the mark put on a status that nobody checked here.
    func testAQuantitativeVerdictMadeHereIsMarked() throws {
        let state = AppState()
        state.comField = [0, 0]
        state.dpc.originReasons = []   // the run looked at its origin and found nothing in the way
        func published(_ extra: [String: String]) throws -> DisplayedProduct {
            state.publishProduct(kind: "dpc_magnitude", displayName: "DPC magnitude", valueUnits: "mrad",
                                 payload: .scalar(FloatImage(width: 1, height: 1, pixels: [0.01])), extraProvenance: extra)
            return try XCTUnwrap(state.displayedProduct)
        }
        let checked = try published([:])
        XCTAssertEqual(checked.quantitativeStatus, .quantitative)
        XCTAssertEqual(checked.provenance[ProductQuantitativeVerdict.ruleKey], ProductQuantitativeVerdict.checkedRule)
        XCTAssertEqual(ProductQuantitativeVerdict.saved(checked.provenance, otherwise: fallback).status, .quantitative,
                       "saved and opened again, it keeps its badge")
        XCTAssertNil(try published([status: "quantitative"]).provenance[ProductQuantitativeVerdict.ruleKey])
    }
}
