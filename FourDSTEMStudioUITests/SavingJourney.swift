// SavingJourney: what the app saves and exports, through its own save panels (#602). A scan is opened, its dark-field image saved to
// the session and exported; the app quits; the scan is opened again and the saved image, not a new one, is shown and exported again.
//
//     tools/run-tests.sh ui SavingJourney
// copies the scan (Fixtures/disk-scan.h5, or the file MAC4DSTEM_UI_SCAN names) into a folder of its own, hands its path over and,
// once the journey has passed, reads the written files back with h5py (tools/lib/check-saved-files.py): the numbers before and after the
// reopening are the same, and are the detector's own sum over the scan. CI runs it on GitHub's Macs, nightly and by hand, on a public
// scan of a twinned nanowire (.github/workflows/ci.yml, `saving`).
// On the same scan the search for the origin once started on a Bragg disk, so a second journey calibrates its origin and saves it, and
// the script compares the saved origin with py4DSTEM's (#608).
//
// Not covered: that the app may still read the session after a restart. Xcode signs a sandboxed app built for testing so that it may
// read every file, so a lost permission would not show here. Writing has no such leave: it goes through the panels.

import ImageIO
import XCTest

final class SavingJourney: Journey {
    /// The scan to open. The app saves beside it.
    private func scanToOpen() throws -> URL {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["MAC4DSTEM_UI_SCAN"],
                                 "no scan to open: tools/run-tests.sh ui SavingJourney puts one into a folder of its own")
        return URL(fileURLWithPath: path)
    }

    func testASavedResultComesBackWhenTheScanIsOpenedAgain() throws {
        let scan = try scanToOpen()
        let folder = scan.deletingLastPathComponent()
        let session = folder.appendingPathComponent(scan.deletingPathExtension().lastPathComponent + ".mac4dstem.h5")
        var saved = ""

        step("open the scan") { open(scan) }
        step("a dark-field image") {
            // The scan opens with an annulus image already, so another image comes first: the title then tells that the preset ran.
            virtualImage("detector.preset.bf", named: "Circle")
            virtualImage("detector.preset.adf", named: "Annulus")
            saved = title()
        }
        step("export its numbers and its picture") {
            wait(for: "workspace.results").click()
            export("result.exportData", to: folder.appendingPathComponent("before.h5"))
            export("result.exportPNG", to: folder.appendingPathComponent("before.png"))
        }
        step("save it to the session") {
            click(wait(for: "result.saveSession"))
            save(to: session, keepingItsPlace: true)
            wait(for: "session.savedResult", timeout: 60)
        }
        step("export a figure") {
            click(reveal(wait(for: "results.figure.export")))
            let figure = folder.appendingPathComponent("figure.png")
            save(to: figure)
            XCTAssertNotNil(pixels(of: figure), "the figure is no picture, or an empty one")
        }
        step("quit") {
            waitIdle()
            app.typeKey("q", modifierFlags: .command)
            XCTAssertTrue(app.wait(for: .notRunning, timeout: 30), "the app did not quit: it still asks something, or hangs")
        }

        step("open the scan again") { open(scan) }
        step("a bright-field image, so that the saved one is not on screen") {
            virtualImage("detector.preset.bf", named: "Circle")
            XCTAssertNotEqual(title(), saved)
        }
        step("choose the saved image in Results") {
            wait(for: "workspace.results").click()
            click(reveal(wait(for: "session.savedResult", timeout: 30)))
            waitForTitle(saved)
        }
        step("export it again") {
            export("result.exportData", to: folder.appendingPathComponent("after.h5"))
            export("result.exportPNG", to: folder.appendingPathComponent("after.png"))
        }
        let before = try XCTUnwrap(pixels(of: folder.appendingPathComponent("before.png")), "before.png is no picture")
        let after = try XCTUnwrap(pixels(of: folder.appendingPathComponent("after.png")), "after.png is no picture")
        XCTAssertEqual(before, after, "the picture of the saved image changed over the reopening")
    }

    func testTheCalibratedOriginIsSavedToTheSession() throws {
        let other = try scanToOpen()   // a copy of its own, so that this session is not the other journey's
        let scan = other.deletingLastPathComponent().appendingPathComponent("origin").appendingPathComponent(other.lastPathComponent)
        let session = scan.deletingPathExtension().appendingPathExtension("mac4dstem.h5")

        step("open the scan") { open(scan) }
        step("calibrate the origin") {
            wait(for: "workspace.prepare").click()
            click(reveal(wait(for: "calibration.action.originProbe", timeout: 30)))
            // The readiness row states the fit only once there is one; the action's own title stays when the fit is flagged. Asked by the
            // row's identifier: the step with a search by text through every element of the window failed on GitHub's Mac (29 Dec 2026).
            let row = "calibration.item.Origin & probe"
            let fitted = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in words(in: row).contains("RMS") }, object: nil)
            XCTAssertEqual(XCTWaiter().wait(for: [fitted], timeout: 120), .completed, "no fit in the readiness row, which says: \(words(in: row))")
            waitIdle()
        }
        step("save it to the session") {
            wait(for: "workspace.results").click()
            click(wait(for: "result.saveSession"))
            save(to: session, keepingItsPlace: true)
            wait(for: "session.savedResult", timeout: 60)
        }
    }

    func testASpectrumIsExportedAsATable() throws {
        let table = try scanToOpen().deletingLastPathComponent().appendingPathComponent("spectrum.csv")
        step("open the spectrum image") {
            launch(arguments: ["--demo-spectrum-fixture"])
            wait(for: "edx.spectrum", timeout: 120)
            waitIdle()
        }
        step("File, Export Spectrum CSV…") {
            app.menuBars.menuBarItems["File"].click()
            let item = app.menuBars.menuItems["Export Spectrum CSV…"]
            XCTAssertTrue(item.waitForExistence(timeout: 10) && item.isEnabled, "the File menu does not offer the spectrum")
            item.click()
            save(to: table)
        }
        let lines = try String(contentsOf: table, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }
        XCTAssertEqual(lines.first, "energy_keV,counts")
        let rows = lines.dropFirst().map { $0.split(separator: ",").compactMap { Double($0) } }
        XCTAssertGreaterThan(rows.count, 100)
        XCTAssertTrue(rows.allSatisfy { $0.count == 2 }, "a row is not an energy and a count")
        XCTAssertTrue(zip(rows, rows.dropFirst()).allSatisfy { $0[0] < $1[0] }, "the energies do not rise")
        XCTAssertGreaterThan(rows.reduce(0) { $0 + $1[1] }, 0, "the spectrum is empty")
    }

    // MARK: helpers

    private func open(_ scan: URL) {
        launch(arguments: ["--open", scan.path])
        wait(for: "result.viewer", timeout: 180)
        waitIdle()
    }

    private func waitIdle() {
        XCTAssertTrue(element("toolbar.display.idle").waitForExistence(timeout: 120), "the app never came back to idle")
    }

    /// Imaging, one of the detector presets, its image on screen: the title names the detector's shape.
    private func virtualImage(_ preset: String, named shape: String) {
        wait(for: "workspace.image").click()
        click(wait(for: preset, timeout: 30))
        waitForTitle(shape)
        waitIdle()
    }

    private func waitForTitle(_ words: String) {
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in title().contains(words) }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: 60), .completed, "the picture is named \(title()), not \(words)")
    }

    private func title() -> String {
        let title = wait(for: "result.title")
        return title.label.isEmpty ? (title.value as? String ?? "") : title.label
    }

    /// One of the exports under the result: a button of its own, or an item of the Export menu where the row is too narrow for them.
    private func export(_ identifier: String, to file: URL) {
        wait(for: "result.saveSession")   // stands in both layouts: the row is drawn
        if !element(identifier).exists { click(wait(for: "result.exportMenu")) }
        click(wait(for: identifier))
        save(to: file)
        waitIdle()
    }

    /// The picture's pixels, 8-bit RGBA; nil when the file is no picture, or one colour from edge to edge.
    private func pixels(of file: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 4 * image.width,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let bytes = context.data.map({ Data(bytes: $0, count: 4 * image.width * image.height) }) else { return nil }
        return bytes.dropFirst(4) == bytes.dropLast(4) ? nil : bytes   // every pixel equals the next one
    }
}
