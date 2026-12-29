import Foundation
import FormatoDM
import SpectroCore

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
    exit(1)
}

// MARK: - Minimal DM4 byte writer.
// Structure fields (labels, counts, SPECIAL, %%%%, encoded-type ints) are
// big-endian; pixel/primitive values are little-endian. See the archived notes.

struct ByteWriter {
    private(set) var bytes: [UInt8] = []

    mutating func u8(_ v: UInt8) { bytes.append(v) }

    mutating func u16be(_ v: UInt16) {
        bytes.append(UInt8(truncatingIfNeeded: v >> 8))
        bytes.append(UInt8(truncatingIfNeeded: v))
    }

    mutating func u32be(_ v: UInt32) {
        bytes.append(UInt8(truncatingIfNeeded: v >> 24))
        bytes.append(UInt8(truncatingIfNeeded: v >> 16))
        bytes.append(UInt8(truncatingIfNeeded: v >> 8))
        bytes.append(UInt8(truncatingIfNeeded: v))
    }

    mutating func u64be(_ v: UInt64) {
        bytes.append(UInt8(truncatingIfNeeded: v >> 56))
        bytes.append(UInt8(truncatingIfNeeded: v >> 48))
        bytes.append(UInt8(truncatingIfNeeded: v >> 40))
        bytes.append(UInt8(truncatingIfNeeded: v >> 32))
        bytes.append(UInt8(truncatingIfNeeded: v >> 24))
        bytes.append(UInt8(truncatingIfNeeded: v >> 16))
        bytes.append(UInt8(truncatingIfNeeded: v >> 8))
        bytes.append(UInt8(truncatingIfNeeded: v))
    }

    mutating func i16le(_ v: Int16) {
        let u = UInt16(bitPattern: v)
        bytes.append(UInt8(truncatingIfNeeded: u))
        bytes.append(UInt8(truncatingIfNeeded: u >> 8))
    }

    mutating func u16le(_ v: UInt16) {
        bytes.append(UInt8(truncatingIfNeeded: v))
        bytes.append(UInt8(truncatingIfNeeded: v >> 8))
    }

    mutating func i32le(_ v: Int32) {
        let u = UInt32(bitPattern: v)
        bytes.append(UInt8(truncatingIfNeeded: u))
        bytes.append(UInt8(truncatingIfNeeded: u >> 8))
        bytes.append(UInt8(truncatingIfNeeded: u >> 16))
        bytes.append(UInt8(truncatingIfNeeded: u >> 24))
    }

    mutating func f32le(_ v: Float) {
        let u = v.bitPattern
        bytes.append(UInt8(truncatingIfNeeded: u))
        bytes.append(UInt8(truncatingIfNeeded: u >> 8))
        bytes.append(UInt8(truncatingIfNeeded: u >> 16))
        bytes.append(UInt8(truncatingIfNeeded: u >> 24))
    }

    mutating func ascii(_ s: String) { bytes.append(contentsOf: Array(s.utf8)) }
    mutating func raw(_ b: [UInt8]) { bytes.append(contentsOf: b) }
}

// MARK: - DM4 tag-tree fragment builders (DM4: SPECIAL fields are u64be)

/// version=4, root length (unused by the parser — it only discards this
/// value), byteord=1 (little-endian data).
func dm4Header() -> [UInt8] {
    var w = ByteWriter()
    w.u32be(4)
    w.u64be(0)
    w.u32be(1)
    return w.bytes
}

/// A tag group's own is_sorted/is_open/nTags fields.
func groupHeader(nTags: Int) -> [UInt8] {
    var w = ByteWriter()
    w.u8(1); w.u8(0); w.u64be(UInt64(nTags))
    return w.bytes
}

/// A "number" data tag: info = [encType]; encType 3 = int32, one
/// little-endian value.
func numberTag(_ label: String, _ value: Int32) -> [UInt8] {
    var w = ByteWriter()
    w.u8(21)
    w.u16be(UInt16(label.utf8.count))
    w.ascii(label)
    w.u64be(0)                       // per-entry byte count; parser discards it
    w.ascii("%%%%")
    w.u64be(1)                       // ninfo
    w.u64be(3)                       // encType = int32
    w.i32le(value)
    return w.bytes
}

func floatTag(_ label: String, _ value: Float) -> [UInt8] {
    var w = ByteWriter()
    w.u8(21)
    w.u16be(UInt16(label.utf8.count))
    w.ascii(label)
    w.u64be(0)
    w.ascii("%%%%")
    w.u64be(1)
    w.u64be(6)                       // encType = float32
    w.f32le(value)
    return w.bytes
}

/// A subgroup tag entry (kind=20 + label + byte count) immediately followed
/// by that subgroup's own is_sorted/is_open/nTags. Callers append the
/// subgroup's `nTags` children right after this.
func subgroupEntry(_ label: String, nTags: Int) -> [UInt8] {
    var w = ByteWriter()
    w.u8(20)
    w.u16be(UInt16(label.utf8.count))
    w.ascii(label)
    w.u64be(0)
    w.raw(groupHeader(nTags: nTags))
    return w.bytes
}

/// An array data tag: info = [20, elementType, length]. `payload` is the
/// raw little-endian element bytes placed immediately after the header —
/// this is the datacube blob when label == "Data".
func arrayTag(_ label: String, elementType: UInt64, length: UInt64, payload: [UInt8]) -> [UInt8] {
    var w = ByteWriter()
    w.u8(21)
    w.u16be(UInt16(label.utf8.count))
    w.ascii(label)
    w.u64be(0)
    w.ascii("%%%%")
    w.u64be(3)                       // ninfo
    w.u64be(20)                      // encType = array
    w.u64be(elementType)
    w.u64be(length)
    w.raw(payload)
    return w.bytes
}

func unitsTag(_ units: String) -> [UInt8] {
    var payload = ByteWriter()
    for codeUnit in units.utf16 { payload.u16le(codeUnit) }
    return arrayTag("Units", elementType: 4,
                    length: UInt64(units.utf16.count), payload: payload.bytes)
}

func calibrationDimensions(
    labels: [String], scales: [Float], units: [String]
) -> [UInt8] {
    precondition(labels.count == 4 && scales.count == 4 && units.count == 4)
    var dimensions = [UInt8]()
    for index in 0..<4 {
        dimensions += subgroupEntry(labels[index], nTags: 2)
            + floatTag("Scale", scales[index])
            + unitsTag(units[index])
    }
    return subgroupEntry("Calibrations", nTags: 1)
        + subgroupEntry("Dimension", nTags: 4)
        + dimensions
}

/// The standard `ImageData` object `locateDatacube` looks for: `DataType`
/// (int16 = 1), `Dimensions.{0,1,2,3}` (fastest-first: Qx,Qy,Rx,Ry), and a
/// `Data` array tag holding the pixel blob (element type 2 = int16, 2
/// bytes/elem, matching DataType 1).
func imageDataObject(qx: Int32, qy: Int32, rx: Int32, ry: Int32,
                     dataType: Int32 = 1, arrayElementType: UInt64 = 2,
                     dimensionLabels: [String] = ["0", "1", "2", "3"],
                     calibration: [UInt8]? = nil,
                     dataLength: UInt64, dataPayload: [UInt8]) -> [UInt8] {
    imageDataObject(
        rawDimensions: [qx, qy, rx, ry], dataType: dataType,
        arrayElementType: arrayElementType, dimensionLabels: dimensionLabels,
        calibration: calibration, dataLength: dataLength,
        dataPayload: dataPayload
    )
}

func imageDataObject(rawDimensions: [Int32], dataType: Int32,
                     arrayElementType: UInt64,
                     dimensionLabels: [String],
                     calibration: [UInt8]? = nil,
                     dataLength: UInt64, dataPayload: [UInt8]) -> [UInt8] {
    precondition(rawDimensions.count == 4)
    precondition(dimensionLabels.count == 4)
    let dims = subgroupEntry("Dimensions", nTags: 4)
        + numberTag(dimensionLabels[0], rawDimensions[0])
        + numberTag(dimensionLabels[1], rawDimensions[1])
        + numberTag(dimensionLabels[2], rawDimensions[2])
        + numberTag(dimensionLabels[3], rawDimensions[3])
    let data = arrayTag("Data", elementType: arrayElementType,
                        length: dataLength, payload: dataPayload)
    return subgroupEntry("ImageData", nTags: calibration == nil ? 3 : 4)
        + numberTag("DataType", dataType)
        + dims
        + (calibration ?? [])
        + data
}

/// ImageList entry 1 holding `object`, as DigitalMicrograph stores an image (FormatoKit's DM reader walks that structure only).
func listed(_ object: [UInt8]) -> [UInt8] {
    subgroupEntry("ImageList", nTags: 1) + subgroupEntry("", nTags: 1) + object
}

func writeFixture(_ bytes: [UInt8], to url: URL) throws {
    try Data(bytes).write(to: url)
}

// MARK: - Tests

/// Tiny true-4D cube: Ry=2, Rx=2, Qy=2, Qx=3, sequential int16 values.
/// Confirms the A2/A3 edits didn't regress ordinary parsing/decoding.
func testValid(in dir: URL) async throws {
    var pixels = ByteWriter()
    for i in 0..<24 { pixels.i16le(Int16(i)) }
    let body = dm4Header() + groupHeader(nTags: 1)
        + listed(imageDataObject(qx: 3, qy: 2, rx: 2, ry: 2, dataLength: 24, dataPayload: pixels.bytes))
    let url = dir.appendingPathComponent("valid.dm4")
    try writeFixture(body, to: url)

    let reader = try await DM4Reader(path: url.path)
    let ds = try await reader.discoverPrimaryDataset()
    guard ds.shape == [2, 2, 2, 3] else { fail("valid: shape \(ds.shape)") }
    guard ds.dtypeDescription == "int16" else { fail("valid: dtype \(ds.dtypeDescription)") }

    let pattern = try await reader.readPattern(LoadView(fullExtentOf: ds), ry: 1, rx: 0)
    guard pattern == [12, 13, 14, 15, 16, 17] else { fail("valid: readPattern \(pattern)") }

    let row = try await reader.readScanRow(LoadView(fullExtentOf: ds), ry: 0)
    guard row == (0..<12).map(Float.init) else { fail("valid: readScanRow \(row)") }

    let tile = try await reader.readScanTile(LoadView(fullExtentOf: ds), yRange: 0..<2)
    guard tile.pixels == (0..<24).map(Float.init) else { fail("valid: readScanTile \(tile.pixels)") }

    print("PASS: valid tiny 4D cube decodes correct shape and int16 values")
}

/// Si-SiGe.dm4 carries scan axes first (nm) and detector axes second (1/nm)
/// in its fastest-first tag order. Its C-order raw storage is therefore
/// [Qx,Qy,Ry,Rx], so one diffraction pattern is strided rather than a
/// contiguous block. Values here are generated analytically in that storage
/// order, independently of DM4Reader's index code.
func detectorMajorValue(qx: Int, qy: Int, ry: Int, rx: Int) -> UInt16 {
    UInt16(40_000 + qx * 1_000 + qy * 100 + ry * 10 + rx)
}

func expectedDetectorMajorPattern(ry: Int, rx: Int) -> [Float] {
    (0..<4).flatMap { qy in
        (0..<6).map { qx in Float(detectorMajorValue(qx: qx, qy: qy, ry: ry, rx: rx)) }
    }
}

func testUnlabeledDetectorMajorEntries(in dir: URL) async throws {
    // Physical sibling positions count labelled entries too. These mixed
    // labels catch a parser that increments only when a label is empty.
    let mixedDimensions = ["1", "", "", ""]

    let thumbnail = imageDataObject(
        qx: 2, qy: 2, rx: 1, ry: 1,
        dataType: 23, arrayElementType: 10,
        dimensionLabels: mixedDimensions,
        dataLength: 4, dataPayload: [1, 2, 3, 4]
    )

    var pixels = ByteWriter()
    for qx in 0..<6 {
        for qy in 0..<4 {
            for ry in 0..<2 {
                for rx in 0..<3 {
                    pixels.u16le(detectorMajorValue(qx: qx, qy: qy, ry: ry, rx: rx))
                }
            }
        }
    }
    let calibration = calibrationDimensions(
        labels: mixedDimensions,
        scales: [2, 2, 0.06208537, 0.06208537],
        units: ["nm", "nm", "1/nm", "1/nm"]
    )
    let cube = imageDataObject(
        rawDimensions: [3, 2, 4, 6],
        dataType: 10, arrayElementType: 4,
        dimensionLabels: mixedDimensions, calibration: calibration,
        dataLength: 144, dataPayload: pixels.bytes
    )

    var laterPixels = ByteWriter()
    for i in 0..<16 { laterPixels.i16le(Int16(2_000 + i)) }
    let laterCube = imageDataObject(
        qx: 2, qy: 2, rx: 2, ry: 2,
        dataLength: 16, dataPayload: laterPixels.bytes
    )

    let body = dm4Header() + groupHeader(nTags: 1)
        + subgroupEntry("ImageList", nTags: 3)
        + subgroupEntry("Preview", nTags: 1) + thumbnail
        + subgroupEntry("", nTags: 1) + cube
        + subgroupEntry("", nTags: 1) + laterCube
    let url = dir.appendingPathComponent("unlabeled-detector-major.dm4")
    try writeFixture(body, to: url)

    let reader = try await DM4Reader(path: url.path)
    let ds = try await reader.discoverPrimaryDataset()
    guard ds.shape == [2, 3, 4, 6] else {
        fail("unlabeled detector-major entries: shape \(ds.shape)")
    }
    guard ds.datasetPath == "ImageList.2.ImageData.Data" else {
        fail("unlabeled detector-major entries: path \(ds.datasetPath)")
    }
    guard ds.dtypeDescription == "uint16" else {
        fail("unlabeled detector-major entries: dtype \(ds.dtypeDescription)")
    }
    guard let fileCalibration = await reader.pixelCalibration(),
          fileCalibration.rSize == 2, fileCalibration.rUnits == "nm",
          abs((fileCalibration.qSize ?? 0) - 0.06208537) < 1e-8,
          fileCalibration.qUnits == "1/nm" else {
        fail("unlabeled detector-major entries: wrong calibration")
    }
    let pattern = try await reader.readPattern(
        LoadView(fullExtentOf: ds), ry: 1, rx: 2
    )
    guard pattern == expectedDetectorMajorPattern(ry: 1, rx: 2) else {
        fail("unlabeled detector-major entries: wrong cube or pixel order \(pattern)")
    }

    let fullView = LoadView(fullExtentOf: ds)
    let row = try await reader.readScanRow(fullView, ry: 1)
    let expectedRow = (0..<3).flatMap { expectedDetectorMajorPattern(ry: 1, rx: $0) }
    guard row == expectedRow else {
        fail("unlabeled detector-major entries: wrong scan row \(row); expected \(expectedRow)")
    }
    let tile = try await reader.readScanTile(fullView, yRange: 0..<2)
    let expectedTile = (0..<2).flatMap { ry in
        (0..<3).flatMap { rx in expectedDetectorMajorPattern(ry: ry, rx: rx) }
    }
    guard tile.pixels == expectedTile else {
        fail("unlabeled detector-major entries: wrong scan tile")
    }

    let reduced = try LoadView(
        source: ds,
        specification: LoadSpecification(
            scanCrop: AxisCrop(yOffset: 0, xOffset: 1, height: 2, width: 2),
            detectorCrop: AxisCrop(yOffset: 2, xOffset: 2, height: 2, width: 4),
            detectorBin: 2
        )
    )
    let reducedPattern = try await reader.readPattern(reduced, ry: 1, rx: 1)
    let source = expectedDetectorMajorPattern(ry: 1, rx: 2)
    let expectedBinned: [Float] = (0..<1).flatMap { outY in
        (0..<2).map { outX in
            var sum: Float = 0
            for dy in 0..<2 {
                for dx in 0..<2 {
                    sum += source[(2 + outY * 2 + dy) * 6 + 2 + outX * 2 + dx]
                }
            }
            return sum
        }
    }
    guard reducedPattern == expectedBinned else {
        fail("unlabeled detector-major entries: crop/bin mismatch \(reducedPattern)")
    }
    print("PASS: unlabeled detector-major entries preserve axes, calibration, and pixels")
}

/// The scan-fastest read has two code paths: a storage-order sweep for fewer
/// positions than one block (32) and a blocked transpose above that. The
/// fixture above never has 32 positions, so this one does — 45 positions,
/// 70 detector columns, so both loops see full blocks AND remainders — and
/// checks every read against the analytic storage formula, with and without
/// a scan crop, a detector crop and binning. Values are generated in raw
/// storage order, independently of the reader's index code.
func testScanFastestBlockedGather(in dir: URL) async throws {
    let (rx, ry, qy, qx) = (9, 5, 3, 70)
    func value(qx x: Int, qy y: Int, ry sy: Int, rx sx: Int) -> UInt16 {
        UInt16(((x * qy + y) * (ry * rx)) + sy * rx + sx)
    }
    var pixels = ByteWriter()
    for x in 0..<qx { for y in 0..<qy { for sy in 0..<ry { for sx in 0..<rx {
        pixels.u16le(value(qx: x, qy: y, ry: sy, rx: sx))
    } } } }
    let labels = ["1", "2", "3", "4"]
    let cube = imageDataObject(
        rawDimensions: [Int32(rx), Int32(ry), Int32(qy), Int32(qx)],
        dataType: 10, arrayElementType: 4, dimensionLabels: labels,
        calibration: calibrationDimensions(
            labels: labels, scales: [1, 1, 1, 1], units: ["nm", "nm", "1/nm", "1/nm"]),
        dataLength: UInt64(rx * ry * qy * qx), dataPayload: pixels.bytes)
    let url = dir.appendingPathComponent("scan-fastest-blocked.dm4")
    try writeFixture(dm4Header() + groupHeader(nTags: 1) + listed(cube), to: url)

    let reader = try await DM4Reader(path: url.path)
    let ds = try await reader.discoverPrimaryDataset()
    guard ds.shape == [ry, rx, qy, qx] else { fail("blocked gather: shape \(ds.shape)") }
    guard reader.loadPushdown(for: LoadView(fullExtentOf: ds)) == .none else {
        fail("blocked gather: scan-fastest storage must not claim a scan-crop seek")
    }
    func expected(_ view: LoadView, rows: Range<Int>) -> [Float] {
        let crop = view.readDetectorCrop
        let (cy, cx) = (crop?.yOffset ?? 0, crop?.xOffset ?? 0)
        let (h, w) = (crop?.height ?? qy, crop?.width ?? qx)
        let bin = view.specification.detectorBin
        return rows.flatMap { viewY in (0..<view.descriptor.rx).flatMap { viewX in
            (0..<(h / bin)).flatMap { oy in (0..<(w / bin)).map { ox -> Float in
                var sum: Float = 0
                for dy in 0..<bin { for dx in 0..<bin {
                    sum += Float(value(qx: cx + ox * bin + dx, qy: cy + oy * bin + dy,
                                       ry: view.sourceScanY(viewY), rx: view.sourceScanX(viewX)))
                } }
                return sum
            } }
        } }
    }
    let full = LoadView(fullExtentOf: ds)
    let reduced = try LoadView(source: ds, specification: LoadSpecification(
        scanCrop: AxisCrop(yOffset: 1, xOffset: 2, height: 4, width: 6),
        detectorCrop: AxisCrop(yOffset: 1, xOffset: 3, height: 2, width: 65),
        detectorBin: 2))
    for (name, view) in [("full", full), ("reduced", reduced)] {
        let tile = try await reader.readScanTile(view, yRange: 0..<view.descriptor.ry)
        guard tile.pixels == expected(view, rows: 0..<view.descriptor.ry) else {
            fail("blocked gather: \(name) tile disagrees with the storage formula")
        }
        let row = try await reader.readScanRow(view, ry: 1)
        guard row == expected(view, rows: 1..<2) else { fail("blocked gather: \(name) row") }
        let pattern = try await reader.readPattern(view, ry: 2, rx: 1)
        guard pattern == Array(expected(view, rows: 2..<3).dropFirst(pattern.count).prefix(pattern.count)) else {
            fail("blocked gather: \(name) pattern")
        }
    }
    print("PASS: scan-fastest blocked and sweep gathers agree with the storage formula, cropped and binned")
}

/// Four known real-space units cannot identify a diffraction pair — py4DSTEM's
/// documented "invalid calibration" case. The cube must still OPEN, in the
/// legacy detector-fastest layout, with no pixel sizes and a note saying why;
/// the first cut refused the whole file, and a closed file cannot be corrected.
func testContradictoryAxisCalibration(in dir: URL) async throws {
    var pixels = ByteWriter()
    for i in 0..<16 { pixels.i16le(Int16(i)) }
    let calibration = calibrationDimensions(
        labels: ["0", "1", "2", "3"],
        scales: [1, 1, 1, 1], units: ["nm", "nm", "nm", "nm"]
    )
    let body = dm4Header() + groupHeader(nTags: 1)
        + listed(imageDataObject(
            qx: 2, qy: 2, rx: 2, ry: 2,
            calibration: calibration,
            dataLength: 16, dataPayload: pixels.bytes
        ))
    let url = dir.appendingPathComponent("contradictory-axes.dm4")
    try writeFixture(body, to: url)

    let reader = try await DM4Reader(path: url.path)
    let ds = try await reader.discoverPrimaryDataset()
    guard ds.shape == [2, 2, 2, 2] else { fail("contradictory axes: shape \(ds.shape)") }
    guard await reader.pixelCalibration() == nil else {
        fail("contradictory axes: an undecidable calibration was imported")
    }
    guard let note = await reader.calibrationNote, note.contains("nm, nm, nm, nm") else {
        fail("contradictory axes: no note naming the units")
    }
    guard reader.loadPushdown(for: LoadView(fullExtentOf: ds)) == .scanOnly else {
        fail("contradictory axes: legacy layout must report the scan-crop seek")
    }
    let pattern = try await reader.readPattern(LoadView(fullExtentOf: ds), ry: 1, rx: 1)
    guard pattern == [12, 13, 14, 15] else {
        fail("contradictory axes: legacy layout pixels \(pattern)")
    }
    print("PASS: contradictory known axis units open detector-fastest with the calibration dropped and a note")
}

/// One labelled axis does not establish a pair. Partial metadata must retain
/// the compatible detector-fastest layout rather than infer from half a pair.
func testPartiallyMissingAxisCalibration(in dir: URL) async throws {
    var pixels = ByteWriter()
    for i in 0..<120 { pixels.i16le(Int16(i)) }
    let calibration = calibrationDimensions(
        labels: ["0", "1", "2", "3"],
        scales: [1, 1, 1, 1], units: ["nm", "pixel", "1/nm", "1/nm"]
    )
    let body = dm4Header() + groupHeader(nTags: 1)
        + listed(imageDataObject(
            qx: 2, qy: 3, rx: 4, ry: 5,
            calibration: calibration,
            dataLength: 120, dataPayload: pixels.bytes
        ))
    let url = dir.appendingPathComponent("partial-axis-units.dm4")
    try writeFixture(body, to: url)

    let reader = try await DM4Reader(path: url.path)
    let descriptor = try await reader.discoverPrimaryDataset()
    guard descriptor.shape == [5, 4, 3, 2] else {
        fail("partial axis units: inferred from half a pair \(descriptor.shape)")
    }
    print("PASS: partially missing axis units retain the legacy layout")
}

/// Same tags, but the pixel payload is cut short. Before the A2 fix this
/// "opened" and served zero-filled patterns; now discovery must reject the
/// candidate (mapping too short for the declared cube) or a read must throw
/// — never a silent, incomplete-but-successful decode.
func testTruncated(in dir: URL) async throws {
    var pixels = ByteWriter()
    for i in 0..<24 { pixels.i16le(Int16(i)) }
    let full = dm4Header() + groupHeader(nTags: 1)
        + listed(imageDataObject(qx: 3, qy: 2, rx: 2, ry: 2, dataLength: 24, dataPayload: pixels.bytes))
    let truncated = Array(full.dropLast(24))   // drop half of the 48-byte blob
    let url = dir.appendingPathComponent("truncated.dm4")
    try writeFixture(truncated, to: url)

    do {
        let reader = try await DM4Reader(path: url.path)
        let ds = try await reader.discoverPrimaryDataset()
        do {
            _ = try await reader.readPattern(LoadView(fullExtentOf: ds), ry: 1, rx: 0)
            fail("truncated: readPattern silently returned data past EOF")
        } catch {
            // Any thrown error here satisfies "no silent success."
        }
    } catch {
        // Any thrown error at open/discovery time also satisfies it.
    }
    print("PASS: truncated pixel payload never yields a silent zero-filled read")
}

/// Dimensions.{0..3} each ~2^20: ry*rx*qy*qx*elementSize overflows Int64.
/// Before the A3 fix this trapped; now the overflowing candidate must be
/// rejected (not crash), leaving no valid datacube.
func testOverflowDims(in dir: URL) async throws {
    let body = dm4Header() + groupHeader(nTags: 1)
        + listed(imageDataObject(qx: 1_048_576, qy: 1_048_576, rx: 1_048_576, ry: 1_048_576,
                          dataLength: 0, dataPayload: []))
    let url = dir.appendingPathComponent("overflow.dm4")
    try writeFixture(body, to: url)

    do {
        _ = try await DM4Reader(path: url.path)
        fail("overflow dims: discovery unexpectedly succeeded")
    } catch DM4Error.truncated {   // since #605: the array states more data than the file holds, and the refusal says so
        print("PASS: overflow-scale dims reject via truncated, no Int trap")
    } catch {
        fail("overflow dims: wrong error \(error)")
    }
}

/// 200 levels of nested single-child tag groups, then EOF. Before the A3 fix
/// `walkGroup` recursed unboundedly; now depth is capped at 64.
func testDeepNesting(in dir: URL) async throws {
    var body = dm4Header() + groupHeader(nTags: 1)
    for i in 0..<200 { body += subgroupEntry("G\(i)", nTags: 1) }
    let url = dir.appendingPathComponent("deep.dm4")
    try writeFixture(body, to: url)

    do {
        _ = try await DM4Reader(path: url.path)
        fail("deep nesting: discovery unexpectedly succeeded")
    } catch DM4Error.truncated {
        print("PASS: 200 nested tag groups reject via depth cap, no stack overflow")
    } catch {
        fail("deep nesting: wrong error \(error)")
    }
}

@main struct DM4RobustnessHarness {
    static func main() async throws {
        guard CommandLine.arguments.count == 2 else { fail("usage: harness workdir") }
        let workDir = URL(fileURLWithPath: CommandLine.arguments[1])

        try await testValid(in: workDir)
        try await testUnlabeledDetectorMajorEntries(in: workDir)
        try await testScanFastestBlockedGather(in: workDir)
        try await testContradictoryAxisCalibration(in: workDir)
        try await testPartiallyMissingAxisCalibration(in: workDir)
        try await testTruncated(in: workDir)
        try await testOverflowDims(in: workDir)
        try await testDeepNesting(in: workDir)

        print("dm4-robustness-test: all passed")
    }
}
