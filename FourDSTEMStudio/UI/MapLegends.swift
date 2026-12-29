//
//  MapLegends.swift
//  The legends of maps that have no colour strip: the inverse pole figure keys and the named classes.
//

import ShellControls
import ShellInspector
import ShellLayout
import ShellMetal
import simd
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DiffractoCore
import DiffractoOrientation
import DSTEMCore
import DSTEMSession
#endif

// MARK: - IPF legends

/// Shared barycentric triangle key behind `CubicIPFLegend` and
/// `HexagonalIPFLegend`: same drawing, differing only in the corner
/// directions, the color function and the corner labels.
///
/// The three corner directions are kept as separate stored properties rather
/// than inlined into the blend expression below: the single-expression form
/// (three vectors normalized and combined inline) exceeded Xcode 26.6's
/// type-checker budget (CI run #1) even though Xcode 27 accepts it.
private struct IPFTriangleLegend: View {
    let leftDirection: SIMD3<Double>
    let rightDirection: SIMD3<Double>
    let topDirection: SIMD3<Double>
    let leftLabel: String
    let topLabel: String
    let rightLabel: String
    let colorFunction: (SIMD3<Double>) -> SIMD3<Float>
    let labelRowWidth: CGFloat
    let accessibilityLabelText: String

    var body: some View {
        VStack(spacing: 1) {
            Canvas { context, size in
                let left = SIMD2<Double>(4, Double(size.height - 3))
                let right = SIMD2<Double>(Double(size.width - 4), Double(size.height - 3))
                let top = SIMD2<Double>(Double(size.width / 2), 3)
                let steps = 36
                let radius = max(1.4, Double(size.width) / Double(steps) * 0.65)
                for topIndex in 0...steps {
                    for rightIndex in 0...(steps - topIndex) {
                        let wt = Double(topIndex) / Double(steps)
                        let wr = Double(rightIndex) / Double(steps)
                        let wl = 1 - wt - wr
                        let point = left * wl + right * wr + top * wt
                        let blended = leftDirection * wl + rightDirection * wr + topDirection * wt
                        let direction = simd_normalize(blended)
                        let rgb = colorFunction(direction)
                        let rect = CGRect(x: point.x - radius, y: point.y - radius,
                                          width: radius * 2, height: radius * 2)
                        context.fill(Path(ellipseIn: rect), with: .color(Color(
                            red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z)
                        )))
                    }
                }
            }
            .frame(width: Self.triangleSize.width, height: Self.triangleSize.height)
            HStack {
                Text(leftLabel)
                Spacer()
                Text(topLabel)
                Spacer()
                Text(rightLabel)
            }
            .font(.caption2.monospacedDigit())
            // Drawing geometry, not a text layout: the corner labels are part
            // of the key and must sit under the triangle's corners.
            .frame(width: labelRowWidth)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabelText)
    }

    private static let triangleSize = CGSize(width: 116, height: 62)
}

/// Compact sampled m-3m inverse-pole-figure key. The map and legend share the
/// same color function, keeping the on-screen key aligned with exported pixels.
struct CubicIPFLegend: View {
    var body: some View {
        IPFTriangleLegend(
            leftDirection: SIMD3<Double>(0, 0, 1),
            rightDirection: simd_normalize(SIMD3<Double>(1, 0, 1)),
            topDirection: simd_normalize(SIMD3<Double>(1, 1, 1)),
            leftLabel: "001",
            topLabel: "111",
            rightLabel: "101",
            colorFunction: ACOMCrystalSymmetry.cubic.ipfColor(direction:),
            labelRowWidth: 132,
            accessibilityLabelText: "Cubic inverse pole figure color key: 001 red, 101 green, 111 blue"
        )
    }
}

/// Native 6/mmm key sharing the production hexagonal color function. Corner
/// directions, labels and colours come from `ACOMCrystalSymmetry.hexagonalKeyCorners`.
struct HexagonalIPFLegend: View {
    var body: some View {
        let corners = ACOMCrystalSymmetry.hexagonalKeyCorners
        IPFTriangleLegend(
            leftDirection: corners[0].direction,
            rightDirection: corners[1].direction,
            topDirection: corners[2].direction,
            leftLabel: corners[0].label,
            topLabel: corners[2].label,
            rightLabel: corners[1].label,
            colorFunction: ACOMCrystalSymmetry.hexagonal.ipfColor(direction:),
            // Wider than the cubic key because the hexagonal indices are four
            // characters.
            labelRowWidth: 142,
            accessibilityLabelText: "Hexagonal inverse pole figure color key: "
                + "\(corners[0].label) red, \(corners[1].label) green, \(corners[2].label) blue"
        )
    }
}

/// Which IPF key a map shows: a pure function of the symmetry so the choice is tested.
/// `.identity` (unreduced) keeps the cubic key it always had.
enum IPFLegendKind: Equatable {
    case cubic, hexagonal, monoclinic
    /// A Laue class without a drawn key of its own: its fundamental zone, coloured by the kit's key (#293).
    case other(LaueClass)

    static func kind(for symmetry: ACOMCrystalSymmetry?) -> IPFLegendKind {
        switch symmetry {
        case .hexagonal: return .hexagonal
        case .monoclinic: return .monoclinic
        case .cubic, .identity, .none: return .cubic
        }
    }

    /// The key of a phase's own symmetry: the three drawn keys for m-3m, 6/mmm and 2/m (the same native colours), the
    /// fundamental zone for the other eight; nil (not known) keeps the cubic key, as for ACOM.
    static func kind(forLaueClass laueClass: LaueClass?) -> IPFLegendKind {
        switch laueClass {
        case .mThreeBarM?, nil: return .cubic
        case .sixOverMmm?: return .hexagonal
        case .twoOverM?: return .monoclinic
        case let laue?: return .other(laue)
        }
    }
}

/// The IPF key of a Laue class with no drawn key: the kit's sample of its fundamental zone in stereographic projection along
/// the zone's own mean direction, each dot coloured by the kit's key for that class, so the key and the map cannot disagree.
/// No corner labels: the zone's corners differ per class; the class's symbol names it.
struct FundamentalZoneIPFLegend: View {
    let laueClass: LaueClass
    /// Sampled and coloured once per key, not on every draw.
    private let dots: [(x: Double, y: Double, rgb: SIMD3<Float>)]

    init(laueClass: LaueClass) {
        self.laueClass = laueClass
        dots = Self.dots(laueClass)
    }

    private static func dots(_ laue: LaueClass) -> [(x: Double, y: Double, rgb: SIMD3<Float>)] {
        let symmetry = CrystalOrientationSymmetry(laueClass: laue)
        guard let poles = try? symmetry.sampleFundamentalZone(count: 1500), !poles.isEmpty else { return [] }
        let mean = simd_normalize(poles.reduce(SIMD3<Double>(repeating: 0), +))
        let helper = abs(mean.z) < 0.9 ? SIMD3<Double>(0, 0, 1) : SIMD3<Double>(1, 0, 0)
        let u = simd_normalize(simd_cross(helper, mean)), v = simd_cross(mean, u)
        return poles.compactMap { p in
            let d = simd_normalize(p), w = simd_dot(d, mean)
            guard w > -0.999, let c = try? symmetry.ipfColor(direction: d, key: .native) else { return nil }
            return (simd_dot(d, u) / (1 + w), simd_dot(d, v) / (1 + w), c)
        }
    }

    var body: some View {
        VStack(spacing: 1) {
            Canvas { context, size in
                guard let minX = dots.map(\.x).min(), let maxX = dots.map(\.x).max(),
                      let minY = dots.map(\.y).min(), let maxY = dots.map(\.y).max() else { return }
                let scale = min((size.width - 6) / max(1e-6, maxX - minX), (size.height - 6) / max(1e-6, maxY - minY))
                let ox = (size.width - (maxX - minX) * scale) / 2, oy = (size.height - (maxY - minY) * scale) / 2
                for dot in dots {
                    let x = ox + (dot.x - minX) * scale, y = oy + (maxY - dot.y) * scale
                    context.fill(Path(ellipseIn: CGRect(x: x - 1.8, y: y - 1.8, width: 3.6, height: 3.6)),
                                 with: .color(Color(red: Double(dot.rgb.x), green: Double(dot.rgb.y), blue: Double(dot.rgb.z))))
                }
            }
            .frame(width: 96, height: 72)
            Text(laueClass.symbol)
                .font(.caption2.monospacedDigit())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Inverse pole figure color key of Laue class \(laueClass.symbol): its fundamental zone, "
                            + "each direction in its colour")
    }
}

/// Native 2/m key: the half-disk of the fundamental zone, b at the centre of the flat edge,
/// polar angle from b as radius (0 to 90 degrees), azimuth about b from a (right) round the
/// top (z) to -a (left, the same direction as a, hence the same colour). Every dot is coloured
/// by `ACOMCrystalSymmetry.monoclinic.ipfColor`, so key and map cannot disagree.
struct MonoclinicIPFLegend: View {
    var body: some View {
        VStack(spacing: 1) {
            Canvas { context, size in
                let centre = CGPoint(x: size.width / 2, y: size.height - 3)
                let outer = Double(min(size.width / 2 - 4, size.height - 6))
                let rings = 20, spokes = 72
                for ring in 0...rings {
                    let tilt = Double(ring) / Double(rings) * .pi / 2
                    let count = ring == 0 ? 1 : spokes
                    for spoke in 0..<count {
                        // Azimuth 0 at the right, rising anticlockwise over the top.
                        let azimuth = ring == 0 ? 0 : Double(spoke) / Double(spokes) * .pi
                        let direction = SIMD3<Double>(sin(tilt) * cos(azimuth), cos(tilt),
                                                      sin(tilt) * sin(azimuth))
                        let rgb = ACOMCrystalSymmetry.monoclinic.ipfColor(direction: direction)
                        let radius = Double(ring) / Double(rings) * outer
                        let x = Double(centre.x) + radius * cos(azimuth)
                        let y = Double(centre.y) - radius * sin(azimuth)
                        let dot = max(1.6, outer / Double(rings) * 0.9)
                        context.fill(Path(ellipseIn: CGRect(x: x - dot, y: y - dot,
                                                            width: dot * 2, height: dot * 2)),
                                     with: .color(Color(red: Double(rgb.x), green: Double(rgb.y),
                                                        blue: Double(rgb.z))))
                    }
                }
            }
            .frame(width: 116, height: 62)
            HStack {
                Text("a")
                Spacer()
                Text("b")
                Spacer()
                Text("a")
            }
            .font(.caption2.monospacedDigit())
            .frame(width: 132)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Monoclinic inverse pole figure color key: half disk, b white at the centre, "
                            + "saturation grows with the angle from b, hue turns with the azimuth, "
                            + "a green at both ends")
    }
}

// MARK: - Categorical legend

/// What a categorical map's colours mean, as swatch rows: the phase map (one
/// row per phase plus the hatched "Not indexed") and the diffraction-group map
/// (one swatch per group). A continuous colorbar says nothing for either —
/// the numbers are labels, not quantities (polish drive 2026-10-01).
///
/// Pure rows, so the data path is unit-tested; the view only draws them.
struct CategoricalLegendRow {
    let label: String
    let color: PhaseMapPresentation.RGB
    /// The second tone of a hatched swatch; nil = solid.
    let stripe: PhaseMapPresentation.RGB?
}

enum CategoricalLegendRows {
    /// The map's own legend minus the sub-rows: "of which challenged" is a
    /// subset of the matrix row and a reason one of the not-indexed row, counts
    /// for the inspector, not colours a reader needs to decode the map.
    static func phaseMap(_ map: PhaseMap, detail: PhaseMapPresentation.RunDetail? = nil) -> [CategoricalLegendRow] {
        PhaseMapPresentation.legend(map, detail: detail)
            .filter { !$0.label.hasPrefix("of which") }
            .map { CategoricalLegendRow(label: $0.label, color: $0.color, stripe: $0.stripe) }
    }

    /// Group `g` (0-based) as the group map paints it: the displayed
    /// colormap at the value's place in the displayed range, through the
    /// same gamma the colorbar uses. Labels are 1-based, as the inspector's
    /// group sizes read.
    static func groups(count: Int, colormap: ColormapKind, low: Double, high: Double,
                       gamma: Float) -> [CategoricalLegendRow] {
        guard count > 0 else { return [] }
        let lut = Colormaps.lutRGBA(colormap, count: 256)
        return (0..<count).map { group in
            let t = high > low ? min(1, max(0, (Double(group) - low) / (high - low))) : 0
            let mapped = pow(Float(t), 1 / max(gamma, 0.05))
            let offset = min(255, Int((mapped * 255).rounded())) * 4
            return CategoricalLegendRow(
                label: "\(group + 1)", color: (lut[offset], lut[offset + 1], lut[offset + 2]), stripe: nil)
        }
    }
}

/// The swatch legend itself, on the same dark plate the IPF key and the scale
/// bar use (it sits on scientific image data).
struct CategoricalLegend: View {
    let title: String?
    let rows: [CategoricalLegendRow]
    /// Group keys are short numbers and flow into a grid; phase names are
    /// words and stack, one per line.
    var compactColumns: Int?

    /// A phase name truncates rather than widening the legend over the map.
    private static let nameWidth: CGFloat = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let title {
                Text(title).foregroundStyle(.white.opacity(0.75))
            }
            if let columns = compactColumns {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .leading),
                                         count: max(1, min(columns, rows.count))),
                          alignment: .leading, spacing: 3) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 3) {
                            LegendSwatch(color: row.color, stripe: row.stripe)
                            Text(row.label).monospacedDigit()
                        }
                    }
                }
            } else {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 5) {
                        LegendSwatch(color: row.color, stripe: row.stripe)
                        Text(row.label)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: Self.nameWidth, alignment: .leading)
                            .help(row.label)
                    }
                }
            }
        }
        .font(.caption2)
        .foregroundStyle(.white)
        .padding(7)
        .background(Color.black.opacity(0.48), in: RoundedRectangle(cornerRadius: 4))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((title.map { $0 + ": " } ?? "")
                            + rows.map(\.label).joined(separator: ", "))
    }
}
