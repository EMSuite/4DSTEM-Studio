//
//  SyntheticSources.swift
//  The made-up cubes and the strained lattice that more than one test file reads. They stand here, away from the tests that need the app,
//  so that the package's own tests, which also run in the iPad Simulator, have them too.
//

import DSTEMCore
import DSTEMSession
import Foundation

/// A small source whose root voltage attribute is whatever the test says (nil = the format has none).
actor VoltageFixtureSource: FourDDataSource {
    static let descriptor = DatasetDescriptor(
        filePath: "/synthetic/voltage-fixture.h5", datasetPath: "/data",
        shape: [2, 3, 4, 6], dtypeDescription: "float32", chunkShape: nil
    )
    private let voltage: Double?

    init(voltage: Double?) { self.voltage = voltage }

    func discoverPrimaryDataset() throws -> DatasetDescriptor { Self.descriptor }
    nonisolated func loadPushdown(for view: LoadView) -> LoadPushdown { .none }

    func readPattern(_ view: LoadView, ry: Int, rx: Int) throws -> [Float] {
        let d = view.descriptor
        var pixels = [Float](repeating: 0, count: d.qy * d.qx)
        for qy in 0..<d.qy { for qx in 0..<d.qx { pixels[qy * d.qx + qx] = Float(ry * 7 + rx * 3 + qy * 5 + qx) } }
        return pixels
    }

    func readScanRow(_ view: LoadView, ry: Int) throws -> [Float] {
        var row = [Float]()
        for x in 0..<view.descriptor.rx { row += try readPattern(view, ry: ry, rx: x) }
        return row
    }

    func readScanTile(_ view: LoadView, yRange: Range<Int>) throws -> FourDScanTile {
        var pixels = [Float]()
        for y in yRange { pixels += try readScanRow(view, ry: y) }
        return FourDScanTile(
            yRange: yRange, scanWidth: view.descriptor.rx,
            detectorHeight: view.descriptor.qy, detectorWidth: view.descriptor.qx, pixels: pixels
        )
    }

    func readDoubleAttribute(_ name: String, onObjectPath path: String) -> Double? {
        name == AcceleratingVoltage.attributeName && path == "/" ? voltage : nil
    }
    func pixelCalibration() -> PixelCalibration? { nil }
}

/// Integer-valued, deterministic patterns, generated at SOURCE coordinates and
/// cut through the view like a real reader: small integers sum exactly in
/// float32 in any order, so two ways of binning them must agree exactly.
/// One planted hot pixel (source detector row 6, column 6) is in every pattern.
actor PreprocessFixtureSource: FourDDataSource {
    static let descriptor = DatasetDescriptor(
        filePath: "/synthetic/preprocess-fixture.h5", datasetPath: "/data",
        shape: [5, 6, 12, 16], dtypeDescription: "float32", chunkShape: nil
    )

    func discoverPrimaryDataset() throws -> DatasetDescriptor { Self.descriptor }
    nonisolated func loadPushdown(for view: LoadView) -> LoadPushdown { .none }

    private func sourcePattern(y: Int, x: Int) -> [Float] {
        let d = Self.descriptor
        var pixels = [Float](repeating: 0, count: d.qy * d.qx)
        for qy in 0..<d.qy {
            for qx in 0..<d.qx {
                pixels[qy * d.qx + qx] = Float((y * 7 + x * 3 + qy * 5 + qx * 2) % 11)
            }
        }
        pixels[6 * d.qx + 6] += 1000
        return pixels
    }

    func readPattern(_ view: LoadView, ry: Int, rx: Int) throws -> [Float] {
        view.detectorView(of: sourcePattern(y: view.sourceScanY(ry), x: view.sourceScanX(rx)))
    }

    func readScanRow(_ view: LoadView, ry: Int) throws -> [Float] {
        var row = [Float]()
        for x in 0..<view.descriptor.rx { row += try readPattern(view, ry: ry, rx: x) }
        return row
    }

    func readScanTile(_ view: LoadView, yRange: Range<Int>) throws -> FourDScanTile {
        var pixels = [Float]()
        for y in yRange { pixels += try readScanRow(view, ry: y) }
        return FourDScanTile(
            yRange: yRange, scanWidth: view.descriptor.rx,
            detectorHeight: view.descriptor.qy, detectorWidth: view.descriptor.qx, pixels: pixels
        )
    }

    func readDoubleAttribute(_ name: String, onObjectPath path: String) -> Double? { nil }
    func pixelCalibration() -> PixelCalibration? { nil }
}

/// The strain map the strain, overlay and export tests share.
enum SyntheticStrain {

    /// A 3×2 scan over a heterogeneously strained lattice — anisotropic and
    /// sheared so every tensor component is exercised and the frames are
    /// distinguishable. `rotateInputsBy` applies v' = R(θ)·F·v to every peak
    /// about the origin — exactly py4DSTEM's calibrated-vector transform —
    /// before the fit.
    static func map(
        rotateInputsBy angle: Float? = nil,
        transposed: Bool = false,
        dropPosition: Int? = nil
    ) -> StrainMap? {
        let origin = (x: Float(64), y: Float(64))
        func lattice(g1: (Float, Float), g2: (Float, Float)) -> [BraggPeak] {
            let hk: [(Float, Float)] = [
                (1, 0), (-1, 0), (0, 1), (0, -1),
                (1, 1), (-1, -1), (1, -1), (-1, 1),
            ]
            return hk.map { h, k in
                var x = h * g1.0 + k * g2.0
                var y = h * g1.1 + k * g2.1
                if let angle {
                    let a = transposed ? y : x
                    let b = transposed ? x : y
                    let c = cos(angle), s = sin(angle)
                    (x, y) = (c * a - s * b, s * a + c * b)
                }
                return BraggPeak(x: origin.x + x, y: origin.y + y, intensity: 1)
            }
        }
        // Reference-dominated scan (four unstrained positions) plus two
        // distinct strained states: anisotropic tension/compression and shear
        // with a small lattice rotation.
        let unstrained = lattice(g1: (12, 0), g2: (0, 12))
        let tension = lattice(g1: (12.6, 0), g2: (0, 11.4))
        let sheared = lattice(g1: (12, 0.5), g2: (0.4, 12))
        var peaks = [unstrained, unstrained, tension,
                     unstrained, unstrained, sheared]
        if let dropPosition { peaks[dropPosition] = [] }
        return StrainMapper.compute(
            bragg: BraggVectors(scanWidth: 3, scanHeight: 2, peaks: peaks),
            originX: origin.x, originY: origin.y,
            minNumPeaks: 5
        )
    }
}
