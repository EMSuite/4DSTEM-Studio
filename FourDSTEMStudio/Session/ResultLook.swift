//
//  ResultLook.swift
//  Role: how a result opens on screen: its colour map, the values the two ends of that map stand for, and the contrast window between
//        them. One rule by the kind of the product, so a run, a room entered again and a map read from a session open alike. Brightness is
//        gray; colour is for quantities; what repeats after a full turn gets a map that closes and always spans the whole turn. Display
//        only: no value, statistic or exported number is touched.
//

import Foundation
#if canImport(DSTEMCore)
import DSTEMCore
#endif
import ShellMetal

package nonisolated struct ResultLook: Equatable, Sendable {
    /// What a result's values are, which decides the colours.
    package enum Family: Hashable, CaseIterable, Sendable {
        /// Brightness: a virtual image, the Bragg vector map, an amplitude.
        case intensity
        /// A quantity from low to high: a score, a distance, a count, a group's number.
        case quantity
        /// A quantity with a sign, its zero in the middle of the map: a strain, a phase that is not wrapped or spans a part of a turn.
        case signed
        /// An angle or a phase whose two ends are the same thing.
        case cyclic

        /// The colour map a result of this family opens in. A person's own choice goes before it (`ResultPresentation.resultColormap`).
        package var colormap: ColormapKind {
            switch self {
            case .intensity: .gray
            case .quantity: .viridis
            case .signed: .rdbu
            case .cyclic: .twilight
            }
        }
    }

    /// The contrast window a result opens with.
    package enum Opening: Equatable, Sendable {
        /// Every value it holds.
        case fullRange
        /// Between two quantiles of its values, so a few hot or dead points do not take the contrast.
        case quantiles(ClosedRange<Double>)
        /// From −L to L, L the quantile of the absolute values rounded up to two digits: one bad fit does not wash the map out.
        case limit(Double)
    }

    /// The values the two ends of the colour map stand for while the window is open to the full.
    package enum Scale: Equatable, Sendable {
        case extremes
        case symmetric
        case turn(ClosedRange<Double>)
    }

    package let family: Family
    package var opening = Opening.fullRange
    /// One turn in the product's own unit, where its values repeat.
    package var turn: ClosedRange<Double>?

    /// An image keeps the middle 99 % of its values, as in Electron Microscopy Studio.
    package static let imageQuantiles = 0.005...0.995
    /// How many of an image's values its window is worked out from. A detector dragged over the pattern makes a new image at every step, on
    /// the main thread: 65 536 values take up to 5 ms to sort, these under 0.5 ms, and the quantiles move by a tenth of a percent.
    static let imageSample = 8_192
    /// A strain map keeps 99.8 % of its points.
    package static let strainQuantile = 0.998

    /// The look of a product by its kind; a kind no room here writes (a file from elsewhere) goes by its unit.
    package static func of(kind: String, units: String = "") -> ResultLook {
        if kind.hasPrefix("virtual_") || kind == "acom_region_reference" || kind == "ptychography_object_amplitude"
            || ["parallax_preprocess", "parallax_alignment", "parallax_subpixel_bf"].contains(kind) {
            return ResultLook(family: .intensity, opening: .quantiles(imageQuantiles))
        }
        // The map holds a logarithm, and its beam is one place among many: every value has its gray, as the pattern's log display has.
        // The probe is a small bright spot in a dark field: quantiles of the field would cut its middle off.
        if kind == "bragg_vector_map" || kind == "ptychography_probe_amplitude" { return ResultLook(family: .intensity) }
        // "difference" is A − B of two saved results: a bad fit in either is one in it too.
        if ["strain_exx", "strain_eyy", "strain_exy", "strain_theta", "difference"].contains(kind) {
            return ResultLook(family: .signed, opening: .limit(strainQuantile))
        }
        if kind.hasPrefix("idpc_") || ["parallax_corrected_phase", "parallax_depth"].contains(kind) { return ResultLook(family: .signed) }
        // An object's phase is wrapped too, but a thin specimen spans a few tenths of a radian: over a full turn it would be one flat
        // colour. It opens on the signed map, its zero in the middle; Twilight, which spans the turn, is there to pick for a thick one.
        if kind == "ptychography_object_phase" { return ResultLook(family: .signed, turn: -Double.pi...Double.pi) }
        if kind == "ptychography_probe_phase" { return ResultLook(family: .cyclic, turn: -Double.pi...Double.pi) }
        if kind == "dpc_angle" { return ResultLook(family: .cyclic, turn: 0...(2 * Double.pi)) }
        // The middle Euler angle, 0 to π, does not repeat.
        if kind.hasPrefix("acom_"), ["in_plane", "phi1", "phi2"].contains(where: { kind.hasSuffix("_" + $0) }) {
            return ResultLook(family: .cyclic, turn: 0...(2 * Double.pi))
        }
        if units.contains("intensity") { return ResultLook(family: .intensity) }
        return ResultLook(family: .quantity)
    }

    // MARK: Values and colours

    package func scale(for colormap: ColormapKind) -> Scale {
        if colormap.isDiverging { return .symmetric }
        guard let turn, family == .cyclic || colormap.isCyclic else { return .extremes }
        return .turn(turn)
    }

    /// The smallest and the largest finite value; nil for an image without one. A pass over every pixel: the owner of what is on screen
    /// keeps the answer (`ResultPresentation`).
    package static func extremes(of image: FloatImage) -> (low: Double, high: Double)? {
        let (low, high) = image.minMax
        return low.isFinite && high.isFinite ? (Double(low), Double(high)) : nil
    }

    /// The values the colour map's ends stand for, from the image's extremes; nil for an image without a finite value.
    package static func ends(_ extremes: (low: Double, high: Double)?, scale: Scale) -> (low: Double, high: Double)? {
        if case .turn(let turn) = scale { return (turn.lowerBound, turn.upperBound) }
        guard let extremes, scale == .symmetric else { return extremes }
        let magnitude = max(abs(extremes.low), abs(extremes.high))
        return (-magnitude, magnitude)
    }

    /// The image's place on the colour map, 0 to 1; a point without a value gets the sentinel the renderers draw as "no data".
    package static func normalized(_ image: FloatImage, scale: Scale) -> [Float] {
        guard case .turn(let turn) = scale else { return image.normalized(symmetric: scale == .symmetric) }
        let low = Float(turn.lowerBound), span = Float(turn.upperBound - turn.lowerBound)
        return image.pixels.map { value in
            guard value.isFinite else { return FloatImage.invalidDisplayValue }
            let part = (value - low) / span
            // A value past the end of the turn is the same angle on the next one.
            return (0...1).contains(part) ? part : part - part.rounded(.down)
        }
    }

    // MARK: The window a result opens with

    /// The narrowest window the renderers draw, as a part of the scale (`Colormaps.metal`, `AppState.applyColormap`).
    package static let leastWindow: Float = 1e-6

    /// The window, as parts of the scale (0 to 1).
    package func window(of image: FloatImage, colormap: ColormapKind) -> (low: Float, high: Float) {
        let scale = scale(for: colormap), full: (Float, Float) = (0, 1)
        if case .turn = scale { return full }
        guard opening != .fullRange, let ends = Self.ends(Self.extremes(of: image), scale: scale), ends.high > ends.low else { return full }
        let edges: (low: Double, high: Double)
        switch opening {
        case .fullRange: return full
        case .quantiles(let quantiles) where !colormap.isDiverging:
            let values = Self.sample(image, limit: Self.imageSample)
            guard let low = Self.quantile(quantiles.lowerBound, of: values), let high = Self.quantile(quantiles.upperBound, of: values) else { return full }
            edges = (low, high)
        case .quantiles(let quantiles): edges = Self.limits(of: image, quantile: quantiles.upperBound)
        case .limit(let quantile): edges = Self.limits(of: image, quantile: quantile)
        }
        // Nearly every point has the same value: a window of no width would leave two colours.
        guard edges.high > edges.low else { return full }
        return Self.parts(from: max(edges.low, ends.low), to: min(edges.high, ends.high), of: ends)
    }

    /// The part of the scale between two values: 0 to 1 within its ends, past them for values past them.
    package static func parts(from low: Double, to high: Double, of ends: (low: Double, high: Double)) -> (low: Float, high: Float) {
        let span = ends.high - ends.low, from = (low - ends.low) / span, to = (high - ends.low) / span, least = Double(leastWindow)
        if to - from >= least { return (Float(from), Float(to)) }
        // One value a million times the rest. Over the full range the picture would be black but for that point, so it is drawn on the
        // narrowest window about its values; the bar says which values that window spans.
        let start = min(max((from + to - least) / 2, 0), 1 - least)
        return (Float(start), Float(start + least))
    }

    /// The window a result opens with, in its own values; nil for an image without a finite value.
    package func openingValues(of image: FloatImage, colormap: ColormapKind) -> (low: Double, high: Double)? {
        guard let ends = Self.ends(Self.extremes(of: image), scale: scale(for: colormap)) else { return nil }
        let window = window(of: image, colormap: colormap), span = ends.high - ends.low
        return (ends.low + span * Double(window.low), ends.low + span * Double(window.high))
    }

    private static func limits(of image: FloatImage, quantile: Double) -> (low: Double, high: Double) {
        let limit = Self.quantile(quantile, of: sample(image) { abs($0) }).map(roundedUp) ?? 0
        return (-limit, limit)
    }

    /// `value` rounded up to two digits: 0.00594 is 0.006, 0.0232 is 0.024.
    package static func roundedUp(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return 0 }
        let exponent = Int(floor(log10(value))) - 1
        // A power of ten above one is exact, one below is not: divide or multiply by the exact one, so 0.0232 becomes 0.024 and not
        // 0.024000000000000004.
        let power = pow(10, Double(abs(exponent)))
        let digits = exponent < 0 ? value * power : value / power
        // A hair less: 0.01 as a 32-bit number lies just above 0.01, and is not 0.011.
        let whole = (digits - 1e-6 * digits).rounded(.up)
        return exponent < 0 ? whole / power : whole * power
    }

    /// Up to 65 536 of the image's finite values, sorted. The step between them shares no factor with the row's width, so a sample never
    /// is a few columns of the picture; the same picture always gives the same sample.
    package static func sample(_ image: FloatImage, limit: Int = 65_536, _ value: (Float) -> Float = { $0 }) -> [Float] {
        var step = max(1, (image.pixels.count + limit - 1) / limit)
        while step > 1, greatestCommonDivisor(step, max(image.width, 1)) != 1 { step += 1 }
        var values: [Float] = []
        values.reserveCapacity(image.pixels.count / step + 1)
        for index in stride(from: 0, to: image.pixels.count, by: step) where image.pixels[index].isFinite { values.append(value(image.pixels[index])) }
        values.sort()
        return values
    }

    private static func greatestCommonDivisor(_ a: Int, _ b: Int) -> Int { b == 0 ? a : greatestCommonDivisor(b, a % b) }

    /// The quantile of sorted values, between neighbours as numpy's default is.
    package static func quantile(_ share: Double, of sorted: [Float]) -> Double? {
        guard let last = sorted.last else { return nil }
        let place = min(max(share, 0), 1) * Double(sorted.count - 1), below = Int(place)
        guard below + 1 < sorted.count else { return Double(last) }
        let low = Double(sorted[below]), high = Double(sorted[below + 1])
        return low + (high - low) * (place - Double(below))
    }

    /// What the bar says of the points outside the window, nil for none. `short` is for a place without room for the sentence.
    package static func beyondText(_ share: Double, short: Bool = false) -> String? {
        guard share > 0 else { return nil }
        let percent = share * 100, words = short ? "beyond" : "of the points lie beyond"
        if percent < 0.1 { return "Under \(0.1.formatted()) % \(words)" }
        return "\(percent.formatted(.number.precision(.fractionLength(percent < 10 ? 1 : 0)))) % \(words)"
    }

    /// The longest line `beyondText` writes: its place beside the bar is kept, so the map does not move when a first point comes to lie beyond.
    package static var longestBeyondText: String { beyondText(1e-9) ?? "" }

    /// The share of the points whose value lies outside `low` to `high`, 0 to 1. `sorted` are the points' values, or a sample of a large
    /// map's (`sample`: 65 536 of them, right to a few hundredths of a percent), so a dragged handle costs two searches and not a pass over
    /// the map. `extremes` are the whole map's: one point beyond, which a sample may miss, still counts.
    package static func shareBeyond(_ sorted: [Float], extremes: (low: Double, high: Double), low: Double, high: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let slack = (high - low) * 1e-5, from = Float(low - slack), to = Float(high + slack)
        let beyond = firstIndex(in: sorted) { $0 >= from } + sorted.count - firstIndex(in: sorted) { $0 > to }
        guard beyond == 0 else { return Double(beyond) / Double(sorted.count) }
        return Float(extremes.low) < from || Float(extremes.high) > to ? 0.5 / Double(sorted.count) : 0
    }

    /// The place of the first value that passes, where all after it pass too; the count for none.
    private static func firstIndex(in sorted: [Float], where passes: (Float) -> Bool) -> Int {
        var low = 0, high = sorted.count
        while low < high {
            let middle = (low + high) / 2
            if passes(sorted[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}

extension DisplayedProduct {
    /// How this product is drawn, by its kind.
    package nonisolated var look: ResultLook { ResultLook.of(kind: kind, units: valueUnits) }
}

/// A result's stored words as a reader writes them. The stored ones stay: files, sessions and scripts compare them.
package nonisolated enum ResultWords {
    /// "log_intensity" is "log intensity", "detector_px" is "detector px".
    package static func unit(_ stored: String) -> String { stored.replacing("_", with: " ") }

    /// "Strain · ε_xx" is "Strain · εxx": there is no lowered y in the font's letters, so all three components are written alike.
    package static func name(_ stored: String) -> String {
        ["xx", "yy", "xy"].reduce(stored) { $0.replacing("ε_" + $1, with: "ε" + $1) }
    }
}

extension SessionResultDescriptor {
    /// The name as a person reads it, in the list of saved results and in the status line; `displayName` is what the file holds.
    package nonisolated var shownName: String { ResultWords.name(displayName) }
}

/// Where the contrast window of the shown result comes from.
package nonisolated enum ResultContrast: String, Hashable, Sendable {
    case automatic
    case fullRange = "full_range"
    case byHand = "by_hand"
}
