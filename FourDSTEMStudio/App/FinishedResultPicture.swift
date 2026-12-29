//
//  FinishedResultPicture.swift
//  Role: The small picture of a finished result: the map's own colours, one pixel per scan position (or every n-th on a
//        large scan), no-data in the grey every pane uses. No scale bar, no legend: it is there to recognise a result by.
//        Pure and off the main actor; `AppState.finishedResultPicture(_:)` chooses what is drawn.
//

import Foundation
import ShellMetal
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
#endif

nonisolated enum FinishedResultPicture {

    enum Source: Sendable {
        case scalar(FloatImage, ColormapKind)
        case rgba(RGBAImage)
    }

    /// The longer side at most, in pixels. Most scans are smaller and are drawn whole.
    static let longestSide = 512

    /// The picture, nil for an empty map. A larger map is thinned, never averaged: the mean of two phases' colours, or of a
    /// value and a position without data, would be a colour the map does not hold. The colour range is the whole map's.
    static func picture(of source: Source, longestSide: Int = longestSide) -> RGBAImage? {
        let (width, height, count) = switch source {
        case .scalar(let image, _): (image.width, image.height, image.pixels.count)
        case .rgba(let image): (image.width, image.height, image.rgba.count / 4)
        }
        guard width > 0, height > 0, longestSide > 0, count >= width * height else { return nil }
        let stride = max(1, (max(width, height) + longestSide - 1) / longestSide)
        let outWidth = (width + stride - 1) / stride, outHeight = (height + stride - 1) / stride
        /// The position a picture pixel shows.
        func position(_ x: Int, _ y: Int) -> Int { y * stride * width + x * stride }

        var rgba = [UInt8](repeating: 255, count: outWidth * outHeight * 4)
        switch source {
        case .rgba(let image):
            for y in 0..<outHeight {
                for x in 0..<outWidth {
                    let from = position(x, y) * 4, to = (y * outWidth + x) * 4
                    for channel in 0..<3 { rgba[to + channel] = image.rgba[from + channel] }
                }
            }
        case .scalar(let image, let colormap):
            // As the pane and the exported figure colour it (`AppState.applyColormap`) at the full range.
            let normalized = image.normalized(symmetric: colormap.isDiverging)
            let lut = Colormaps.lutRGBA(colormap, count: 256)
            for y in 0..<outHeight {
                for x in 0..<outWidth {
                    let value = normalized[position(x, y)], to = (y * outWidth + x) * 4
                    let colour: (UInt8, UInt8, UInt8) = value < 0 ? noData : Colormaps.sampleRGB(lut, Double(value))
                    (rgba[to], rgba[to + 1], rgba[to + 2]) = colour
                }
            }
        }
        return RGBAImage(width: outWidth, height: outHeight, rgba: rgba)
    }

    /// The masked colour of the Metal panes and the exported figure.
    static let noData: (UInt8, UInt8, UInt8) = (82, 82, 87)

    /// The colours a saved scalar map is shown in, by what it measures: signed quantities on the diverging map, as their rooms
    /// publish them (`applyStrainDisplay`, `applyDPCDisplay`, `ParallaxResultProduct.displayColormap`).
    static func colormap(forProductKind kind: String) -> ColormapKind {
        switch kind {
        case "strain_exx", "strain_eyy", "strain_exy", "strain_theta", "idpc_phase", "idpc_qualitative",
             "parallax_corrected_phase", "parallax_depth", "ptychography_object_phase", "ptychography_probe_phase":
            .rdbu
        default: .viridis
        }
    }
}
