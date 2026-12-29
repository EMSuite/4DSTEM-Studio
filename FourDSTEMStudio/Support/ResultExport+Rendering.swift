//
//  ResultExport+Rendering.swift
//  Role: The export pipeline's pure rendering helpers — burning a caption,
//        title and colorbar into a publication figure, the 1-2-5 scale bar,
//        colormap application, and the PNG write itself (properties, the
//        provenance JSON `Description` chunk). No AppState instance state:
//        every function here is `static`/`nonisolated static`, and the one
//        that needs a live AppState (`savePNG`, for its status/error
//        surfaces) takes it as an explicit parameter rather than using
//        `self`.
//
//  Split out of Support/ResultExport.swift (audit 3.2 row 6, "the export
//  parity harnesses verify the wire format is unchanged" — a pure code
//  relocation between files in the same extension changes no behavior;
//  bragg-export-test, preprocessing-export-test, reduced-export-test and
//  scientific-bundle-test are the check that transcription introduced none).
//

import ShellControls
import ImagoCore
import AppKit
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif
import ImageIO
import UniformTypeIdentifiers
import ShellMetal

/// The key of a categorical map on an exported figure: the rows the pane's `CategoricalLegend` shows, in the colorbar's place and
/// its measures (a 14 pt swatch for the 14 pt bar, the label 19 pt in, the same font). The column grows with the longest name and
/// wraps it past `wrapWidth`; a name is never cut.
struct FigureLegend {
    var title: String?
    var rows: [CategoricalLegendRow]

    static let swatchSide = 14
    static let labelOffset: CGFloat = 19
    static let rowGap: CGFloat = 5
    static let wrapWidth: CGFloat = 220

    /// One line of the legend; `top` counts down from the legend's top edge. The title has no swatch.
    struct PlacedRow {
        var label: String
        var swatch: CategoricalLegendRow?
        var top: CGFloat
        var textHeight: CGFloat
        var height: CGFloat
    }

    private static var attributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        return [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph,
        ]
    }

    private static func lineWidth(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: attributes).width) + 1
    }

    /// The labels' width: the longest name's, at most `wrapWidth`, but never less than the longest single word.
    var textWidth: CGFloat {
        var names = rows.map { $0.label }
        if let title { names.append(title) }
        let widest = names.map { Self.lineWidth($0) }.max() ?? 0
        let longestWord = names.flatMap { $0.split(separator: " ") }.map { Self.lineWidth(String($0)) }.max() ?? 0
        return min(widest, max(Self.wrapWidth, longestWord))
    }

    /// What the legend adds to the figure's width, its gap to the image included; at least the colorbar's 76 pt.
    var columnWidth: CGFloat { max(76, 14 + Self.labelOffset + textWidth) }

    var height: CGFloat { placedRows.last.map { $0.top + $0.height } ?? 0 }

    var placedRows: [PlacedRow] {
        let width = textWidth
        var placed: [PlacedRow] = []
        var top: CGFloat = 0
        func place(_ label: String, swatch: CategoricalLegendRow?) {
            // `.usesFontLeading` as in `captionTextHeight`: `draw(in:)` lays out with it.
            let bounds = (label as NSString).boundingRect(
                with: NSSize(width: width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: Self.attributes, context: nil)
            let textHeight = ceil(bounds.height)
            let height = max(CGFloat(Self.swatchSide), textHeight)
            placed.append(PlacedRow(label: label, swatch: swatch, top: top, textHeight: textHeight, height: height))
            top += height + Self.rowGap
        }
        if let title { place(title, swatch: nil) }
        for row in rows { place(row.label, swatch: row) }
        return placed
    }

    /// Draws into the current graphics context (y up), its top left corner at (`x`, `top`).
    func draw(x: CGFloat, top: CGFloat) {
        let width = textWidth
        let side = CGFloat(Self.swatchSide)
        for row in placedRows {
            let rowTop = top - row.top
            if let swatch = row.swatch {
                Self.drawSwatch(swatch, in: NSRect(x: x, y: rowTop - side, width: side, height: side))
            }
            let inset = max(0, floor((side - row.textHeight) / 2))   // a single line sits at the swatch's middle
            (row.label as NSString).draw(
                in: NSRect(x: row.swatch == nil ? x : x + Self.labelOffset, y: rowTop - inset - row.textHeight,
                           width: width, height: row.textHeight),
                withAttributes: Self.attributes)
        }
    }

    /// The swatch in the map's own bytes (device RGB, as the map image is), striped by the map's rule at 1 pt per map pixel. The
    /// thin frame keeps a black or dark swatch visible on the figure's black ground.
    private static func drawSwatch(_ row: CategoricalLegendRow, in rect: NSRect) {
        func color(_ tone: PhaseMapPresentation.RGB) -> NSColor {
            NSColor(deviceRed: CGFloat(tone.r) / 255, green: CGFloat(tone.g) / 255, blue: CGFloat(tone.b) / 255, alpha: 1)
        }
        NSColor(deviceWhite: 0.45, alpha: 1).setFill()
        rect.insetBy(dx: -1, dy: -1).fill()
        color(row.color).setFill()
        rect.fill()
        guard let stripe = row.stripe else { return }
        color(stripe).setFill()
        for line in 0..<swatchSide {
            for column in 0..<swatchSide where !PhaseMapPresentation.isFirstStripeTone(x: column, y: line) {
                NSRect(x: rect.minX + CGFloat(column), y: rect.maxY - CGFloat(line + 1), width: 1, height: 1).fill()
            }
        }
    }
}

/// The colour scale of a scalar image on an exported figure: the strip, its two end values, the unit under it and, when the image has
/// masked pixels, their swatch over it.
struct FigureColorbar {
    var low: Double
    var high: Double
    var units: String
    var colormap: ColormapKind
    var gamma: Float = 1
    var masksNoData = false
    /// The ends that values lie beyond: "≥ 0.006" at the top, "≤ -0.006" at the bottom.
    var beyond = (low: false, high: false)

    private var lowText: String { (beyond.low ? "≤ " : "") + String(format: "%.4g", low) }
    private var highText: String { (beyond.high ? "≥ " : "") + String(format: "%.4g", high) }

    private static var attributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), .foregroundColor: NSColor.white]
    }

    /// The points beside an image for the strip and its texts, the gap to the image included.
    var columnWidth: CGFloat { FigurePanelKey.gap + textWidth }

    /// The width of the strip with its texts: the unit under it is never cut, and a figure with a short one is as wide as ever (62 pt).
    var textWidth: CGFloat {
        func width(_ text: String) -> CGFloat { ceil((text as NSString).size(withAttributes: Self.attributes).width) + 1 }
        return max(62, width(units), 19 + max(width(highText), width(lowText)))
    }

    /// Draws into the current graphics context (y up): the strip in `bar`, the texts around it, the unit in the 17 pt under it.
    func draw(bar: NSRect, unitsWidth: CGFloat) {
        let lut = Colormaps.lutRGBA(colormap, count: 256)
        for index in 0..<256 {
            let (red, green, blue) = AppState.colorbarRowRGB(lut, fraction: Double(index) / 255, gamma: gamma)
            NSColor(
                red: CGFloat(red) / 255, green: CGFloat(green) / 255,
                blue: CGFloat(blue) / 255, alpha: 1
            ).setFill()
            NSRect(x: bar.minX, y: bar.minY + CGFloat(index) / 256 * bar.height,
                   width: bar.width, height: max(1, bar.height / 256 + 0.5)).fill()
        }
        (highText as NSString).draw(
            at: NSPoint(x: bar.minX + 19, y: bar.minY + bar.height - 12), withAttributes: Self.attributes)
        (lowText as NSString).draw(
            at: NSPoint(x: bar.minX + 19, y: bar.minY), withAttributes: Self.attributes)
        (units as NSString).draw(
            in: NSRect(x: bar.minX, y: bar.minY - 17, width: unitsWidth, height: 14), withAttributes: Self.attributes)
        // support-export-07 (S22e): the on-screen views explain the gray no-data pixels; the burned figure travels without the app,
        // so it must carry the same legend — the swatch is the exact masked gray `applyColormap` renders for this colour map.
        if masksNoData {
            let gray = AppState.noDataBytes(colormap)
            NSColor(calibratedRed: CGFloat(gray.0) / 255, green: CGFloat(gray.1) / 255, blue: CGFloat(gray.2) / 255, alpha: 1).setFill()
            NSRect(x: bar.minX, y: bar.minY + bar.height + 5, width: 10, height: 10).fill()
            ("no data" as NSString).draw(
                at: NSPoint(x: bar.minX + 14, y: bar.minY + bar.height + 3), withAttributes: Self.attributes)
        }
    }
}

/// The key beside a panel of a figure with several images (`FigurePanel.key`).
enum FigurePanelKey {
    case legend(FigureLegend)
    case colorbar(FigureColorbar)

    /// The gap between an image and its key, as on the single-image export.
    static let gap: CGFloat = 14
    /// The band under the strip that holds the unit, and the shortest strip whose two values stand clear of each other.
    private static let unitsBand: CGFloat = 17, shortestStrip: CGFloat = 30

    /// The points the key takes to the right of the image, the gap included, and its least height.
    var size: CGSize {
        switch self {
        case .legend(let legend): CGSize(width: legend.columnWidth, height: legend.height)
        case .colorbar(let bar): CGSize(width: bar.columnWidth, height: Self.shortestStrip + Self.unitsBand)
        }
    }

    /// Draws the key right of `image` (points, y up), from the image's top down. A colorbar with its unit is as tall as the image.
    func draw(beside image: CGRect, in ctx: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        defer { NSGraphicsContext.restoreGraphicsState() }
        let x = image.maxX + Self.gap
        switch self {
        case .legend(let legend):
            legend.draw(x: x, top: image.maxY)
        case .colorbar(let bar):
            let height = max(image.height - Self.unitsBand, Self.shortestStrip)
            bar.draw(bar: NSRect(x: x, y: image.maxY - height, width: 14, height: height), unitsWidth: bar.textWidth)
        }
    }
}

extension AppState {

    // MARK: - Rendering helpers

    /// The height the caption needs at `width`, wrapped, never truncated.
    /// Split out so the tests can pin "a longer caption gets a taller
    /// figure" without rendering pixels. // v2 S7
    static func captionTextHeight(_ caption: String, width: CGFloat) -> CGFloat {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        // `.usesFontLeading` matters: `draw(in:)` lays out WITH per-line
        // leading and clips to the rect, so measuring without it comes up
        // short by ~(lines−1)×leading on long captions — the truncation
        // defect reintroduced at a new height (Gate B, 2026-08-25).
        let bounds = (caption as NSString).boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [
                .font: NSFont.systemFont(ofSize: 10),
                .paragraphStyle: paragraph,
            ],
            context: nil   // macOS 27 deprecates the context-less overload; nil is its old behaviour
        )
        return max(17, ceil(bounds.height))
    }

    /// `pixelScale` is the export's pixels per point (1x, 2x, 3x): `image` is already that many times larger than its layout
    /// size, and the margins, text, colorbar and caption are laid out in points exactly as at 1x and drawn at that many pixels per
    /// point, so a 2x figure is the 1x figure with twice the pixels.
    /// `legend` is the key of a categorical map: it stands where the colorbar stands, and instead of it.
    static func publicationFigure(
        image: CGImage, title: String, caption: String,
        valueRange: (low: Double, high: Double)?, valueUnits: String,
        colormap: ColormapKind, masksNoData: Bool = false, gamma: Float = 1, beyond: (low: Bool, high: Bool) = (false, false),
        pixelScale: Int = 1, legend: FigureLegend? = nil
    ) -> CGImage {
        let pixels = CGFloat(max(pixelScale, 1))
        let imageWidth = CGFloat(image.width) / pixels, imageHeight = CGFloat(image.height) / pixels   // points
        let margin: CGFloat = 18
        let bar = valueRange.map {
            FigureColorbar(low: $0.low, high: $0.high, units: valueUnits, colormap: colormap, gamma: gamma, masksNoData: masksNoData, beyond: beyond)
        }
        let keyWidth = legend?.columnWidth ?? bar?.columnWidth ?? 0
        // A legend taller than the image makes the figure taller; it is never cut.
        let contentHeight = max(imageHeight, legend?.height ?? 0)
        let width = imageWidth + margin * 2 + keyWidth
        // The caption WRAPS; the figure grows to hold it (v2 S7). It used to
        // truncate at one 17 pt line with `.byTruncatingTail` — and the
        // burned-in caption is the provenance record of the exported pixels,
        // so a tail-truncated caption silently dropped exactly the
        // provenance keys it exists to carry.
        let captionText = captionTextHeight(caption, width: width - margin * 2)
        let captionHeight: CGFloat = 41 + captionText
        let size = NSSize(
            width: width,
            height: contentHeight + margin * 2 + captionHeight
        )
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * pixels), pixelsHigh: Int(size.height * pixels),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ), let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else {
            return image
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        defer { NSGraphicsContext.restoreGraphicsState() }
        if pixels != 1 { graphics.cgContext.scaleBy(x: pixels, y: pixels) }   // lay out in points
        NSColor.black.setFill()
        NSRect(origin: .zero, size: size).fill()
        let imageRect = NSRect(
            x: margin, y: margin + captionHeight + contentHeight - imageHeight,
            width: imageWidth, height: imageHeight
        )
        NSImage(cgImage: image, size: imageRect.size).draw(in: imageRect)
        let titleParagraph = NSMutableParagraphStyle()
        titleParagraph.lineBreakMode = .byTruncatingTail
        (title as NSString).draw(
            in: NSRect(x: margin, y: 8 + captionText,
                       width: size.width - margin * 2, height: 24),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
                .foregroundColor: NSColor.white, .paragraphStyle: titleParagraph,
            ]
        )
        let captionParagraph = NSMutableParagraphStyle()
        captionParagraph.lineBreakMode = .byWordWrapping
        (caption as NSString).draw(
            in: NSRect(x: margin, y: 7, width: size.width - margin * 2,
                       height: captionText),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 10),
                .foregroundColor: NSColor(calibratedWhite: 0.78, alpha: 1),
                .paragraphStyle: captionParagraph,
            ]
        )
        if let legend {
            legend.draw(x: imageRect.maxX + FigurePanelKey.gap, top: imageRect.maxY)
        } else if let bar {
            bar.draw(bar: NSRect(x: imageRect.maxX + FigurePanelKey.gap, y: imageRect.minY, width: 14, height: imageRect.height),
                     unitsWidth: bar.textWidth)
        }
        return bitmap.cgImage ?? image
    }

    /// The colour of a colorbar row at value `fraction` of the window: the same gamma and
    /// LUT lookup the image pixels get, so the bar labels the image at any gamma.
    nonisolated static func colorbarRowRGB(_ lut: [UInt8], fraction: Double,
                                           gamma: Float) -> (UInt8, UInt8, UInt8) {
        Colormaps.sampleRGB(lut, pow(fraction, 1 / Double(max(gamma, 0.05))))
    }

    /// The gray the Metal shader gives a point without a value: a bluish one is a colour of its own on Cividis, whose is lighter.
    nonisolated static func noDataBytes(_ colormap: ColormapKind) -> (UInt8, UInt8, UInt8) {
        let gray = (colormap.noDataRGB * 255).rounded(.toNearestOrAwayFromZero)
        return (UInt8(gray.x), UInt8(gray.y), UInt8(gray.z))
    }

    /// Normalized [0,1] scalar pixels → packed RGBA via the colormap LUT,
    /// with the same contrast window the shader applies on screen. Negative
    /// sentinel pixels (FloatImage.invalidDisplayValue) render as the same
    /// masked gray the Metal shader uses.
    static func applyColormap(_ pixels: [Float], colormap: ColormapKind,
                                      lo: Float, hi: Float, gamma: Float) -> [UInt8] {
        let lut = Colormaps.lutRGBA(colormap, count: 256)
        var out = [UInt8](repeating: 255, count: pixels.count * 4)
        let span = max(hi - lo, 1e-6), noData = noDataBytes(colormap)
        for (i, raw) in pixels.enumerated() {
            if raw < 0 {
                (out[4 * i], out[4 * i + 1], out[4 * i + 2]) = noData
                continue
            }
            let clipped = min(max((raw - lo) / span, 0), 1)
            let v = pow(clipped, 1 / max(gamma, 0.05))
            let (r, g, b) = Colormaps.sampleRGB(lut, Double(v))   // the shader's linear-filter lookup
            out[4 * i] = r; out[4 * i + 1] = g; out[4 * i + 2] = b
        }
        return out
    }

    /// Burn a 1-2-5 scale bar into the bottom-left corner of an export.
    /// Small maps are integer-upscaled (nearest neighbor, so data pixels stay
    /// exact) to ≥512 px wide first, keeping the bar and label legible.
    /// `unitsPerDataPixel` nil → uncalibrated, bar labelled in data px.
    /// `pixelScale` (1x, 2x, 3x) enlarges the result by that factor again, the bar and `overlays` (the virtual detector on a
    /// pattern) drawn at the larger size, not enlarged after: the same figure with more pixels.
    static func burnScaleBar(on base: CGImage,
                             unitsPerDataPixel: Double?,
                             unitLabel: String,
                             pixelScale: Int = 1,
                             overlays: [FigureOverlay] = []) -> CGImage {
        let magnification = max(1, Int((512.0 / Double(base.width)).rounded(.up)))
        return FigureRendering.rendered(
            FigurePanel(label: "", image: base, overlays: overlays,
                        bar: .ladder(unitsPerDataPixel: unitsPerDataPixel, unit: unitLabel)),
            magnification: magnification, deviceScale: pixelScale) ?? base
    }

    static func cgImage(rgba: [UInt8], width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, rgba.count == width * height * 4,
              let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(width: width, height: height,
                       bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)
    }

    static func savePNG(
        _ image: CGImage, suggestedName: String, state: AppState,
        properties: [CFString: Any]? = nil,
        producing: DisplayedProduct? = nil,
        message: String? = nil
    ) {
        saveFile(suggestedName: suggestedName, type: .png, format: "png", state: state, message: message, producing: producing) {
            writePNG(image, to: $0, properties: properties)
        }
    }

    /// The save panel for any exported file: `message` is the sentence under its title (what is being saved, at what size),
    /// `write` puts the bytes at the chosen URL. The status line, the export record and the error are the same for every format.
    ///
    /// AppKit (`NSSavePanel`), kept on purpose: the result and the diffraction exports start from File-menu commands, which have no view
    /// to present SwiftUI's `fileExporter` from, and the shell that hosts the views is frozen. The figure, started by a button in a view,
    /// goes through `fileExporter` (`FigureFile`).
    static func saveFile(
        suggestedName: String, type: UTType, format: String, state: AppState, message: String? = nil,
        producing: DisplayedProduct? = nil, write: (URL) -> Bool
    ) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = suggestedName
        if let message { panel.message = message }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if write(url) {
            state.statusText = "Exported \(url.lastPathComponent)"
            state.recordExportRun(format: format, fileName: url.lastPathComponent,
                                  productKind: producing?.kind,
                                  productStep: producing?.provenance["lineage_step"],
                                  productIsPartOfScan: producing?.provenance["scan_region"] != nil)   // lineage sink (ADR 047)
        } else {
            state.present(SimpleError("Writing the \(format.uppercased()) failed."))
        }
    }

    /// What the save panel says about an export: the subject, then its pixel size and the image size it was drawn at, or (a vector
    /// file, which has no pixels) its size in points.
    nonisolated static func exportPanelMessage(subject: String, width: Int, height: Int, scale: Int?) -> String {
        if let scale {
            return "\(subject) \u{00B7} \(scale)\u{00D7} \u{00B7} \(width) \u{00D7} \(height) pixels"
        }
        return "\(subject) \u{00B7} vector \u{00B7} \(width) \u{00D7} \(height) points"
    }

    /// The panel-free write, separated so a test can pin that the metadata
    /// actually lands in the file — a property dict that ImageIO silently
    /// drops would otherwise look exactly like one it wrote. // v2 S7
    nonisolated static func writePNG(
        _ image: CGImage, to url: URL, properties: [CFString: Any]?
    ) -> Bool {
        writeImage(image, to: url, type: .png, properties: properties)
    }

    /// The same write for any image type ImageIO encodes (the figure's TIFF).
    nonisolated static func writeImage(
        _ image: CGImage, to url: URL, type: UTType, properties: [CFString: Any]?
    ) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL, type.identifier as CFString, 1, nil
        ) else { return false }
        CGImageDestinationAddImage(dest, image, properties as CFDictionary?)
        return CGImageDestinationFinalize(dest)
    }

    /// PNG properties carrying the FULL provenance record beside the burned
    /// caption (v2 S7): the caption is drawn into the pixels — now unabridged
    /// — but pixels cannot be parsed back, so the same record travels as
    /// machine-readable metadata (a JSON `Description` text chunk). The JSON
    /// is serialized with sorted keys so the record is byte-stable for a
    /// given result.
    nonisolated static func pngProperties(
        title: String, record: [String: Any], pixelScale: Int = 1
    ) -> [CFString: Any]? {
        guard JSONSerialization.isValidJSONObject(record),
              let data = try? JSONSerialization.data(
                withJSONObject: record, options: [.sortedKeys]
              ),
              let json = String(data: data, encoding: .utf8) else { return nil }
        var properties: [CFString: Any] = [
            kCGImagePropertyPNGDictionary: [
                kCGImagePropertyPNGTitle: title,
                kCGImagePropertyPNGDescription: json,
                kCGImagePropertyPNGSoftware: "mac4DSTEM",
            ] as [CFString: Any],
        ]
        if let density = pngDensity(pixelScale: pixelScale) { properties.merge(density) { $1 } }
        return properties
    }

    /// A 2x or 3x export says so in the file: 144 or 216 pixels per inch, so Keynote, Preview and Pages place it at the size
    /// of the 1x figure and the extra pixels are sharpness, not size. 1x carries no density (the file is as it always was).
    nonisolated static func pngDensity(pixelScale: Int) -> [CFString: Any]? {
        guard pixelScale > 1 else { return nil }
        return [kCGImagePropertyDPIWidth: 72.0 * Double(pixelScale), kCGImagePropertyDPIHeight: 72.0 * Double(pixelScale)]
    }
}

extension FigureRendering {
    /// A 1-2-5 scale bar in the bottom-left corner of a `width` x `height` pixel image, on a translucent plate. This is what
    /// `burnScaleBar` always drew, moved here unchanged (its output is pinned byte for byte, `NSString` text and all) so a figure's
    /// panels draw the same bar; it stays AppKit because Core Text would set the same words in a different rasterisation.
    /// `unitsPerOutPixel` is the sampling of the pixels being drawn into (the data's, divided by the enlargement), so the bar's label
    /// does not depend on the export scale.
    @discardableResult
    static func drawLadderBar(in ctx: CGContext, width outW: Int, height outH: Int, unitsPerOutPixel: Double, unit unitLabel: String,
                              deviceScale: Int = 1) -> LadderBarPlan {
        let plan = ladderBarPlan(width: outW, unitsPerOutPixel: unitsPerOutPixel, unit: unitLabel)
        let barLength = CGFloat(plan.lengthPixels)
        let layout = LadderPlateLayout(outHeight: outH, deviceScale: deviceScale)
        let margin = layout.margin
        let barHeight = layout.barHeight
        let fontSize = layout.fontSize

        let text = plan.label as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let textSize = text.size(withAttributes: attributes)

        let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns

        // Legibility backing behind bar + label (CG origin is bottom-left).
        let pad = layout.pad
        let backing = CGRect(x: margin - pad, y: margin - pad,
                             width: max(barLength, textSize.width) + 2 * pad,
                             height: barHeight + layout.gap + textSize.height + 2 * pad)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.45).cgColor)
        ctx.fill(backing)

        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: margin, y: margin, width: barLength, height: barHeight))
        text.draw(at: NSPoint(x: margin, y: margin + barHeight + layout.gap),
                  withAttributes: attributes)

        NSGraphicsContext.restoreGraphicsState()
        return plan
    }

    /// The bar's plate and text, in the panel's own pixels. They are laid out in POINTS (1x pixels) and drawn `deviceScale` pixels per
    /// point, so the 2x and 3x figures are the 1x figure with more pixels: the margin, the bar's thickness, the text size, the plate's
    /// padding and the gap under the text all scale, floors included. (The padding and the gap were fixed pixel counts, so the plate
    /// shrank relative to the bar and its text at 2x and 3x.) At 1x this is what `burnScaleBar` always drew, byte for byte.
    struct LadderPlateLayout: Equatable {
        var margin: CGFloat
        var barHeight: CGFloat
        var fontSize: CGFloat
        var pad: CGFloat
        var gap: CGFloat

        /// `outHeight` is the drawn panel's height in pixels at `deviceScale` (the 1x height times the scale).
        init(outHeight: Int, deviceScale: Int) {
            let scale = max(deviceScale, 1)
            let oneX = outHeight / scale
            let k = CGFloat(scale)
            margin = k * CGFloat(max(10, oneX / 30))
            barHeight = k * CGFloat(max(3, oneX / 150))
            fontSize = k * CGFloat(max(11, oneX / 28))
            pad = k * 6
            gap = k * 4
        }
    }

    /// What a scale bar says and how long it is: a 1-2-5 value near a fifth of the width, in the unit ladder the on-screen bar reads.
    struct LadderBarPlan: Equatable {
        var label: String
        var lengthPixels: Double
    }

    /// The bar's words and length for a `outW`-pixel image sampled at `unitsPerOutPixel`. Pure, so the words and the pixels can be held
    /// together: at any export scale the label is the same and the length grows with the pixels.
    static func ladderBarPlan(width outW: Int, unitsPerOutPixel: Double, unit unitLabel: String) -> LadderBarPlan {
        // Bar sized to a nice 1-2-5 value near 1/5 of the image width.
        let nice = ScaleBarMath.nice125(unitsPerOutPixel * Double(outW) / 5)
        // The same unit ladder as the on-screen bar, so an export reads what the pane read.
        let shown = ScaleBarMath.ladder(nice, unit: unitLabel)
        return LadderBarPlan(label: "\(ScaleBar.format(shown.value, locale: Locale(identifier: "en_US_POSIX"))) \(shown.unit)",
                             lengthPixels: nice / unitsPerOutPixel)
    }
}
