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

    /// The title says which strain component the picture shows, also while the pointer is on the map (#589). The window is as wide
    /// as a 13-inch laptop's, both side panels open.
    func testTheMapKeepsItsNameUnderThePointer() { checkTheTitleLine(windowWidth: 1280) }

    /// The same where the side panels just still fit (#620).
    func testTheMapKeepsItsNameInANarrowWindow() { checkTheTitleLine(windowWidth: 1100) }

    private func checkTheTitleLine(windowWidth: Int) {
        step("launch with the demo") { launch(arguments: ["--demo-fixture", "--ui-window-width", "\(windowWidth)"]) }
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
        var picture = CGRect.zero
        step("the pointer is off the map") {
            wait(for: "workspace.map").hover()
            waitGone("result.cursorReadout", timeout: 10)
            whole = wait(for: "result.title").frame.width
            picture = wait(for: "result.viewer").frame
        }
        step("the pointer is on the map") {
            wait(for: "result.viewer").hover()
            let value = wait(for: "result.cursorReadout").frame
            let title = element("result.title").frame
            XCTAssertGreaterThanOrEqual(title.width, whole - 1, "the title is cut: \(title.width) of \(whole) points")
            XCTAssertFalse(title.intersects(value), "the value lies over the title")
            XCTAssertEqual(element("result.viewer").frame, picture, "the picture moved when the value came")
        }
        step("the status opens its text") {
            let status = wait(for: "result.statusBadge")
            XCTAssertGreaterThanOrEqual(min(status.frame.width, status.frame.height), 44, "too small for a finger: \(status.frame)")
            XCTAssertFalse(status.frame.intersects(element("result.title").frame), "the status lies over the title")
            status.click()
            XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 10), "no panel with the status's text")
            XCTAssertEqual(element("result.viewer").frame, picture, "the picture moved when the panel opened")
        }
        step("a second click on the status closes it") {
            element("result.statusBadge").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
            XCTAssertTrue(app.popovers.firstMatch.waitForNonExistence(timeout: 10), "the panel stays")
            XCTAssertFalse(app.popovers.firstMatch.waitForExistence(timeout: 2), "the click that closed the panel opened it again")
        }
    }
}
