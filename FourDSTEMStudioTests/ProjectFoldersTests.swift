//
//  ProjectFoldersTests.swift
//  The app target compiles four folders and nothing else, so a new file in Core, Session or Training needs no line in the project
//  (#599). Until 5.6.0 the target took all of FourDSTEMStudio/ minus a hand-kept list; Core/AppName.swift was missing from
//  that list, was compiled twice, and hid a missing import.
//

import XCTest

final class ProjectFoldersTests: XCTestCase {
    private func project() throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("FourDSTEMStudio.xcodeproj/project.pbxproj"), encoding: .utf8)
    }

    /// The lines between `list` and the `);` that closes it, in the first object whose first line contains `object`.
    private func entries(of list: String, in object: String, _ text: String) throws -> [String] {
        let start = try XCTUnwrap(text.range(of: object), object)
        let open = try XCTUnwrap(text.range(of: list + " = (", range: start.upperBound..<text.endIndex), list)
        let close = try XCTUnwrap(text.range(of: ");", range: open.upperBound..<text.endIndex))
        return text[open.upperBound..<close.lowerBound].split(separator: "\n")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\t, \"")) }.filter { !$0.isEmpty }
    }

    /// The folder names of a target's synchronized groups: `0000…11 /* App */` is `App`.
    private func folders(ofTarget name: String, _ text: String) throws -> [String] {
        try entries(of: "fileSystemSynchronizedGroups", in: "/* \(name) */ = {\n\t\t\tisa = PBXNativeTarget;", text)
            .map { $0.components(separatedBy: "/* ").last?.replacingOccurrences(of: " */", with: "") ?? $0 }
    }

    /// Mutation: the app target back on the whole FourDSTEMStudio folder, or Core added to its folders - red.
    func testTheAppTargetTakesFourFoldersAndTheIPadTargetItsOwn() throws {
        let text = try project()
        XCTAssertEqual(try folders(ofTarget: "FourDSTEMStudio", text), ["App", "UI", "Support", "Resources"],
                       "Core, Session and Training are built by the package alone")
        XCTAssertEqual(try folders(ofTarget: "FourDSTEMStudioPad", text), ["FourDSTEMStudioPad"])
    }

    /// The detector is copied as one folder (its record and its weights side by side), so its two entries stay out of the synchronized copy.
    func testTheOnlyExceptionsOfTheAppAreTheDetectorsTwoFiles() throws {
        let text = try project()
        XCTAssertEqual(try entries(of: "membershipExceptions", in: "in \"FourDSTEMStudio\" target */ = {", text),
                       ["DiskDetector/disk-detector-heatmap-256.json", "DiskDetector/disk-detector-heatmap-256.mlpackage"])
        XCTAssertEqual(text.components(separatedBy: "folder in \"FourDSTEMStudio\" target */ = {").count - 1, 1, "one list, no second one")
    }

    /// What lies beside the four folders reaches the app only by name.
    func testThePrivacyManifestAndTheIconAreNamedResources() throws {
        let resources = try entries(of: "files", in: "000000000000000140000000 /* Resources */ = {\n\t\t\tisa = PBXResourcesBuildPhase;", try project())
        for wanted in ["PrivacyInfo.xcprivacy in Resources", "mac4DSTEM.icon in Resources", "DiskDetector in Resources"] {
            XCTAssertTrue(resources.contains { $0.contains(wanted) }, "\(wanted) is missing")
        }
        XCTAssertFalse(resources.contains { $0.contains(".plist") || $0.contains(".entitlements") }, "a build input is not a resource")
    }
}
