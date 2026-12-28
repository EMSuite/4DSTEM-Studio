//
//  CompanionFolder.swift
//  Role: does a picked file need companions of ANOTHER name that the App Sandbox does not let the app read yet (mac4DSTEM#120)?
//
//  The sandbox grants the picked file; RelatedFileAccess extends that to a sibling of the SAME name (scan.mib's scan.hdr,
//  scan.xml's scan.raw). Three real layouts name their companions otherwise, and only the folder reaches them
//  (App/CompanionFolderAccess.swift asks once):
//  - Merlin's "save to multiple files": default1.mib … defaultN.mib beside one default.hdr (the public SrTiO3 save, Zenodo 5113449).
//  - An EMPAD .xml whose raw_file names another file: acquisition_1.xml and scan_x256_y256.raw (Zenodo 23890861).
//  - A DECTRIS ARINA master file: scan_master.h5 and scan_data_000001.h5 and on (Zenodo 24289982).
//  Names are visible without a grant (file-read-metadata is broad), so the companions are found here; whether each opens is the test.
//

import Foundation
import Darwin
import FormatoMIB

package nonisolated enum CompanionFolder {
    /// What the folder prompt says: the picked file's companions in words, and the folder that holds them.
    package struct Need: Equatable, Sendable {
        /// "one of 65 files of a Merlin acquisition (with default.hdr)", "the header of scan_x256_y256.raw".
        package let description: String
        package let folder: URL
    }

    /// The need when a companion of another name exists beside `url` and cannot be opened for reading; nil for any other file,
    /// and when every companion opens (outside the sandbox, or once the folder is granted).
    package static func need(for url: URL) -> Need? {
        switch url.pathExtension.lowercased() {
        case "mib":
            guard let set = MerlinSet.containing(url.path), !([set.header] + set.parts).allSatisfy(canOpen) else { return nil }
            return Need(description: "one of \(set.parts.count + 1) files of a Merlin acquisition (with \(URL(fileURLWithPath: set.header).lastPathComponent))",
                        folder: url.deletingLastPathComponent())
        case "hdr":
            // A Merlin header stands for its .mib files (mac4DSTEM#262): they have other names, so the sandbox, which grants
            // the picked file only, hides them; a folder that cannot be listed is asked for. Outside the sandbox it lists.
            let folder = url.deletingLastPathComponent()
            guard (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) == nil else { return nil }
            return Need(description: "the header of a Merlin acquisition (its .mib files hold the data)", folder: folder)
        case "xml":
            guard let raw = empadRawFile(named: url), raw.deletingPathExtension().lastPathComponent != url.deletingPathExtension().lastPathComponent,
                  FileManager.default.fileExists(atPath: raw.path), !canOpen(raw.path) else { return nil }
            return Need(description: "the EMPAD header of \(raw.lastPathComponent)", folder: url.deletingLastPathComponent())
        case "h5":
            // By the names the detector gives, without HDF5: this runs on the main actor. A scan step may be in `scan.h5`.
            let name = url.lastPathComponent, end = "_master.h5"
            guard name.lowercased().hasSuffix(end) else { return nil }
            let folder = url.deletingLastPathComponent(), base = name.dropLast(end.count)
            let beside = ["\(base)_data_000001.h5", "\(base).h5"].map { folder.appendingPathComponent($0).path }
                .filter { FileManager.default.fileExists(atPath: $0) }
            // A renamed master names data files that cannot be guessed here: ask when the folder cannot be listed, as for `hdr`.
            let hidden = beside.isEmpty ? (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) == nil
                : !beside.allSatisfy(canOpen)
            guard hidden else { return nil }
            return Need(description: "the master file of a DECTRIS ARINA scan (the patterns are in its _data_ files)", folder: folder)
        default:
            return nil
        }
    }

    /// The raw file an EMPAD XML names (`<raw_file filename="…">`), resolved against the XML's folder; nil when it names none.
    package static func empadRawFile(named xml: URL) -> URL? {
        guard let parser = XMLParser(contentsOf: xml) else { return nil }
        let finder = RawFileFinder()
        parser.delegate = finder
        parser.shouldResolveExternalEntities = false
        parser.parse()
        guard let name = finder.filename, !name.isEmpty, !name.contains("/") else { return nil }
        return xml.deletingLastPathComponent().appendingPathComponent(name)
    }

    /// Opens and closes the file: the sandbox answers EPERM here for a file it has not granted, where a metadata check says yes.
    package static func canOpen(_ path: String) -> Bool {
        let descriptor = open(path, O_RDONLY)
        guard descriptor >= 0 else { return false }
        close(descriptor)
        return true
    }
}

private nonisolated final class RawFileFinder: NSObject, XMLParserDelegate {
    var filename: String?
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        if elementName == "raw_file", filename == nil { filename = attributes["filename"] }
    }
}
