//
//  SavePanel.swift
//  Role: a journey answers the app's save panel as a person does (#602): a name, Go to Folder, the panel's own button. The file is
//        then written through the access macOS gives for that choice, which no writer's harness goes through.
//

import XCTest

extension Journey {
    /// The save panel on screen: a dialog of its own (`NSSavePanel`), or a sheet on the window (SwiftUI's `fileExporter`).
    private var savePanel: XCUIElement {
        app.sheets.firstMatch.exists ? app.sheets.firstMatch : app.dialogs.firstMatch
    }

    /// Answers the panel the app has just opened and waits until it is gone and `file` is written. `keepingItsPlace` presses the
    /// panel's button at once: the app proposed the name and the folder itself, and `file` is where it must have pointed.
    func save(to file: URL, keepingItsPlace: Bool = false, timeout: TimeInterval = 60,
              file caller: StaticString = #filePath, line: UInt = #line) {
        let appeared = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in savePanel.exists }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [appeared], timeout: 20), .completed, "no save panel for \(file.lastPathComponent)", file: caller, line: line)
        let panel = savePanel
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "\(file.lastPathComponent) is there before it is saved", file: caller, line: line)
        if !keepingItsPlace {
            let name = panel.textFields["saveAsNameTextField"]
            XCTAssertTrue(name.waitForExistence(timeout: 10), "the save panel has no name field", file: caller, line: line)
            name.click()
            name.typeKey("a", modifierFlags: .command)
            name.typeText(file.lastPathComponent)
            goToFolder(file.deletingLastPathComponent(), file: caller, line: line)
        }
        let button = panel.buttons["OKButton"]   // titled Save, or Export by the file exporter
        XCTAssertTrue(button.waitForExistence(timeout: 10), "the save panel has no default button", file: caller, line: line)
        button.click()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: button)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 20), .completed, "the save panel did not close", file: caller, line: line)
        let written = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in FileManager.default.fileExists(atPath: file.path) }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [written], timeout: timeout), .completed, "no \(file.lastPathComponent) in \(file.deletingLastPathComponent().path)", file: caller, line: line)
    }

    /// ⌘⇧G in the open panel, the folder's path, Return.
    private func goToFolder(_ folder: URL, file caller: StaticString, line: UInt) {
        app.typeKey("g", modifierFlags: [.command, .shift])
        let path = app.textFields["PathTextField"]
        XCTAssertTrue(path.waitForExistence(timeout: 10), "Go to Folder showed no path field", file: caller, line: line)
        path.typeText(folder.path)
        path.typeKey(.return, modifierFlags: [])
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: path)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 10), .completed, "Go to Folder did not close", file: caller, line: line)
    }
}
