// CrystalMapsJourney: Bragg Disks on the demo, then strain from the disks in Crystal Maps (process/ui-testing-2026-10-21.md §3).

import XCTest

final class CrystalMapsJourney: Journey {
    func testStrainFromTheDisks() {
        step("launch with the demo") { launch(arguments: ["--demo-fixture"]) }
        step("detect all disks") {
            waitForLoadingToEnd()
            wait(for: "workspace.braggDisks").click()
            wait(for: "workspace.primaryAction").click()
            waitGone("toolbar.display.busy", timeout: 120)
        }
        step("open Crystal Maps, strain") {
            wait(for: "workspace.map").click()
            wait(for: "task.Strain").click()
            wait(for: "workspace.primaryAction").click()
            waitGone("toolbar.display.busy", timeout: 120)
        }
        step("the strain component is chosen") {
            wait(for: "strain.component", timeout: 30)
        }
    }

    /// A strain map computed, Orientation visited, Strain again: the map is still on screen, not "No Result Yet".
    func testStrainSurvivesAnOrientationVisit() {
        step("launch with the demo") { launch(arguments: ["--demo-fixture"]) }
        step("detect all disks") {
            waitForLoadingToEnd()
            wait(for: "workspace.braggDisks").click()
            wait(for: "workspace.primaryAction").click()
            waitGone("toolbar.display.busy", timeout: 120)
        }
        step("compute strain") {
            wait(for: "workspace.map").click()
            wait(for: "task.Strain").click()
            wait(for: "workspace.primaryAction").click()
            waitGone("toolbar.display.busy", timeout: 120)
            wait(for: "result.viewer", timeout: 30)
        }
        step("visit Orientation") {
            wait(for: "task.ACOM").click()
        }
        step("back to Strain: the map is still shown") {
            wait(for: "task.Strain").click()
            wait(for: "result.viewer", timeout: 10)
            XCTAssertFalse(app.staticTexts["No Result Yet"].exists, "Strain lost its map after an Orientation visit")
        }
    }

    /// Both side panels open, at laptop width (#589) and just above the sidebar's collapse point (#620).
    func testTheMapKeepsItsNameUnderThePointer() {
        checkMapHeader(windowWidth: 1280)
    }

    func testTheNarrowMapOpensItsStatusByClick() {
        checkMapHeader(windowWidth: 1100)
        step("the status is available without a tooltip") {
            let badge = wait(for: "result.statusBadge")
            XCTAssertEqual(badge.elementType, .button)
            badge.click()
            wait(for: "result.statusDetails")
            let detail = words(in: "result.statusDetails")
            XCTAssertTrue(detail.contains("Quantitative"), detail)
        }
    }

    private func checkMapHeader(windowWidth: Int) {
        step("launch with the demo") { launch(arguments: ["--demo-fixture", "--ui-window-width", String(windowWidth)]) }
        step("detect all disks") {
            waitForLoadingToEnd()
            wait(for: "workspace.braggDisks").click()
            wait(for: "workspace.primaryAction").click()
            waitGone("toolbar.display.busy", timeout: 120)
        }
        step("compute strain") {
            wait(for: "workspace.map").click()
            wait(for: "task.Strain").click()
            wait(for: "workspace.primaryAction").click()
            waitGone("toolbar.display.busy", timeout: 120)
            wait(for: "result.viewer", timeout: 30)
        }
        var whole: CGFloat = 0
        var image = CGRect.zero
        step("the pointer is off the map") {
            wait(for: "workspace.map").hover()
            waitGone("result.cursorReadout", timeout: 10)
            whole = wait(for: "result.title").frame.width
            image = element("result.viewer").frame
        }
        step("the pointer is on the map") {
            wait(for: "result.viewer").hover()
            let value = wait(for: "result.cursorReadout").frame
            let title = element("result.title").frame
            XCTAssertGreaterThanOrEqual(title.width, whole - 1, "the title is cut: \(title.width) of \(whole) points")
            XCTAssertFalse(title.intersects(value), "the value lies over the title")
            XCTAssertEqual(element("result.viewer").frame, image, "sampling the map moved it")
        }
    }
}
