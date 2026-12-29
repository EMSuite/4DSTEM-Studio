//
//  VendorRawReaders.swift
//  Role: EMPAD and Merlin MIB 4D files as `FourDDataSource`s. The files are FormatoKit's (0.7.0): `FormatoMIB.MIBReader(.appScanXY)` and
//        `FormatoEMPAD.EMPADReader` (RosettaSciIO's XML, `scan_resolution_x/y`, raw-only) read the pixels; this file keeps the app's side:
//        the descriptor, the LoadView crops and binning, the refusals the app words (a MIB without its .hdr, a non-square raw-only EMPAD),
//        the app's precedence of `scan_resolution_x/y` over `pix_x/pix_y`, the header-less MIB the kit does not take, and
//        `MappingLiveness` before every read of a mapped file.
//

import Foundation
import FormatoCore
import FormatoEMPAD
import FormatoMIB

/// The text of every case but `cannotOpen` and `volumeGone` is a whole sentence for the person, shown as it stands (#605).
package enum VendorRawError: LocalizedError {
    /// The file, and what is wrong as a whole sentence where that is known.
    case cannotOpen(String, reason: String? = nil)
    case malformed(String)
    case unsupported(String)
    case truncated(String)
    case refused(String)
    /// The disk a mapped file came from is gone (file name only, never the folders above it).
    case volumeGone(String)

    package var errorDescription: String? {
        switch self {
        case .cannotOpen(let path, let reason): return reason ?? "Could not open \(displayFileName(path))."
        case .malformed(let sentence), .unsupported(let sentence), .truncated(let sentence), .refused(let sentence): return sentence
        case .volumeGone(let name):
            return "\(name) is no longer reachable: its disk was disconnected. Reconnect it and reopen."
        }
    }

    /// A kit refusal as the app's error, so `SessionGates.isDataSourceFailure` still sees it.
    nonisolated static func from(_ error: Error, path: String) -> VendorRawError {
        switch error {
        case let error as VendorRawError: return error
        case let MIBError.cannotOpen(detail): return .cannotOpen(detail.isEmpty ? path : detail)
        // Not "damaged": a whole Merlin file whose .hdr names no scan is refused by the same case.
        case MIBError.malformed: return .malformed("\(displayFileName(path)) cannot be read as a scan: \(mibMessage(error)).")
        case MIBError.unsupported: return .unsupported(error.localizedDescription)
        case let EMPADError.cannotOpen(detail): return .cannotOpen(detail)
        case let cocoa as NSError where cocoa.domain == NSCocoaErrorDomain
            && [NSFileNoSuchFileError, NSFileReadNoSuchFileError, NSFileReadNoPermissionError].contains(cocoa.code): return .cannotOpen(path)
        case EMPADError.invalidXML, EMPADError.rawSizeMismatch: return .malformed(error.localizedDescription)
        default: return .truncated(error.localizedDescription)
        }
    }
}

/// One slab of a kit array as Float, `[viewRows][viewColumns][h][w]` over the view's read crop. The array is `[Ry, Rx, Qy, Qx]`
/// with the axes in `present` (scan y, scan x) in it; a refusal of the kit is the app's `VendorRawError`.
private nonisolated func vendorSlab(
    _ array: any FormatoLazyArray, view: LoadView, viewRows: Range<Int>, viewColumns: Range<Int>,
    detector: (height: Int, width: Int), hasScanY: Bool = true, hasScanX: Bool = true, path: String
) throws -> [Float] {
    let slab = try vendorStoredSlab(array, view: view, viewRows: viewRows, viewColumns: viewColumns, detector: detector,
                                    hasScanY: hasScanY, hasScanX: hasScanX, path: path)
    guard let values = slab.float32Values() else { throw VendorRawError.malformed("The file's pixels are not numbers.") }
    return values
}

/// The same slab as `vendorSlab`, at the kit array's element type (#260).
nonisolated func vendorStoredSlab(
    _ array: any FormatoLazyArray, view: LoadView, viewRows: Range<Int>, viewColumns: Range<Int>,
    detector: (height: Int, width: Int), hasScanY: Bool = true, hasScanX: Bool = true, path: String,
    refusal: (Error, String) -> VendorRawError = { VendorRawError.from($0, path: $1) }
) throws -> FormatoArray {
    let cropY = view.readDetectorCrop?.yOffset ?? 0
    let cropX = view.readDetectorCrop?.xOffset ?? 0
    let height = view.readDetectorCrop?.height ?? detector.height
    let width = view.readDetectorCrop?.width ?? detector.width
    var start = [Int](), count = [Int]()
    if hasScanY { start.append(view.sourceScanY(viewRows.lowerBound)); count.append(viewRows.count) }
    else if view.sourceScanY(viewRows.lowerBound) != 0 || viewRows.count != 1 { throw VendorRawError.malformed("The scan row lies outside the file's scan.") }
    if hasScanX { start.append(view.sourceScanX(viewColumns.lowerBound)); count.append(viewColumns.count) }
    else if view.sourceScanX(viewColumns.lowerBound) != 0 || viewColumns.count != 1 { throw VendorRawError.malformed("The scan column lies outside the file's scan.") }
    start += [cropY, cropX]; count += [height, width]
    do {
        return try array.read(start: start, count: count)
    } catch is FormatoCancelled {
        throw CancellationError()   // no fault of the file: nobody waits for the pixels any more
    } catch {
        throw refusal(error, path)
    }
}

/// An unbinned view's element type from a kit array, as every reader here answers `storedElementType(for:)`.
nonisolated func vendorStoredType(_ type: FormatoDataType?, view: LoadView) -> FormatoDataType? {
    guard view.specification.detectorBin == 1, let type, type.convertsToFloat32 else { return nil }
    return type
}

/// The sentence inside a FormatoMIB refusal.
private nonisolated func mibMessage(_ error: Error) -> String {
    let message = switch error as? FormatoMIB.MIBError {
    case .malformed(let message)?, .unsupported(let message)?: message
    case .cannotOpen(let path)?: "\(displayFileName(path)) could not be opened"
    case nil: error.localizedDescription
    }
    return message.hasSuffix(".") ? String(message.dropLast()) : message
}

/// The mapped file's disk watch: opened BEFORE the kit maps the file, so it can only belong to the disk the mapping comes from.
nonisolated func vendorLiveness(path: String) throws -> MappingLiveness {
    do { return try MappingLiveness.descriptor(path: path) } catch {
        throw VendorRawError.cannotOpen(path, reason: fileUnreadableReason(path).map { "\(displayFileName(path)) can't be read: \($0)." })
    }
}

/// The header file of a scan that is there but holds nothing or may not be read: said of the header, not of the data beside it (#605).
private nonisolated func requireReadableHeader(_ path: String) throws {
    if let empty = emptyFileRefusal(path) { throw VendorRawError.malformed(empty) }
    guard let reason = fileUnreadableReason(path) else { return }
    throw VendorRawError.cannotOpen(path, reason: unreadableHeader(displayFileName(path), reason: reason))
}

/// The sandbox answers EPERM for a file it has not granted, and the Finder's Get Info shows nothing wrong then; opening the header grants
/// it, and a header opens its scan.
package nonisolated func unreadableHeader(_ name: String, reason: String) -> String {
    let advice = switch reason {
    case String(cString: strerror(EACCES)): " Check its permissions in the Finder (File > Get Info)."
    // The open panel offers an EMPAD .xml and no Merlin .hdr.
    case String(cString: strerror(EPERM)) where name.lowercased().hasSuffix(".hdr"): " Drag \(name) into the window: that gives the app access to it."
    case String(cString: strerror(EPERM)): " Open \(name) itself (File > Open Dataset…): that gives the app access to it."
    default: ""
    }
    return "\(name), the header of the scan, can't be read: \(reason)." + advice
}

/// EMPAD v1 reader contract: little-endian float32 frames of 130×128 values, with the final two detector rows treated as a per-frame
/// footer. The frames are `FormatoEMPAD.EMPADReader`'s lazy array over the mapped raw file; this actor keeps the app's side: which XML
/// fields give the scan, the refusals it words, and `MappingLiveness` before every read.
///
/// The scan: the app's precedence is the XML's `scan_resolution_x/y` (the `scan_parameters mode="acquire"` block, else the whole file),
/// with the raw file beside the XML under its last path component, and the kit reads the frames at that size (`init(rawPath:scanSize:)`).
/// Where the XML carries no such pair the kit reads the XML itself (`pix_x`/`pix_y`, a `scan_xN_yN` name). A raw file with no XML is a
/// square scan whose side is the frame count's root (the kit infers it), as py4DSTEM's fallback.
package actor EMPADReader: FourDDataSource {
    private static let rawHeight = 130
    private static let width = 128
    private static let imageHeight = 128
    private static let frameBytes = rawHeight * width * MemoryLayout<Float>.size

    private let rawPath: String
    private let scanHeight: Int
    private let scanWidth: Int
    /// FormatoEMPAD's lazy array (scan axes of size 1 are squeezed out of it), and which of the two scan axes it has.
    private let array: any FormatoLazyArray
    private let hasScanY: Bool
    private let hasScanX: Bool
    /// The disk watch of the mapping, opened BEFORE the kit maps the file.
    private let liveness: MappingLiveness
    /// THE LATCH (as `DM4Reader`): set by the first read that finds the disk gone, never cleared.
    private var diskGone = false

    package init(path: String) throws {
        let url = URL(fileURLWithPath: path)
        let sourceXML: URL?
        if url.pathExtension.lowercased() == "xml" {
            sourceXML = url
        } else {
            let companion = url.deletingPathExtension().appendingPathExtension("xml")
            sourceXML = FileManager.default.fileExists(atPath: companion.path) ? companion : nil
        }

        let kit: FormatoEMPAD.EMPADReader
        let watch: MappingLiveness
        do {
            if let xml = sourceXML {
                // The raw file is named by the XML. Where scan_resolution gives the scan, the app opens it in the folder the name states
                // when it is there (as `CompanionFolder` looks for it), else under its own name beside the XML; the kit resolves the
                // whole `filename` against the XML's folder (where it reads the XML itself).
                try requireReadableHeader(xml.path)
                let rawFile = try Self.rawFileAttribute(xml)
                let rawPlace = rawFile.split { $0 == "/" || $0 == "\\" }.map(String.init), rawName = rawPlace.last ?? rawFile
                let directory = xml.deletingLastPathComponent()
                let leadsOut = rawFile.hasPrefix("/") || rawFile.hasPrefix("~") || rawFile.contains("\\") || rawPlace.contains("..")
                if let scan = try? Self.scanResolution(xml) {
                    let stated = directory.appendingPathComponent(rawFile).standardizedFileURL.path
                    let isStated = !leadsOut && FileManager.default.fileExists(atPath: stated)
                    let raw = isStated ? stated : directory.appendingPathComponent(rawName).standardizedFileURL.path
                    try Self.requireRaw(raw, in: [], of: xml)
                    watch = try vendorLiveness(path: raw)
                    kit = try FormatoEMPAD.EMPADReader(rawPath: raw, scanSize: (y: scan.y, x: scan.x))
                } else {
                    // The kit follows no path out of the header's folder.
                    guard !leadsOut else {
                        throw VendorRawError.unsupported("\(xml.lastPathComponent) names \(rawName) with a path that the app does not follow. "
                            + "Put \(rawName) beside it and write only the file's name into its raw_file entry.")
                    }
                    let raw = URL(fileURLWithPath: rawFile, relativeTo: directory).standardizedFileURL.path
                    try Self.requireRaw(raw, in: rawPlace.dropLast().filter { $0 != "." }, of: xml)
                    watch = try vendorLiveness(path: raw)
                    kit = try FormatoEMPAD.EMPADReader(path: xml.path)
                    // An image series is not a scan.
                    if kit.signal.axes.contains(where: { $0.name == "series_count" }) {
                        throw VendorRawError.malformed("\(xml.lastPathComponent) describes an image series, not a scan: it states no scan_resolution_x and scan_resolution_y.")
                    }
                }
            } else {
                guard url.pathExtension.lowercased() == "raw" else {
                    throw VendorRawError.unsupported("An EMPAD scan is opened from its .xml or its .raw file.")
                }
                let bytes = try Self.fileSize(path)
                guard bytes % Self.frameBytes == 0 else {
                    throw VendorRawError.malformed("\(url.lastPathComponent) does not hold a whole number of EMPAD patterns: it is cut off, or not an EMPAD file.")
                }
                watch = try vendorLiveness(path: path)
                do {
                    kit = try FormatoEMPAD.EMPADReader(rawPath: path)
                } catch EMPADError.invalidXML("Missing scan dimensions") {
                    throw VendorRawError.unsupported("\(url.lastPathComponent) holds \(bytes / Self.frameBytes) patterns, which make no square scan. "
                        + "Put its .xml file beside it, which states the scan's rows and columns.")
                }
            }
        } catch {
            throw VendorRawError.from(error, path: path)
        }
        let axes = kit.signal.axes
        let y = axes.first(where: { $0.name == "scan_y" }), x = axes.first(where: { $0.name == "scan_x" })
        rawPath = kit.rawPath
        scanHeight = y?.size ?? 1
        scanWidth = x?.size ?? 1
        array = kit.signal.array
        hasScanY = y != nil
        hasScanX = x != nil
        liveness = watch
    }

    package func discoverPrimaryDataset() throws -> DatasetDescriptor {
        DatasetDescriptor(filePath: rawPath, datasetPath: "/EMPAD/raw",
                          shape: [scanHeight, scanWidth, Self.imageHeight, Self.width],
                          dtypeDescription: "float32 little-endian (EMPAD)", chunkShape: nil)
    }

    /// Frames are contiguous, so a scan crop is a seek and skips bytes; a
    /// detector crop within a frame is not, so it is sliced after the frame is
    /// read. One `read` per frame either way — many small strided reads would
    /// cost more than the bytes they saved.
    package nonisolated func loadPushdown(for view: LoadView) -> LoadPushdown { .scanOnly }

    /// One check per public read; latches on the first failure.
    private func requireDiskAlive() throws {
        if !diskGone, !liveness.isAlive() { diskGone = true }
        if diskGone { throw VendorRawError.volumeGone(displayFileName(rawPath)) }
    }

    /// `viewRows` x `viewColumns` positions of the view, each over `readDetectorCrop` (or the whole image), BEFORE binning.
    private func block(_ view: LoadView, viewRows: Range<Int>, viewColumns: Range<Int>) throws -> [Float] {
        try requireDiskAlive()
        return try vendorSlab(array, view: view, viewRows: viewRows, viewColumns: viewColumns,
                              detector: (Self.imageHeight, Self.width), hasScanY: hasScanY, hasScanX: hasScanX, path: rawPath)
    }

    package func readPattern(_ view: LoadView, ry: Int, rx: Int) throws -> [Float] {
        try view.requireSource(shape: [scanHeight, scanWidth, Self.imageHeight, Self.width])
        guard ry >= 0, ry < view.descriptor.ry, rx >= 0, rx < view.descriptor.rx else {
            throw VendorRawError.malformed("The scan position lies outside the file's scan.")
        }
        return view.binned(try block(view, viewRows: ry..<(ry + 1), viewColumns: rx..<(rx + 1)), patternCount: 1)
    }

    package func readScanRow(_ view: LoadView, ry: Int) throws -> [Float] {
        // Validated here rather than only inside the loop: an empty view would
        // otherwise return [] for a foreign source without entering the body,
        // which is a silent answer to a question that should be refused.
        try view.requireSource(shape: [scanHeight, scanWidth, Self.imageHeight, Self.width])
        guard ry >= 0, ry < view.descriptor.ry else {
            throw VendorRawError.malformed("The scan row lies outside the file's scan.")
        }
        return view.binned(try block(view, viewRows: ry..<(ry + 1), viewColumns: 0..<view.descriptor.rx),
                           patternCount: view.descriptor.rx)
    }

    package func readScanTile(_ view: LoadView, yRange: Range<Int>) throws -> FourDScanTile {
        try view.requireSource(shape: [scanHeight, scanWidth, Self.imageHeight, Self.width])
        guard yRange.lowerBound >= 0, yRange.upperBound <= view.descriptor.ry else {
            throw VendorRawError.malformed("The scan rows lie outside the file's scan.")
        }
        let pixels = yRange.isEmpty ? [] : view.binned(
            try block(view, viewRows: yRange, viewColumns: 0..<view.descriptor.rx),
            patternCount: yRange.count * view.descriptor.rx)
        return FourDScanTile(yRange: yRange, scanWidth: view.descriptor.rx,
                             detectorHeight: view.descriptor.qy,
                             detectorWidth: view.descriptor.qx,
                             pixels: pixels)
    }

    package func readDoubleAttribute(_ name: String, onObjectPath path: String) -> Double? { nil }
    package func pixelCalibration() -> PixelCalibration? { nil }

    /// Float32 as stored (EMPAD frames are float32), for an unbinned view.
    package nonisolated func storedElementType(for view: LoadView) -> FormatoDataType? {
        vendorStoredType(array.dataType, view: view)
    }

    package func readStoredScanTile(_ view: LoadView, yRange: Range<Int>) throws -> FourDStoredTile {
        guard let type = storedElementType(for: view) else { throw FourDDataSourceError.noStoredRead }
        try view.requireSource(shape: [scanHeight, scanWidth, Self.imageHeight, Self.width])
        guard yRange.lowerBound >= 0, yRange.upperBound <= view.descriptor.ry, !yRange.isEmpty else {
            throw VendorRawError.malformed("The scan rows lie outside the file's scan.")
        }
        try requireDiskAlive()
        let slab = try vendorStoredSlab(array, view: view, viewRows: yRange, viewColumns: 0..<view.descriptor.rx,
                                        detector: (Self.imageHeight, Self.width), hasScanY: hasScanY, hasScanX: hasScanX,
                                        path: rawPath)
        guard slab.dataType == type else { throw VendorRawError.malformed("The file's pixels are not \(type.rawValue).") }
        return FourDStoredTile(yRange: yRange, dataType: type, bytes: slab.bytes)
    }

    /// The raw file an XML names must be there: "could not open scan.raw" did not say that it is the file that is missing (#605).
    /// `folders`: where below its own folder the XML looks for it.
    private static func requireRaw(_ raw: String, in folders: [String], of xml: URL) throws {
        guard let reason = fileUnreadableReason(raw), reason == String(cString: strerror(ENOENT)) else { return }
        let header = xml.lastPathComponent
        let place = folders.isEmpty ? "beside \(header)" : "into the folder \(folders.joined(separator: "/")) beside \(header)"
        throw VendorRawError.cannotOpen(raw, reason: "\(displayFileName(raw)) is missing: \(header) names it as the scan's data. Put it \(place), under exactly this name.")
    }

    /// The `filename` attribute of the XML's `raw_file` element, as written.
    private static func rawFileAttribute(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) else {
            throw VendorRawError.malformed("\(url.lastPathComponent) is not an EMPAD header: it is not readable text.")
        }
        guard let rawTagStart = text.range(of: "<raw_file"),
              let rawTagEnd = text[rawTagStart.lowerBound...].firstIndex(of: ">") else {
            throw VendorRawError.malformed("\(url.lastPathComponent) does not name the scan's .raw file: it has no raw_file entry.")
        }
        let rawTag = String(text[rawTagStart.lowerBound...rawTagEnd])
        guard let filenameRange = rawTag.range(of: #"filename\s*=\s*[\"'][^\"']+[\"']"#,
                                               options: .regularExpression),
              let quote = rawTag[filenameRange].firstIndex(where: { $0 == "\"" || $0 == "'" }) else {
            throw VendorRawError.malformed("\(url.lastPathComponent) does not name the scan's .raw file: its raw_file entry has no filename.")
        }
        let afterQuote = rawTag.index(after: quote)
        guard let endQuote = rawTag[afterQuote...].firstIndex(of: rawTag[quote]) else {
            throw VendorRawError.malformed("\(url.lastPathComponent) is damaged: the name of the scan's .raw file has no end.")
        }
        return String(rawTag[afterQuote..<endQuote])
    }

    /// The XML's scan, the app's precedence: `scan_resolution_x/y` of the `scan_parameters mode="acquire"` block, else of the whole file.
    private static func scanResolution(_ url: URL) throws -> (x: Int, y: Int) {
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        func element(_ name: String, in body: String = "") -> String? {
            let source = body.isEmpty ? text : body
            guard let start = source.range(of: "<\(name)"),
                  let openEnd = source[start.lowerBound...].firstIndex(of: ">"),
                  let close = source.range(of: "</\(name)>", range: openEnd..<source.endIndex) else { return nil }
            return String(source[source.index(after: openEnd)..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let acquireBody: String
        if let scanStart = text.range(of: #"<scan_parameters[^>]*mode\s*=\s*[\"']acquire[\"'][^>]*>"#,
                                      options: .regularExpression),
           let scanEnd = text.range(of: "</scan_parameters>", range: scanStart.upperBound..<text.endIndex) {
            acquireBody = String(text[scanStart.upperBound..<scanEnd.lowerBound])
        } else { acquireBody = text }
        guard let xText = element("scan_resolution_x", in: acquireBody), let scanX = Int(xText), scanX > 0,
              let yText = element("scan_resolution_y", in: acquireBody), let scanY = Int(yText), scanY > 0 else {
            throw VendorRawError.malformed("\(url.lastPathComponent) states no scan_resolution_x and scan_resolution_y above 0.")
        }
        return (scanX, scanY)
    }

    fileprivate static func fileSize(_ path: String) throws -> Int {
        guard let value = try FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber else {
            throw VendorRawError.cannotOpen(path)
        }
        return value.intValue
    }
}

/// Merlin MIB with a companion `.hdr` containing ScanX/ScanY (or Frames per Trigger).
/// The frames are `FormatoMIB.MIBReader(path:convention: .appScanXY)`'s: the ScanX/ScanY companion, the full detector assembly, the
/// unflipped values as Float32 (any header size from 384 to 65536; `pixelCode` is the stored code; since FormatoKit 0.12.0 also a header
/// with no width and height, or one that disagrees with its assembly). A file the kit refuses is refused with the kit's reason: the app's own
/// frame reads are gone (mac4DSTEM#300, they trapped on a crafted header offset).
package actor MIBReader: FourDDataSource {
    /// Where the frames are read from: the kit's lazy array, and the descriptor that watches the disk.
    private enum Source: Sendable {
        case kit(array: any FormatoLazyArray, liveness: MappingLiveness)
    }

    private let path: String
    private let scanHeight: Int
    private let scanWidth: Int
    private let detectorHeight: Int
    private let detectorWidth: Int
    private let dtype: String
    private let source: Source
    /// The kit array's element type (the stored integer type, `keepStoredType`, #260).
    private nonisolated let storedType: FormatoDataType
    /// THE LATCH (as `DM4Reader`): set by the first read that finds the disk gone, never cleared.
    private var diskGone = false

    package init(path: String) throws {
        // Merlin's "save to multiple files" (default1.mib … defaultN.mib beside one default.hdr): the kit reads the parts in order
        // as one scan, and only the kit (the app's own frame reading below is one file). The set is named by its first part, so
        // a window holding it refuses the same set opened from another part.
        if let set = FormatoMIB.MerlinSet.containing(path) {
            self.path = set.parts[0]
            for part in set.parts { if let empty = emptyFileRefusal(part) { throw VendorRawError.malformed(empty) } }
            try requireReadableHeader(set.header)
            let watch = try vendorLiveness(path: set.parts[0])
            let kit: FormatoMIB.MIBReader
            do { kit = try FormatoMIB.MIBReader(set: set, keepStoredType: true) } catch {
                let name = URL(fileURLWithPath: set.header).lastPathComponent
                throw VendorRawError.malformed("This Merlin acquisition (\(set.parts.count) files with \(name)) cannot be read as one scan: \(mibMessage(error)). "
                    + "If parts are missing, \((name as NSString).deletingPathExtension)\(set.parts.count + 1).mib is the first of them.")
            }
            let shape = kit.signal.array.shape
            guard shape.count == 4 else { throw VendorRawError.malformed("The patterns of this Merlin acquisition do not form a scan.") }
            (scanHeight, scanWidth, detectorHeight, detectorWidth) = (shape[0], shape[1], shape[2], shape[3])
            dtype = kit.pixelCode
            source = .kit(array: kit.signal.array, liveness: watch)
            storedType = kit.signal.array.dataType
            return
        }
        self.path = path
        // The .hdr is a sibling of the picked file: one that is there and may not be read (the sandbox) is not called missing.
        let hdrURL = URL(fileURLWithPath: path).deletingPathExtension().appendingPathExtension("hdr")
        if fileUnreadableReason(hdrURL.path) == String(cString: strerror(ENOENT)) {
            if let (part, header) = Self.missingPart(ofSetWith: path) {
                throw VendorRawError.cannotOpen(part, reason: "\(displayFileName(part)) is missing: \(displayFileName(path)) is one part of the scan of \(displayFileName(header)). "
                    + "Keep all files of the scan in one folder.")
            }
            throw VendorRawError.unsupported("\(displayFileName(path)) needs its .hdr file beside it, which states the scan's rows and columns "
                + "(ScanX and ScanY, or Merlin's Frames per Trigger): they are never guessed.")
        }
        try requireReadableHeader(hdrURL.path)
        guard (try? String(contentsOf: hdrURL, encoding: .utf8)) != nil else {
            throw VendorRawError.malformed("\(hdrURL.lastPathComponent) is not a Merlin header: it is not readable text.")
        }
        // The descriptor is opened BEFORE the kit maps the file.
        let watch = try vendorLiveness(path: path)
        let kit: FormatoMIB.MIBReader
        // The kit's refusal keeps its kind (unsupported layout, malformed header, unreadable file), as the app's reader gave it.
        do { kit = try FormatoMIB.MIBReader(path: path, convention: .appScanXY, keepStoredType: true) } catch {
            throw VendorRawError.from(error, path: path)
        }
        let shape = kit.signal.array.shape
        guard shape.count == 4 else { throw VendorRawError.malformed("The patterns of \(displayFileName(path)) do not form a scan.") }
        (scanHeight, scanWidth, detectorHeight, detectorWidth) = (shape[0], shape[1], shape[2], shape[3])
        dtype = kit.pixelCode
        source = .kit(array: kit.signal.array, liveness: watch)
        storedType = kit.signal.array.dataType
    }

    /// The first part that is missing before `path` in Merlin's numbered set, with the set's header: `MerlinSet` takes the parts up to the
    /// first gap, so a part behind the gap belongs to no set and would be asked for a header of its own.
    private static func missingPart(ofSetWith path: String) -> (part: String, header: String)? {
        let url = URL(fileURLWithPath: path), name = url.deletingPathExtension().lastPathComponent
        let digits = String(name.reversed().prefix { $0.isASCII && $0.isNumber }.reversed())
        guard let number = Int(digits), !digits.hasPrefix("0"), digits.count < name.count else { return nil }
        let stem = url.deletingLastPathComponent().appendingPathComponent(String(name.dropLast(digits.count))).path
        func exists(_ file: String) -> Bool { FileManager.default.fileExists(atPath: file) }
        guard exists(stem + ".hdr"), !exists(stem + ".mib") else { return nil }   // else the header is that file's own
        var part = 1
        while part < number, exists("\(stem)\(part).\(url.pathExtension)") { part += 1 }
        return part < number ? ("\(stem)\(part).\(url.pathExtension)", stem + ".hdr") : nil
    }

    /// The stored integer type (little-endian, `keepStoredType`) for an unbinned view.
    package nonisolated func storedElementType(for view: LoadView) -> FormatoDataType? {
        vendorStoredType(storedType, view: view)
    }

    package func readStoredScanTile(_ view: LoadView, yRange: Range<Int>) throws -> FourDStoredTile {
        guard let type = storedElementType(for: view) else { throw FourDDataSourceError.noStoredRead }
        try view.requireSource(shape: [scanHeight, scanWidth, detectorHeight, detectorWidth])
        guard yRange.lowerBound >= 0, yRange.upperBound <= view.descriptor.ry, !yRange.isEmpty else {
            throw VendorRawError.malformed("The scan rows lie outside the file's scan.")
        }
        try requireDiskAlive()
        let slab: FormatoArray
        switch source {
        case .kit(let array, _):
            slab = try vendorStoredSlab(array, view: view, viewRows: yRange, viewColumns: 0..<view.descriptor.rx,
                                        detector: (detectorHeight, detectorWidth), path: path)
        }
        guard slab.dataType == type else { throw VendorRawError.malformed("The file's pixels are not \(type.rawValue).") }
        return FourDStoredTile(yRange: yRange, dataType: type, bytes: slab.bytes)
    }

    package func discoverPrimaryDataset() throws -> DatasetDescriptor {
        DatasetDescriptor(filePath: path, datasetPath: "/Merlin/MIB",
                          shape: [scanHeight, scanWidth, detectorHeight, detectorWidth],
                          dtypeDescription: "\(dtype) big-endian (MIB)", chunkShape: nil)
    }

    /// Same as EMPAD: per-frame headers make frames contiguous units, so a scan
    /// crop seeks past whole frames while a detector crop is sliced out of a
    /// frame that had to be read anyway.
    package nonisolated func loadPushdown(for view: LoadView) -> LoadPushdown { .scanOnly }

    /// One check per public read of a mapped file; latches on the first failure.
    private func requireDiskAlive() throws {
        guard case .kit(_, let liveness) = source else { return }
        if !diskGone, !liveness.isAlive() { diskGone = true }
        if diskGone { throw VendorRawError.volumeGone(displayFileName(path)) }
    }

    /// `viewRows` x `viewColumns` positions of the view over the read crop, BEFORE binning.
    private func block(_ view: LoadView, viewRows: Range<Int>, viewColumns: Range<Int>) throws -> [Float] {
        try requireDiskAlive()
        switch source {
        case .kit(let array, _):
            return try vendorSlab(array, view: view, viewRows: viewRows, viewColumns: viewColumns,
                                  detector: (detectorHeight, detectorWidth), path: path)
        }
    }

    package func readPattern(_ view: LoadView, ry: Int, rx: Int) throws -> [Float] {
        try view.requireSource(shape: [scanHeight, scanWidth, detectorHeight, detectorWidth])
        guard ry >= 0, ry < view.descriptor.ry, rx >= 0, rx < view.descriptor.rx else {
            throw VendorRawError.malformed("The scan position lies outside the file's scan.")
        }
        return view.binned(try block(view, viewRows: ry..<(ry + 1), viewColumns: rx..<(rx + 1)), patternCount: 1)
    }

    package func readScanRow(_ view: LoadView, ry: Int) throws -> [Float] {
        // See EMPADReader.readScanRow: validated here, not only inside the loop.
        try view.requireSource(shape: [scanHeight, scanWidth, detectorHeight, detectorWidth])
        guard ry >= 0, ry < view.descriptor.ry else {
            throw VendorRawError.malformed("The scan row lies outside the file's scan.")
        }
        return view.binned(try block(view, viewRows: ry..<(ry + 1), viewColumns: 0..<view.descriptor.rx),
                           patternCount: view.descriptor.rx)
    }

    package func readScanTile(_ view: LoadView, yRange: Range<Int>) throws -> FourDScanTile {
        try view.requireSource(shape: [scanHeight, scanWidth, detectorHeight, detectorWidth])
        guard yRange.lowerBound >= 0, yRange.upperBound <= view.descriptor.ry else {
            throw VendorRawError.malformed("The scan rows lie outside the file's scan.")
        }
        let pixels = yRange.isEmpty ? [] : view.binned(
            try block(view, viewRows: yRange, viewColumns: 0..<view.descriptor.rx),
            patternCount: yRange.count * view.descriptor.rx)
        return FourDScanTile(yRange: yRange, scanWidth: view.descriptor.rx,
                             detectorHeight: view.descriptor.qy,
                             detectorWidth: view.descriptor.qx,
                             pixels: pixels)
    }

    package func readDoubleAttribute(_ name: String, onObjectPath path: String) -> Double? { nil }
    package func pixelCalibration() -> PixelCalibration? { nil }
}
