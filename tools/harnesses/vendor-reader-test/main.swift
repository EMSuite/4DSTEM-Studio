import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
    exit(1)
}

@main struct VendorReaderHarness {
    static func main() async throws {
        guard CommandLine.arguments.count == 2 else { fail("usage: harness fixture-dir") }
        let root = URL(fileURLWithPath: CommandLine.arguments[1])

        let empad = try EMPADReader(path: root.appendingPathComponent("empad.xml").path)
        let ed = try await empad.discoverPrimaryDataset()
        guard ed.shape == [2, 3, 128, 128], ed.dtypeDescription.contains("little-endian") else {
            fail("EMPAD descriptor \(ed.shape) \(ed.dtypeDescription)")
        }
        let ep = try await empad.readPattern(LoadView(fullExtentOf: ed), ry: 1, rx: 2)
        guard ep.count == 128 * 128, ep[0] == 500_000, ep.last == 516_383,
              !ep.contains(-6) else { fail("EMPAD image/footer separation") }
        let et = try await empad.readScanTile(LoadView(fullExtentOf: ed), yRange: 0..<2)
        guard et.pixels.count == 6 * 128 * 128, et.pixels[128 * 128] == 100_000 else {
            fail("EMPAD scan ordering")
        }
        print("PASS: EMPAD XML shape, little-endian frames, footer crop, and tile order")

        // The XML FormatoEMPAD recognises: its frames equal the app-read ones, whole and cropped, and a scan axis of size 1 is squeezed by the kit
        // and still served as [1, 6, 128, 128].
        let kitXML = try EMPADReader(path: root.appendingPathComponent("empad_kit.xml").path)
        let kd = try await kitXML.discoverPrimaryDataset()
        guard kd.shape == [2, 3, 128, 128] else { fail("EMPAD kit XML descriptor \(kd.shape)") }
        let kitView = LoadView(fullExtentOf: kd)
        let kitTile = try await kitXML.readScanTile(kitView, yRange: 0..<2)
        guard kitTile.pixels == et.pixels else { fail("EMPAD kit XML tile differs from the app-read tile") }
        let kitRow = try await kitXML.readScanRow(kitView, ry: 1)
        guard kitRow == Array(et.pixels[(3 * 128 * 128)...]) else { fail("EMPAD kit XML row") }
        let cropView = try LoadView(source: kd, specification: LoadSpecification(
            scanCrop: AxisCrop(yOffset: 1, xOffset: 1, height: 1, width: 2),
            detectorCrop: AxisCrop(yOffset: 2, xOffset: 4, height: 4, width: 8)))
        let appCropView = try LoadView(source: ed, specification: LoadSpecification(
            scanCrop: AxisCrop(yOffset: 1, xOffset: 1, height: 1, width: 2),
            detectorCrop: AxisCrop(yOffset: 2, xOffset: 4, height: 4, width: 8)))
        let kitCrop = try await kitXML.readScanRow(cropView, ry: 0)
        let appCrop = try await empad.readScanRow(appCropView, ry: 0)
        guard kitCrop == appCrop, kitCrop.count == 2 * 4 * 8 else { fail("EMPAD kit XML cropped row differs") }
        let both = try EMPADReader(path: root.appendingPathComponent("empad_both.xml").path)
        let bd = try await both.discoverPrimaryDataset()
        guard bd.shape == [2, 3, 128, 128] else { fail("EMPAD with both spellings: \(bd.shape), the app's scan_resolution must win") }
        let bt = try await both.readScanTile(LoadView(fullExtentOf: bd), yRange: 0..<2)
        guard bt.pixels == et.pixels else { fail("EMPAD with both spellings: frames differ from the app-read ones") }
        let rowXML = try EMPADReader(path: root.appendingPathComponent("empad_row.xml").path)
        let rd = try await rowXML.discoverPrimaryDataset()
        guard rd.shape == [1, 6, 128, 128] else { fail("EMPAD single-row descriptor \(rd.shape)") }
        let rp = try await rowXML.readPattern(LoadView(fullExtentOf: rd), ry: 0, rx: 4)
        guard rp[0] == 400_000, rp.last == 416_383 else { fail("EMPAD single-row pattern") }
        print("PASS: EMPAD pix_x/pix_y XML is read by the kit: frames, crop and a squeezed scan axis agree with the app-read ones")

        do {
            _ = try EMPADReader(path: root.appendingPathComponent("ambiguous.raw").path)
            fail("ambiguous raw-only EMPAD was accepted")
        } catch let error as VendorRawError {
            guard error.localizedDescription.contains(".xml file beside it") else {
                fail("EMPAD ambiguity error was not actionable: \(error.localizedDescription)")
            }
        }
        print("PASS: non-square raw-only EMPAD fails with companion guidance")

        let mib = try MIBReader(path: root.appendingPathComponent("merlin.mib").path)
        let md = try await mib.discoverPrimaryDataset()
        guard md.shape == [1, 2, 256, 256], md.dtypeDescription.contains("U16") else {
            fail("MIB descriptor \(md.shape) \(md.dtypeDescription)")
        }
        let mp = try await mib.readPattern(LoadView(fullExtentOf: md), ry: 0, rx: 1)
        guard mp.count == 256 * 256, mp[0] == 1000, mp[1] == 1001,
              mp[65534] == Float((1000 + 65534) % 65535) else {
            fail("MIB repeated-header skip or big-endian decode")
        }
        let mt = try await mib.readScanTile(LoadView(fullExtentOf: md), yRange: 0..<1)
        guard mt.pixels.count == 2 * 256 * 256, mt.pixels[256 * 256] == 1000 else {
            fail("MIB scan ordering")
        }
        print("PASS: MIB companion shape, repeated headers, big-endian U16, and tile order")

        // A header size the kit refuses (512) and no width/height in it: read by the app's own frame reads, as before.
        let legacy = try MIBReader(path: root.appendingPathComponent("legacy.mib").path)
        let ld = try await legacy.discoverPrimaryDataset()
        guard ld.shape == [1, 2, 256, 256], ld.dtypeDescription.contains("U16") else { fail("legacy MIB descriptor \(ld.shape)") }
        let lp = try await legacy.readPattern(LoadView(fullExtentOf: ld), ry: 0, rx: 1)
        guard lp[0] == 1000, lp[1] == 1001, lp[65534] == Float((1000 + 65534) % 65535) else { fail("legacy MIB pixels") }
        print("PASS: a MIB with a 512-byte header and no width/height in it still opens (the app's fallback)")
        print("vendor-reader-test: all passed")
    }
}
