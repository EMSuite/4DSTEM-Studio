//
//  OpenRefusalAlertTests.swift
//  A cut HDF5 file is refused with HDF5's reason, and the alert of a file that does not open is titled as one (#605).
//

import XCTest
import DSTEMCore
@testable import FourDSTEMStudio

@MainActor
final class OpenRefusalAlertTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("open-refusal-alert-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }

    /// The first half of a whole HDF5 file, as an interrupted copy leaves it.
    private func cutFile(_ name: String = "scan.h5") throws -> URL {
        let whole = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/qshape3.mac4dstem.h5")
        let bytes = try Data(contentsOf: whole), cut = directory.appendingPathComponent(name)
        try bytes.prefix(bytes.count / 2).write(to: cut)
        return cut
    }

    /// Mutation: `H5Reader.init` drops the kit's error again: no reason in brackets, red.
    func testACutHDF5FileIsRefusedWithTheReason() async throws {
        for name in ["scan.h5", "scan.hspy"] {
            let file = try cutFile(name)
            do {
                _ = try await AppState.makeReader(for: file)
                XCTFail("half of \(name) opened")
            } catch {
                let said = error.localizedDescription
                XCTAssertTrue(said.hasPrefix("\(name) cannot be opened as an HDF5 file ("), said)
                XCTAssertTrue(said.hasSuffix("). If it was copied, copy it again."), said)
                XCTAssertFalse(said.contains(directory.lastPathComponent), "no folder above the file: \(said)")
            }
        }
    }

    /// HDF5's own words can carry the whole path: the file's name stands in its place.
    func testTheReasonNeverNamesTheFolders() {
        let path = "/Users/someone/Unpublished/scan.h5"
        XCTAssertEqual(H5Error.cannotOpenFile(path, reason: "unable to open file: name = '\(path)'").errorDescription,
                       "scan.h5 cannot be opened as an HDF5 file (unable to open file: name = 'scan.h5'). If it was copied, copy it again.")
        XCTAssertEqual(H5Error.cannotOpenFile(path).errorDescription, "scan.h5 cannot be opened as an HDF5 file. If it was copied, copy it again.")
    }

    /// The EDS room's own Open says the same of a file that holds nothing.
    func testTheEDSRoomCallsAnEmptyFileEmpty() throws {
        for name in ["map.emd", "map.dm4"] {
            let file = directory.appendingPathComponent(name)
            try Data().write(to: file)
            XCTAssertThrowsError(try EDXOpening.open(url: file)) {
                XCTAssertEqual($0.localizedDescription, "\(name) is empty (0 bytes). The copy may not have finished.")
            }
        }
    }

    /// The alert's title follows its cause. Mutation: `openFile`'s own catch presents without the title: red.
    func testTheAlertSaysThatAFileDidNotOpen() async throws {
        let state = AppState()
        await state.openFileAsync(url: try cutFile())
        XCTAssertEqual(state.errorTitle, "\(AppName.display) can't open this file")
        XCTAssertTrue(state.errorMessage?.hasPrefix("scan.h5 ") == true, state.errorMessage ?? "no alert")
    }

    /// Another failure after it has the general title again, also where the message is set without `present`.
    func testAnotherFailureTakesTheGeneralTitle() {
        let state = AppState()
        state.presentOpenFailure(SimpleError("scan.h5 is empty (0 bytes)."))
        state.present(SimpleError("The figure could not be written."))
        XCTAssertEqual(state.errorTitle, AppState.generalErrorTitle)
        state.presentOpenFailure(SimpleError("scan.h5 is empty (0 bytes)."))
        state.errorMessage = nil
        XCTAssertNotEqual(state.errorTitle, AppState.generalErrorTitle, "the title stays while the alert closes")
        state.errorMessage = "The maps were saved, but the app could not look at them again."
        XCTAssertEqual(state.errorTitle, AppState.generalErrorTitle)
    }
}
