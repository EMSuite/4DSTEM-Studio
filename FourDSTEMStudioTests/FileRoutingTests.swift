// ROADMAP task 6: Open routes by content (FormatoKit's sniff), an .msa spectrum opens in the Spectroscopy room and the room writes
// one back. One routing test per format family, including the refusals and the HDF5-by-signature fallback.

import XCTest
import DSTEMCore
import SpectroCore
@testable import FourDSTEMStudio

@MainActor
final class FileRoutingTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("routing-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func file(_ name: String, _ bytes: [UInt8]) throws -> String {
        let url = dir.appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url.path
    }
    private let hdf5: [UInt8] = [0x89, 0x48, 0x44, 0x46, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0]

    func testEveryFormatFamilyRoutesByContent() throws {
        XCTAssertEqual(FileRouting.route(path: try file("a.dm4", [0, 0, 0, 4, 0, 0, 0, 0])), .digitalMicrograph)
        XCTAssertEqual(FileRouting.route(path: try file("a.dm3", [0, 0, 0, 3, 0, 0, 0, 0])), .digitalMicrograph)
        XCTAssertEqual(FileRouting.route(path: try file("a.mib", [1, 2, 3, 4])), .merlinMIB)
        XCTAssertEqual(FileRouting.route(path: try file("a.xml", [60, 63])), .empad)
        XCTAssertEqual(FileRouting.route(path: try file("a.raw", [1, 2, 3, 4])), .empad, "the EMPAD data file the kit does not name")
        XCTAssertEqual(FileRouting.route(path: try file("a.h5", hdf5)), .hdf5)
        XCTAssertEqual(FileRouting.route(path: try file("a.emd", hdf5)), .hdf5)
        XCTAssertEqual(FileRouting.route(path: try file("a.hspy", hdf5)), .hdf5, "HyperSpy is HDF5 (FormatoKit 0.19 names it)")
        XCTAssertEqual(FileRouting.route(path: try file("a.msa", Array("#FORMAT : EMSA/MAS Spectral Data File\n".utf8))), .singleSpectrum)
    }

    func testImagesAndUnknownFilesAreRefusedWithASentenceNamingTheFile() throws {
        guard case .refused(let tiff) = FileRouting.route(path: try file("im.tif", [0x49, 0x49, 42, 0, 8, 0, 0, 0])) else { return XCTFail() }
        XCTAssertTrue(tiff.contains("im.tif") && tiff.contains("TIFF"), tiff)
        guard case .refused(let mrc) = FileRouting.route(path: try file("v.mrc", [0, 0, 0, 0, 0, 0, 0, 0])) else { return XCTFail() }
        XCTAssertTrue(mrc.contains("MRC"), mrc)
        // FormatoKit 0.20 names TIA: a .ser with its byte-order mark, and an .emi by its extension.
        guard case .refused(let ser) = FileRouting.route(path: try file("s.ser", [0x49, 0x49, 0x97, 0x01, 0, 0, 0, 0])) else { return XCTFail() }
        XCTAssertTrue(ser.contains("s.ser") && ser.contains("TIA"), ser)
        guard case .refused(let emi) = FileRouting.route(path: try file("s.emi", [0, 0, 0, 0])) else { return XCTFail() }
        XCTAssertTrue(emi.contains("TIA"), emi)
        // FormatoKit 0.24 names the SEM-EDS files: a Bruker .bcf by its signature, an EDAX .spd by its extension, a JEOL .pts by its first word.
        for (name, bytes) in [("m.bcf", Array("AAMVHFSS".utf8)), ("m.spd", [0, 0, 0, 0]), ("m.pts", [0x30, 0x01, 0, 0])] as [(String, [UInt8])] {
            guard case .refused(let eds) = FileRouting.route(path: try file(name, bytes)) else { return XCTFail(name) }
            XCTAssertTrue(eds.contains(name) && eds.contains("SEM-EDS"), eds)
        }
        // The kit reads NumPy arrays; the app does not yet, and says so instead of handing one to the HDF5 reader.
        guard case .refused(let array) = FileRouting.route(path: try file("scan.npy", [0x93] + Array("NUMPY".utf8) + [1, 0, 0, 0])) else { return XCTFail() }
        XCTAssertTrue(array.contains("scan.npy") && array.contains("NumPy"), array)
        guard case .refused(let other) = FileRouting.route(path: try file("notes.txt", Array("hello".utf8))) else { return XCTFail() }
        XCTAssertTrue(other.contains("notes.txt"), other)
        // The kit's dedicated-reader refusal: extension and bytes disagree (a .dm4 that is not DM) falls to the signature check.
        guard case .refused = FileRouting.route(path: try file("fake.dm4", [1, 2, 3, 4, 5, 6, 7, 8])) else { return XCTFail() }
    }

    func testAnUnknownExtensionWithAnHDF5SignatureStillGoesToTheHDF5Reader() throws {
        XCTAssertEqual(FileRouting.route(path: try file("data.py4dstem", hdf5)), .hdf5)
        XCTAssertEqual(FileRouting.route(path: try file("wrongext.dm4", hdf5)), .hdf5, "the bytes win over the extension")
    }

    func testOpenRefusesWhatIsNotA4DDatasetInTheRoutesWords() async throws {
        let tif = try file("im.tif", [0x49, 0x49, 42, 0, 8, 0, 0, 0])
        do { _ = try await AppState.makeReader(for: URL(fileURLWithPath: tif)); XCTFail("a TIFF is not a cube") }
        catch { XCTAssertTrue((error as? LocalizedError)?.errorDescription?.contains("TIFF") == true) }
        let msa = try file("s.msa", Array("x".utf8))
        do { _ = try await AppState.makeReader(for: URL(fileURLWithPath: msa)); XCTFail("a spectrum is not a cube") }
        catch { XCTAssertTrue((error as? LocalizedError)?.errorDescription?.contains("single spectrum") == true) }
    }

    // MARK: .msa through the room

    func testAMSAWithNegativeCountsIsRefused() throws {
        let data = try FileRouting.msaData(counts: [1, -2, 3], offsetKeV: 0, scaleKeV: 0.01, title: "bad", beamEnergyKeV: nil)
        let path = dir.appendingPathComponent("bad.msa").path
        try data.write(to: URL(fileURLWithPath: path))
        XCTAssertThrowsError(try FileRouting.spectrumImage(msaPath: path))
    }
}

// MARK: Velox single spectra (real files under References/, not committed: skipped when absent)

@MainActor
final class VeloxSingleSpectrumTests: XCTestCase {
    private func reference(_ relative: String) throws -> String {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("References/velox-parity/" + relative).path
        guard FileManager.default.fileExists(atPath: path) else { throw XCTSkip("References/velox-parity/\(relative) is not on this machine") }
        return path
    }

    /// `fei_emd_spectrum.emd` (Velox v4, one 4096-channel EDX spectrum): a one-pixel spectrum image with the file's axis, its counts
    /// and the beam energy it states; live and real time ride along when the kit maps them.
    func testTheVeloxSpectrumOpensAsAOnePixelImageWithItsTimes() throws {
        let path = try reference("fei_emd_files/fei_emd_spectrum.emd")
        let opened = try XCTUnwrap(FileRouting.veloxSpectrum(path: path), "the kit reads one spectrum from this file")
        XCTAssertEqual([opened.image.nx, opened.image.ny, opened.image.channels], [1, 1, 4096])
        XCTAssertGreaterThan(opened.image.energyAxis.scale, 0)
        XCTAssertGreaterThan(opened.image.sum(mask: nil).reduce(0, +), 0)
        // The kit's single-spectrum reader maps no live or real time for this v4 file (its `Detector` metadata sits elsewhere): the
        // times are nil here and stay a kit ask (mac4DSTEM/FormatoKit#10); when the kit maps them they are non-negative and live <= real.
        if let live = opened.liveTimeSeconds, let real = opened.realTimeSeconds { XCTAssertLessThanOrEqual(live, real * 1.0001) }
        XCTAssertGreaterThan(opened.image.metadata.beamEnergyKeV ?? 0, 0, "the file states its beam energy")
        XCTAssertEqual(opened.image.metadata.origin, .veloxEMD)
    }

    func testAnImageOnlyVeloxFileIsNotASingleSpectrum() throws {
        let path = try reference("fei_emd_files/fei_emd_image.emd")
        XCTAssertNil(FileRouting.veloxSpectrum(path: path))
    }
}
