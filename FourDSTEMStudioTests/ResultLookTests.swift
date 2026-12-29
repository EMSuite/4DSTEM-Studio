//
//  ResultLookTests.swift
//  How a result opens on screen (`Session/ResultLook.swift`): the colours of its kind, the values the bar's ends stand for, the window.
//

import DSTEMCore
import DSTEMSession
import ShellMetal
import XCTest

final class ResultLookTests: XCTestCase {
    private func image(_ pixels: [Float], width: Int? = nil) -> FloatImage {
        FloatImage(width: width ?? pixels.count, height: pixels.count / max(width ?? pixels.count, 1), pixels: pixels)
    }

    // MARK: Colours by kind

    /// Brightness is gray, a quantity has colour, a sign has two, a turn closes on itself. Mutation: any kind moved to another list - red.
    func testEveryKindOpensInTheColoursOfWhatItIs() {
        let expected: [ColormapKind: [String]] = [
            .gray: ["virtual_annulus", "virtual_circle", "virtual_image", "bragg_vector_map", "acom_region_reference", "parallax_preprocess",
                    "parallax_alignment", "parallax_subpixel_bf", "ptychography_object_amplitude", "ptychography_probe_amplitude"],
            .viridis: ["strain_fit_residual", "strain_indexed", "dpc_magnitude", "dpc_magnitude_mrad", "acom_full_score", "acom_full_reliability",
                       "acom_full_Phi", "acom_full_cubic_fz_angle", "acom_full_mirrored", "disk_disagreement", "diffraction_groups",
                       "phase_match_distance", "precipitate_objects"],
            .rdbu: ["strain_exx", "strain_eyy", "strain_exy", "strain_theta", "difference", "idpc_phase", "idpc_qualitative",
                    "parallax_corrected_phase", "parallax_depth", "ptychography_object_phase"],
            .twilight: ["dpc_angle", "ptychography_probe_phase", "acom_full_in_plane", "acom_preview_phi1", "acom_region_phi2"],
        ]
        for (colormap, kinds) in expected {
            for kind in kinds { XCTAssertEqual(ResultLook.of(kind: kind).family.colormap, colormap, kind) }
        }
        XCTAssertEqual(ResultLook.of(kind: "from_a_file", units: "log_intensity").family, .intensity)
        XCTAssertEqual(ResultLook.of(kind: "from_a_file", units: "nm").family, .quantity)
    }

    // MARK: The window

    /// One hot and one dead pixel in 10 000 do not take an image's contrast. Mutation: `.fullRange` for virtual images - red.
    func testAnImageOpensWithoutItsHotAndDeadPixels() {
        var pixels = (0..<10_000).map { 100 + Float($0 % 100) }
        pixels[17] = 60_000; pixels[4_321] = -500
        let picture = image(pixels, width: 100), look = ResultLook.of(kind: "virtual_annulus")
        let window = look.window(of: picture, colormap: .gray)
        let span = 60_500.0
        XCTAssertEqual(-500 + span * Double(window.low), 100, accuracy: 0.5)
        XCTAssertEqual(-500 + span * Double(window.high), 199, accuracy: 0.5)
    }

    /// A pixel ten million or a billion times the rest leaves the image visible: before, a window under a ten-thousandth of the range was
    /// thrown away for the full one, and the picture was black but for that pixel. Mutation: the full range for a narrow window - red.
    func testOneVeryHotPixelDoesNotBlackenTheImage() throws {
        for (hot, leastSpread) in [(Float(1e7), 0.9), (1e9, 0.09)] {
            var pixels = (0..<10_000).map { 100 + Float($0 % 100) }
            pixels[17] = hot
            let picture = image(pixels, width: 100)
            let window = ResultLook.of(kind: "virtual_annulus").window(of: picture, colormap: .gray)
            XCTAssertGreaterThanOrEqual(window.high - window.low, ResultLook.leastWindow * 0.99, "the renderers draw none narrower")
            XCTAssertTrue(window.low >= 0 && window.high <= 1)
            let parts = ResultLook.normalized(picture, scale: .extremes).map { min(max(Double($0 - window.low) / Double(window.high - window.low), 0), 1) }
            XCTAssertGreaterThan(parts[99] - parts[0], leastSpread, "199 and 100 are \(hot) apart in gray")
        }
    }

    /// The share is counted in a sorted sample, so a dragged handle does not read the whole map at every step; the one point a sample
    /// misses still counts. Mutation: the sample's own ends only - red.
    func testTheShareBeyondIsTheWholeMapsAndMissesNoPoint() throws {
        var state: UInt32 = 7
        let plain: [Float] = (0..<262_144).map { _ in state = state &* 1_664_525 &+ 1_013_904_223; return Float(state >> 8) / 16_777_216 }
        let sorted = ResultLook.sample(image(plain, width: 512)), extremes = try XCTUnwrap(ResultLook.extremes(of: image(plain, width: 512)))
        XCTAssertLessThanOrEqual(sorted.count, 65_536)
        XCTAssertEqual(ResultLook.shareBeyond(sorted, extremes: extremes, low: 0.1, high: 0.8), 0.3, accuracy: 0.01)
        XCTAssertEqual(ResultLook.shareBeyond(sorted, extremes: extremes, low: extremes.low, high: extremes.high), 0)
        for place in [0, 1, 2, 3, 511, 512, 131_077] {
            var pixels = plain
            pixels[place] = 9
            let picture = image(pixels, width: 512)
            let share = ResultLook.shareBeyond(ResultLook.sample(picture), extremes: try XCTUnwrap(ResultLook.extremes(of: picture)), low: 0, high: 1)
            XCTAssertEqual(ResultLook.beyondText(share), ResultLook.longestBeyondText, "a point at \(place)")
        }
    }

    /// The window of a large image comes from a small sample of it, so a dragged detector stays quick, and is the whole image's to 0.2 %.
    /// Mutation: a sample of 200 - red.
    func testTheWindowOfALargeImageIsNearlyTheWholeImages() {
        var state: UInt32 = 7
        let pixels: [Float] = (0..<1_048_576).map { _ in state = state &* 1_664_525 &+ 1_013_904_223; return Float(state >> 8) / 16_777_216 }
        let window = ResultLook.of(kind: "virtual_annulus").window(of: image(pixels, width: 1_024), colormap: .gray)
        XCTAssertEqual(window.low, 0.005, accuracy: 0.002); XCTAssertEqual(window.high, 0.995, accuracy: 0.002)
    }

    /// A strain map opens the same distance on both sides of zero, at its 99.8th percentile rounded up to two digits: 2 bad fits of 2000 at
    /// 50 % strain do not wash out a map of 1.2 %. Mutation: the minimum and maximum, or no rounding - red.
    func testAStrainMapOpensOnItsPercentileWithZeroInTheMiddle() throws {
        var pixels = (0..<2_000).map { Float(sin(Double($0))) * 0.0117 }
        pixels[3] = 0.5; pixels[1_500] = -0.31
        let picture = image(pixels, width: 50), look = ResultLook.of(kind: "strain_exx")
        let extremes = try XCTUnwrap(ResultLook.extremes(of: picture))
        let ends = try XCTUnwrap(ResultLook.ends(extremes, scale: look.scale(for: .rdbu)))
        XCTAssertEqual(ends.low, -0.5); XCTAssertEqual(ends.high, 0.5)
        let window = look.window(of: picture, colormap: .rdbu)
        let low = ends.low + Double(window.low), high = ends.low + Double(window.high)
        XCTAssertEqual(high, 0.012, accuracy: 1e-6); XCTAssertEqual(low, -0.012, accuracy: 1e-6)
        XCTAssertEqual(ResultLook.shareBeyond(ResultLook.sample(picture), extremes: extremes, low: low, high: high), 2.0 / 2_000, accuracy: 1e-9)
        XCTAssertEqual(ResultLook.beyondText(2.0 / 2_000), "\(0.1.formatted()) % of the points lie beyond", "in the reader's own number format")
    }

    /// The limit is a number a person can read. Mutation: rounded to the nearest, or a power of ten off - red.
    func testTheLimitIsRoundedUpToTwoDigits() {
        for (value, rounded) in [(0.00594, 0.006), (0.0232, 0.024), (0.024, 0.024), (0.0999, 0.1), (1.21, 1.3), (12, 12), (1_234, 1_300), (0, 0), (Double(Float(10) * 0.001), 0.01)] {
            XCTAssertEqual(ResultLook.roundedUp(value), rounded, "\(value)")
        }
    }

    /// Nothing to leave out: one value everywhere, no finite value, or a map whose every value counts. Mutation: a window of no width - red.
    func testAMapWithNothingToLeaveOutOpensInFull() {
        let look = ResultLook.of(kind: "virtual_annulus")
        for pixels: [Float] in [[4, 4, 4, 4], [.nan, .nan], []] {
            let window = look.window(of: image(pixels), colormap: .gray)
            XCTAssertEqual(window.low, 0); XCTAssertEqual(window.high, 1)
        }
        let score = ResultLook.of(kind: "acom_full_score").window(of: image([0, 1, 100]), colormap: .viridis)
        XCTAssertEqual(score.low, 0); XCTAssertEqual(score.high, 1)
        XCTAssertNil(ResultLook.beyondText(0))
        XCTAssertEqual(ResultLook.beyondText(0.000_2), "Under \(0.1.formatted()) % of the points lie beyond")
        XCTAssertEqual(ResultLook.beyondText(0.25), "25 % of the points lie beyond")
    }

    /// A large map is sampled across its rows and columns, never down one column. Mutation: the plain step (a multiple of the width) - red.
    func testTheSampleOfALargeMapSeesEveryColumn() {
        let width = 1_024, height = 1_024
        let pixels = (0..<(width * height)).map { Float($0 % width) }
        let sample = ResultLook.sample(image(pixels, width: width))
        XCTAssertLessThanOrEqual(sample.count, 65_536)
        XCTAssertGreaterThan(Set(sample).count, 1_000, "the step repeats a few columns")
        XCTAssertEqual(ResultLook.quantile(0.5, of: sample) ?? 0, 511.5, accuracy: 6)
        XCTAssertEqual(ResultLook.quantile(0.25, of: [0, 1, 2, 3, 4, 5]), 1.25, "between neighbours, as numpy's quantile")
    }

    // MARK: Words

    /// On screen a stored unit has no underscore and a strain component its plain letters; the stored words do not change.
    func testStoredWordsReadAsAPersonWritesThem() {
        XCTAssertEqual(ResultWords.unit("log_intensity"), "log intensity")
        XCTAssertEqual(ResultWords.unit("rad"), "rad")
        XCTAssertEqual(ResultWords.name("Strain · ε_xx"), "Strain · εxx")
        XCTAssertEqual(ResultWords.name("Strain · ε_xy"), "Strain · εxy")
        XCTAssertEqual(ResultWords.name("Virtual detector · Annulus"), "Virtual detector · Annulus")
        let saved = SessionResultDescriptor(id: "strain_exx", kind: "strain_exx", displayName: "Strain · ε_xx", valueUnits: "strain", width: 4, height: 4,
                                            storage: .scalarFloat32, pixelSizeRow: nil, pixelSizeColumn: nil, pixelUnits: nil, provenance: [:])
        XCTAssertEqual(saved.shownName, "Strain · εxx", "in the list of saved results")
        XCTAssertEqual(saved.displayName, "Strain · ε_xx", "as the file holds it")
    }

    // MARK: A turn

    /// An angle is drawn over its whole turn, not from its smallest to its largest value, so one colour is one direction in every map, and
    /// 359° stands beside 1°. Mutation: minimum to maximum - red.
    func testAnAngleSpansItsWholeTurn() throws {
        let turn = 2 * Float.pi, look = ResultLook.of(kind: "dpc_angle"), picture = image([0, turn / 4, turn / 2, 0.999 * turn, .nan])
        let scale = look.scale(for: .twilight)
        XCTAssertEqual(scale, .turn(0...(2 * Double.pi)))
        let parts = ResultLook.normalized(picture, scale: scale)
        for (part, expected) in zip(parts, [0, 0.25, 0.5, 0.999, FloatImage.invalidDisplayValue]) { XCTAssertEqual(part, expected, accuracy: 1e-5) }
        XCTAssertEqual(ResultLook.normalized(image([turn * 1.25, -turn / 4]), scale: scale).map { ($0 * 100).rounded() }, [25, 75], "the next turn")
        let window = look.window(of: picture, colormap: .twilight)
        XCTAssertEqual(window.low, 0); XCTAssertEqual(window.high, 1)
        XCTAssertEqual(ResultLook.of(kind: "acom_full_phi1").scale(for: .twilight), scale, "an orientation's angle, in radians too")
        // On another colour map the angle still spans its turn; an object's phase only on the map that closes.
        XCTAssertEqual(look.scale(for: .viridis), .turn(0...(2 * Double.pi)))
        let phase = ResultLook.of(kind: "ptychography_object_phase")
        XCTAssertEqual(phase.scale(for: .rdbu), .symmetric)
        XCTAssertEqual(phase.scale(for: .viridis), .extremes)
        XCTAssertEqual(phase.scale(for: .twilight), .turn(-Double.pi...Double.pi))
    }
}

// MARK: - The window a person sets

@MainActor
final class ResultWindowTests: XCTestCase {
    private func product(_ kind: String, _ pixels: [Float]) -> DisplayedProduct {
        DisplayedProduct(kind: kind, displayName: kind, payload: .scalar(FloatImage(width: pixels.count, height: 1, pixels: pixels)), domain: .scan,
                         sampling: ProductSampling(row: 1, column: 1, units: "px"), valueUnits: "", quantitativeStatus: .relative)
    }

    private let strain: [Float] = (0..<1_000).map { $0 == 7 ? 0.4 : Float($0 % 21 - 10) * 0.001 }

    /// A window or a gamma set for one kind of result stays with it: before, a strain's narrow window or an image's gamma landed on
    /// whatever was shown next. Mutation: one window for all - red.
    func testAWindowSetByHandBelongsToItsKind() {
        let shown = ResultPresentation()
        shown.publish(product("strain_exx", strain))
        XCTAssertEqual(shown.contrast, .automatic)
        XCTAssertTrue(shown.opensWithAPart)
        let opened = (shown.displayRangeLo, shown.displayRangeHi)
        // To 0.08, on an axis from −0.01 to 0.4: the scale's own part 0.6, and zero in the middle takes the other end to 0.4.
        shown.moveHandle(\.high, to: 0.09 / 0.41); shown.resultGamma = 2
        XCTAssertEqual(shown.contrast, .byHand)
        shown.publish(product("acom_full_score", [0, 1, 2]))
        XCTAssertEqual(shown.displayRangeLo, 0); XCTAssertEqual(shown.displayRangeHi, 1); XCTAssertEqual(shown.resultGamma, 1)
        shown.publish(product("strain_exx", strain))
        XCTAssertEqual(shown.displayRangeLo, 0.4, accuracy: 1e-6); XCTAssertEqual(shown.displayRangeHi, 0.6, accuracy: 1e-6)
        XCTAssertEqual(shown.resultGamma, 2)
        shown.setContrast(.automatic)
        XCTAssertEqual(shown.displayRangeLo, opened.0); XCTAssertEqual(shown.displayRangeHi, opened.1)
        shown.setContrast(.fullRange)
        XCTAssertEqual(shown.contrast, .fullRange)
        XCTAssertEqual(shown.shareBeyondWindow, 0)
        shown.resetDisplay()
        XCTAssertEqual(shown.contrast, .automatic); XCTAssertEqual(shown.resultGamma, 1)
        XCTAssertEqual(shown.shareBeyondWindow, 0.001, accuracy: 1e-9)
    }

    /// The values the two ends of the bar stand for.
    private func bar(_ shown: ResultPresentation) throws -> (low: Double, high: Double) {
        try XCTUnwrap(shown.displayedValueRange(
            image: shown.resultImage, version: shown.resultVersion, regionReference: false, colormap: shown.resultColormap,
            rangeLo: shown.displayRangeLo, rangeHi: shown.displayRangeHi))
    }

    /// A window a person sets is two values: the bar keeps its numbers on another colour map and in the next run, also where that one's
    /// values do not reach them. Mutation: the window kept as parts of the scale - red.
    func testAWindowSetByHandKeepsItsValues() throws {
        let shown = ResultPresentation()
        shown.publish(product("acom_full_score", [0, 1, 2, 4]))
        shown.moveHandle(\.high, to: 0.5); shown.moveHandle(\.low, to: 0.25)
        func expect(_ low: Double, _ high: Double, _ words: String) throws {
            let ends = try bar(shown)
            XCTAssertEqual(ends.low, low, accuracy: 1e-5, words); XCTAssertEqual(ends.high, high, accuracy: 1e-5, words)
            XCTAssertEqual(shown.contrast, .byHand, words)
        }
        try expect(1, 2, "as set")
        shown.publish(product("acom_full_score", [0, 3, 16]))
        try expect(1, 2, "in a run with higher scores")
        XCTAssertEqual(shown.shareBeyondWindow, 1, accuracy: 1e-9)
        shown.publish(product("acom_full_score", [0.5, 1.25, 1.5]))
        try expect(1, 2, "in a run that ends below the window")
        XCTAssertEqual(Double(shown.handle(\.high)), 1, "the histogram ends at 1.5")
        shown.chooseColormap(.rdbu)
        try expect(-2, 2, "on a map with a middle: zero has it")
        shown.chooseColormap(.viridis)
        try expect(1, 2, "and back")
    }

    /// Where no value of the new result comes near the window it would be one flat colour, so it opens as it would without. Every value stays
    /// every value. Mutation: the window kept whatever the values are, or the full range kept as two values - red.
    func testAWindowThatMissesTheNextResultIsLeft() throws {
        let shown = ResultPresentation()
        shown.publish(product("acom_full_score", [1_000, 1_500, 2_000]))
        shown.moveHandle(\.low, to: 0.5)
        shown.publish(product("acom_full_score", [0, 1, 2]))
        XCTAssertEqual(shown.contrast, .automatic)
        XCTAssertEqual(try bar(shown).high, 2)
        shown.publish(product("acom_full_score", [1_000, 1_500, 2_500]))
        XCTAssertEqual(try bar(shown).low, 1_500, accuracy: 0.01, "it was not thrown away")
        shown.publish(product("strain_exx", strain))
        shown.setContrast(.fullRange)
        shown.publish(product("strain_exx", strain.map { $0 == 0.4 ? 10 : $0 }))
        XCTAssertEqual(shown.contrast, .fullRange)
        XCTAssertEqual(try bar(shown).high, 10)
        shown.publish(product("dpc_magnitude", [0, 1, 2]))
        shown.moveHandle(\.high, to: 0.5); shown.moveHandle(\.high, to: 1)
        shown.publish(product("dpc_magnitude", [0, 1, 8]))
        XCTAssertEqual(try bar(shown).high, 8, "handles back at both ends are every value, in the next run too")
    }

    /// The histogram runs from the minimum to the maximum, a strain's colours from −max to max: the handles stand at the window's values,
    /// and moving one keeps zero in the middle. Mutation: the window's parts used as they are, or one end moved alone - red.
    func testTheHistogramsHandlesStandAtTheWindowsValues() {
        let shown = ResultPresentation()
        shown.publish(product("strain_exx", strain))             // −0.01 … 0.4, window −0.01 … 0.01
        XCTAssertEqual(Double(shown.handle(\.low)), 0, accuracy: 1e-4)
        XCTAssertEqual(Double(shown.handle(\.high)), 0.02 / 0.41, accuracy: 1e-4)
        shown.moveHandle(\.high, to: Float(0.21 / 0.41))         // the value 0.2
        XCTAssertEqual(Double(shown.displayRangeHi), 0.75, accuracy: 1e-4)
        XCTAssertEqual(Double(shown.displayRangeLo), 0.25, accuracy: 1e-4)
    }

    /// A colour map picked for one image holds for the next one, not for a strain; twilight only where values repeat. Mutation: the
    /// product's own map always, or one pick for every result - red.
    func testAPickedColourMapHoldsForItsKindOfValue() {
        let shown = ResultPresentation()
        shown.seedInitialColormap(.magma)
        shown.publish(product("virtual_annulus", [0, 1]))
        XCTAssertEqual(shown.resultColormap, .magma, "the setting is for images")
        shown.chooseColormap(.inferno)
        shown.publish(product("strain_exx", strain))
        XCTAssertEqual(shown.resultColormap, .rdbu)
        XCTAssertFalse(shown.fittingColormaps.contains(.twilight))
        shown.publish(product("bragg_vector_map", [0, 1]))
        XCTAssertEqual(shown.resultColormap, .inferno)
        shown.publish(product("ptychography_object_phase", [0, 1]))
        XCTAssertTrue(shown.fittingColormaps.contains(.twilight))
        shown.chooseColormap(.twilight)
        shown.publish(product("strain_exx", strain))
        XCTAssertEqual(shown.resultColormap, .rdbu, "a strain does not repeat")
        let version = shown.resultVersion
        shown.replaceProduct(product("dpc_angle", [0, 1]))
        XCTAssertEqual(shown.resultColormap, .twilight, "a map read from a session opens as the run that made it did")
        XCTAssertEqual(shown.resultVersion, version, "the caller owns the bump")
        // Its two ends are one colour, so no window and no gamma takes them apart.
        shown.moveHandle(\.low, to: 0.2); shown.resultGamma = 2
        XCTAssertEqual(shown.displayRangeLo, 0); XCTAssertEqual(shown.displayRangeHi, 1); XCTAssertEqual(shown.resultGamma, 1)
    }

    /// "Reset Range" goes back to the automatic window, and from there to every value. The histogram's own reset moved the two handles one
    /// after the other: on a diverging map each took the other with it, and the window ended at neither. Mutation: that reset - red.
    func testResetRangeGoesBackToAutomaticAndThenToEveryValue() {
        let shown = ResultPresentation()
        shown.publish(product("strain_exx", strain))
        let opened = (shown.displayRangeLo, shown.displayRangeHi)
        shown.moveHandle(\.high, to: Float(0.21 / 0.41))
        XCTAssertTrue(shown.resetsToAutomatic)
        shown.resetContrast()
        XCTAssertEqual(shown.contrast, .automatic)
        XCTAssertEqual(shown.displayRangeLo, opened.0); XCTAssertEqual(shown.displayRangeHi, opened.1)
        XCTAssertFalse(shown.resetsToAutomatic)
        shown.resetContrast()
        XCTAssertEqual(shown.displayRangeLo, 0); XCTAssertEqual(shown.displayRangeHi, 1)
        XCTAssertEqual(Double(shown.handle(\.low)), 0); XCTAssertEqual(Double(shown.handle(\.high)), 1, "both handles at their ends: the button goes")
        // A map that opens in full has one step only.
        shown.publish(product("acom_full_score", [0, 1, 2]))
        shown.moveHandle(\.high, to: 0.5)
        XCTAssertFalse(shown.resetsToAutomatic)
        shown.resetContrast()
        XCTAssertEqual(shown.displayRangeHi, 1)
    }

    /// One bad fit a thousand times the strains: the map opens on them, and a handle can go closer still. Mutation: half a percent of the
    /// range as the least window - red.
    func testANarrowWindowCanBeNarrowedFurther() {
        let shown = ResultPresentation()
        shown.publish(product("strain_exx", strain.map { $0 == 0.4 ? 10 : $0 }))   // −0.01 … 10, window −0.01 … 0.01
        XCTAssertEqual(Double(shown.displayRangeHi), 0.500_5, accuracy: 1e-5)
        shown.moveHandle(\.high, to: Float(0.015 / 10.01))                         // the value 0.005
        XCTAssertEqual(Double(shown.displayRangeHi), 0.500_25, accuracy: 1e-5)
        XCTAssertEqual(Double(shown.displayRangeLo), 0.499_75, accuracy: 1e-5)
    }

    /// A reconstruction's next product starts with its own window; the strain set by hand keeps its. Mutation: every kind reset - red.
    func testAResetOfOneKindLeavesTheOthers() {
        let shown = ResultPresentation()
        shown.publish(product("strain_exx", strain))
        shown.moveHandle(\.high, to: Float(0.21 / 0.41))
        let byHand = shown.displayRangeHi
        shown.publish(product("parallax_corrected_phase", [-1, 0, 2]))
        shown.moveHandle(\.high, to: 0.5)
        shown.resetDisplay(of: "parallax_corrected_phase")
        XCTAssertEqual(shown.contrast, .automatic)
        shown.publish(product("strain_exx", strain))
        XCTAssertEqual(shown.contrast, .byHand)
        XCTAssertEqual(shown.displayRangeHi, byHand, accuracy: 1e-6)
    }

    /// Twilight picked for an object's phase is no pick for the strains, which are signed too but do not repeat. Mutation: one pick for
    /// both - red.
    func testTheMapPickedForAPhaseIsNotTheStrains() {
        let shown = ResultPresentation()
        shown.publish(product("strain_exx", strain))
        shown.chooseColormap(.viridis)
        shown.publish(product("ptychography_object_phase", [0, 1]))
        XCTAssertEqual(shown.resultColormap, .rdbu)
        shown.chooseColormap(.twilight)
        shown.publish(product("strain_eyy", strain))
        XCTAssertEqual(shown.resultColormap, .viridis)
        shown.publish(product("ptychography_object_phase", [0, 1]))
        XCTAssertEqual(shown.resultColormap, .twilight)
    }

    /// The region reference is an image like the others: its hot pixel does not take the contrast, and a new dataset's has its own.
    /// Mutation: the full range, or the window of the reference before - red.
    func testTheRegionReferenceOpensWithoutItsHotPixels() {
        let shown = ResultPresentation()
        var pixels = (0..<10_000).map { 100 + Float($0 % 100) }
        pixels[17] = 60_000
        let window = shown.regionReferenceWindow(of: FloatImage(width: 100, height: 100, pixels: pixels), version: 1)
        XCTAssertEqual(Double(window.high), 99 / 59_900, accuracy: 1e-4)
        let next = shown.regionReferenceWindow(of: FloatImage(width: 50, height: 2, pixels: (0..<100).map(Float.init)), version: 1)
        XCTAssertEqual(Double(next.high), 0.995, accuracy: 0.01)
        XCTAssertTrue(shown.regionReferenceWindow(of: nil, version: 1) == (0, 1))
    }

    /// The range is read from the map once for each product, also for a caller that bumps the version later. Mutation: the caches kept
    /// over a replaced product - red.
    func testAReplacedProductHasItsOwnRange() {
        let shown = ResultPresentation()
        shown.publish(product("strain_exx", strain))
        XCTAssertEqual(shown.resultExtremes?.high, Double(Float(0.4)))
        XCTAssertGreaterThan(shown.shareBeyondWindow, 0)
        shown.replaceProduct(product("strain_eyy", strain.map { $0 == 0.4 ? 0 : $0 }))
        XCTAssertEqual(shown.resultExtremes?.high ?? 0, 0.01, accuracy: 1e-6)
        XCTAssertEqual(shown.shareBeyondWindow, 0)
    }
}
