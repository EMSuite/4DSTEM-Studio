//
//  OpenRefusalTests.swift
//  A file that does not open says what is wrong with it (#605). The files are damaged as `tools/testfiles/testfiles.py damaged` of the
//  suite damages them: emptied, cut, or parted from their second file. HDF5 and DM files, and the alert: `OpenRefusalAlertTests`.
//

import XCTest
import DSTEMCore
@testable import FourDSTEMStudio

final class OpenRefusalTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("open-refusal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }

    private func write(_ name: String, _ bytes: Data) throws { try bytes.write(to: directory.appendingPathComponent(name)) }

    /// What the alert would say, through the open's own way in.
    private func refusal(of name: String) async -> String? {
        do {
            _ = try await AppState.makeReader(for: directory.appendingPathComponent(name))
            return nil
        } catch { return error.localizedDescription }
    }

    /// Mutation: the size check dropped from `FileRouting.route`: "is not a format … opens", red.
    func testAnEmptyFileIsCalledEmpty() async throws {
        for name in ["scan.h5", "scan.hspy", "scan.dm4", "scan.mib", "scan.raw", "scan.npy", "scan.blo"] {
            try write(name, Data())
            let said = await refusal(of: name)
            XCTAssertEqual(said, "\(name) is empty (0 bytes). The copy may not have finished.")
        }
    }

    /// An alias of the Terminal's kind (a symbolic link) to a whole file has a size of its own; the file behind it counts.
    func testALinkIsJudgedByTheFileBehindIt() throws {
        try write("full.xyz", Data("hello".utf8))
        try write("empty.xyz", Data())
        for (link, target) in [("to-full.xyz", "full.xyz"), ("to-empty.xyz", "empty.xyz")] {
            try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent(link),
                                                       withDestinationURL: directory.appendingPathComponent(target))
        }
        func said(_ name: String) -> String {
            guard case .refused(let why) = FileRouting.route(path: directory.appendingPathComponent(name).path) else { return "opened" }
            return why
        }
        XCTAssertTrue(said("to-empty.xyz").contains("is empty (0 bytes)"), said("to-empty.xyz"))
        XCTAssertTrue(said("to-full.xyz").contains("is not a format"), said("to-full.xyz"))
    }

    /// The header without its data: the missing file is named, and what it is for.
    /// Mutation: `requireRaw` dropped: "Could not open scan.raw.", red.
    func testAnEMPADHeaderWithoutItsRawFileNamesWhatIsMissing() async throws {
        let raw = #"<raw_file filename="scan.raw"/>"#
        let size = "<scan_resolution_x>3</scan_resolution_x><scan_resolution_y>2</scan_resolution_y>"
        for (name, text) in [("resolution.xml", "<root>\(raw)<scan_parameters mode=\"acquire\">\(size)</scan_parameters></root>"),
                             ("pix.xml", "<root>\(raw)<pix_x>3</pix_x><pix_y>2</pix_y></root>")] {
            try write(name, Data(text.utf8))
            let said = await refusal(of: name)
            XCTAssertEqual(said, "scan.raw is missing: \(name) names it as the scan's data. Put it beside \(name), under exactly this name.")
        }
    }

    /// A header that names its data by a path, as the microscope's computer had it, is not told that a file beside it is missing.
    /// Mutation: the path test dropped: "scan.raw is missing …", red.
    func testAnEMPADHeaderThatPointsToAnotherFolderSaysSo() async throws {
        try write("scan.raw", Data(count: 130 * 128 * 4 * 6))
        for path in ["/Volumes/Microscope/day 3/scan.raw", "../scan.raw", "~/data/scan.raw", "D:\\data\\scan.raw", directory.path + "/scan.raw"] {
            try write("pix.xml", Data("<root><raw_file filename=\"\(path)\"/><pix_x>3</pix_x><pix_y>2</pix_y></root>".utf8))
            let said = await refusal(of: "pix.xml")
            XCTAssertEqual(said, "pix.xml names scan.raw with a path that the app does not follow. "
                + "Put scan.raw beside it and write only the file's name into its raw_file entry.")
        }
        try write("pix.xml", Data("<root><raw_file filename=\"scan.raw\"/><pix_x>3</pix_x><pix_y>2</pix_y></root>".utf8))
        let said = await refusal(of: "pix.xml")
        XCTAssertNil(said, "the advice opens the scan")
    }

    /// The advice names the place where the header looks, so that following it opens the scan.
    func testAnEMPADHeaderThatLooksInAFolderBesideItNamesTheFolder() async throws {
        try write("pix.xml", Data("<root><raw_file filename=\"frames/scan.raw\"/><pix_x>3</pix_x><pix_y>2</pix_y></root>".utf8))
        let said = await refusal(of: "pix.xml")
        XCTAssertEqual(said, "scan.raw is missing: pix.xml names it as the scan's data. Put it into the folder frames beside pix.xml, under exactly this name.")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("frames"), withIntermediateDirectories: false)
        try write("frames/scan.raw", Data(count: 130 * 128 * 4 * 6))
        let then = await refusal(of: "pix.xml")
        XCTAssertNil(then, "the advice opens the scan")
    }

    /// Mutation: look for the last name beside the header alone - "scan.raw is missing" while it lies where the header says.
    func testAnEMPADHeaderWithAScanSizeOpensTheFileInTheFolderItNames() async throws {
        let header = "<root><raw_file filename=\"frames/scan.raw\"/><scan_resolution_x>3</scan_resolution_x><scan_resolution_y>2</scan_resolution_y></root>"
        try write("scan.xml", Data(header.utf8))
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("frames"), withIntermediateDirectories: false)
        try write("frames/scan.raw", Data(count: 130 * 128 * 4 * 6))
        let said = await refusal(of: "scan.xml")
        XCTAssertNil(said)
        // Copied beside the header without its folder, as before.
        try FileManager.default.moveItem(at: directory.appendingPathComponent("frames/scan.raw"), to: directory.appendingPathComponent("scan.raw"))
        let flat = await refusal(of: "scan.xml")
        XCTAssertNil(flat)
    }

    /// Merlin's numbered files with one `.hdr`: a part that is lost or empty is named, not the header that is there.
    /// Mutation: `missingPart` dropped: "default4.mib needs its .hdr file beside it", red.
    func testAMerlinSetNamesThePartThatIsLostOrEmpty() async throws {
        try write("default.hdr", Data("HDR,\nFrames per Trigger (Number):\t2\nFrames in Acquisition (Number):\t4\n".utf8))
        for part in [1, 2, 4] { try write("default\(part).mib", mib(frames: 1, number: part)) }
        let gap = await refusal(of: "default4.mib")
        XCTAssertEqual(gap, "default3.mib is missing: default4.mib is one part of the scan of default.hdr. Keep all files of the scan in one folder.")
        let front = await refusal(of: "default1.mib") ?? "opened"
        XCTAssertTrue(front.hasSuffix(". If parts are missing, default3.mib is the first of them."), front)
        try write("default3.mib", Data())
        let empty = await refusal(of: "default1.mib")
        XCTAssertEqual(empty, "default3.mib is empty (0 bytes). The copy may not have finished.")
        try write("default3.mib", mib(frames: 1, number: 3))
        let whole = await refusal(of: "default4.mib")
        XCTAssertNil(whole, "the whole set opens from any part")
        // No set: a number at the end of a name alone, and a header that belongs to a file of its own.
        for name in ["run12.mib", "scan2.mib", "scan.mib"] { try write(name, mib(frames: 1)) }
        try write("scan.hdr", Data("ScanX:\t1\nScanY:\t1\n".utf8))
        for name in ["run12.mib", "scan2.mib"] {
            let alone = await refusal(of: name) ?? "opened"
            XCTAssertTrue(alone.hasPrefix("\(name) needs its .hdr file beside it"), alone)
        }
    }

    /// A whole Merlin file whose header names no scan is not damaged, and an .hdr that is there is not called missing.
    func testAMerlinHeaderIsNamedForWhatItIs() async throws {
        try write("line.mib", mib(frames: 6))
        try write("line.hdr", Data("HDR,\nFrames per Trigger (Number):\t1\nFrames in Acquisition (Number):\t6\nEnd\t\n".utf8))
        let line = await refusal(of: "line.mib") ?? "opened"
        XCTAssertTrue(line.hasPrefix("line.mib cannot be read as a scan: The .hdr has no ScanX/ScanY"), line)
        XCTAssertFalse(line.contains("damaged") || line.contains(".."), line)
        try write("binary.mib", mib(frames: 2))
        try write("binary.hdr", Data([0xFF, 0xFE, 0x00, 0xD8]))
        let binary = await refusal(of: "binary.mib")
        XCTAssertEqual(binary, "binary.hdr is not a Merlin header: it is not readable text.")
        try write("locked.mib", mib(frames: 2))
        try write("locked.hdr", Data("ScanX:\t2\nScanY:\t1\n".utf8))
        try write("shut.raw", Data(count: 130 * 128 * 4 * 6))
        try write("shut.xml", Data("<root><raw_file filename=\"shut.raw\"/></root>".utf8))
        try write("hollow.mib", mib(frames: 2))
        try write("hollow.hdr", Data())
        let hollow = await refusal(of: "hollow.mib")
        XCTAssertEqual(hollow, "hollow.hdr is empty (0 bytes). The copy may not have finished.")
        for (picked, header, access) in [("locked.mib", "locked.hdr", "Drag locked.hdr into the window"),
                                         ("shut.raw", "shut.xml", "Open shut.xml itself (File > Open Dataset…)")] {
            let path = directory.appendingPathComponent(header).path
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
            try XCTSkipIf(fileUnreadableReason(path) == nil, "this user may read every file")
            let locked = await refusal(of: picked)
            XCTAssertEqual(locked, "\(header), the header of the scan, can't be read: Permission denied. Check its permissions in the Finder (File > Get Info).")
            // What the sandbox answers for a file it has not granted.
            XCTAssertEqual(unreadableHeader(header, reason: String(cString: strerror(EPERM))),
                           "\(header), the header of the scan, can't be read: Operation not permitted. "
                               + "\(access): that gives the app access to it.")
        }
    }

    /// The refusals the readers word themselves, and the kit's: whole sentences without the readers' own category in front.
    func testARefusedVendorFileSpeaksInSentences() async throws {
        try write("no-raw.xml", Data("<root><scan_resolution_x>3</scan_resolution_x></root>".utf8))
        try write("ragged.raw", Data(count: 130 * 128 * 4 + 7))
        try write("six.raw", Data(count: 130 * 128 * 4 * 6))
        try write("alone.mib", mib(frames: 1))
        try write("cut.mib", mib(frames: 2).dropLast(256 * 256))
        try write("cut.hdr", Data("ScanX:\t2\nScanY:\t1\n".utf8))
        try write("rows.mib", mib(frames: 2))
        try write("rows.hdr", Data("ScanX:\t2\nScanY:\t3\n".utf8))
        let expected = [
            "no-raw.xml": "no-raw.xml does not name the scan's .raw file: it has no raw_file entry.",
            "ragged.raw": "ragged.raw does not hold a whole number of EMPAD patterns: it is cut off, or not an EMPAD file.",
            "six.raw": "six.raw holds 6 patterns, which make no square scan. Put its .xml file beside it, which states the scan's rows and columns.",
            "alone.mib": "alone.mib needs its .hdr file beside it, which states the scan's rows and columns "
                + "(ScanX and ScanY, or Merlin's Frames per Trigger): they are never guessed.",
        ]
        for (name, sentence) in expected {
            let said = await refusal(of: name)
            XCTAssertEqual(said, sentence)
        }
        for name in ["cut.mib", "rows.mib"] {
            let said = await refusal(of: name) ?? "opened"
            XCTAssertTrue(said.hasPrefix("\(name) cannot be read as a scan: "), said)
        }
        for name in Array(expected.keys) + ["cut.mib", "rows.mib"] {
            let said = await refusal(of: name) ?? "opened"
            XCTAssertFalse(said.contains("vendor"), said)
            XCTAssertTrue(said.hasSuffix("."), said)
        }
    }

    /// Merlin frames of 256 x 256 pixels in 16 bits, the first with the acquisition's frame `number`.
    private func mib(frames: Int, number: Int = 0) -> Data {
        let fields = ["MQ1", String(format: "%06d", number), "00384", "1", "256", "256", "U16", "1x1", "12", "", "2026-07-14T00:00:00.000000Z", "1250000ns", "0", ""]
        let text = Data(fields.joined(separator: ",").utf8)
        let frame = text + Data(count: 384 - text.count) + Data(count: 256 * 256 * 2)
        return (0..<frames).reduce(into: Data()) { all, _ in all.append(frame) }
    }
}
