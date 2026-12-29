//
//  CompanionFolder.swift
//  Role: does a picked file need companions of ANOTHER name that the App Sandbox does not let the app read yet (mac4DSTEM#120)?
//
//  The sandbox grants the picked file; RelatedFileAccess extends that to a sibling of the SAME name (scan.mib's scan.hdr,
//  scan.xml's scan.raw). Four real layouts name their companions otherwise, and only the folder reaches them
//  (App/CompanionFolderAccess.swift asks once):
//  - Merlin's "save to multiple files": default1.mib … defaultN.mib beside one default.hdr (the public SrTiO3 save, Zenodo 5113449).
//  - An EMPAD .xml whose raw_file names another file: acquisition_1.xml and scan_x256_y256.raw (Zenodo 23890861).
//  - A DECTRIS ARINA master file: scan_master.h5 and scan_data_000001.h5 and on (Zenodo 24289982).
//  - A Direct Electron movie: scan_movie.mrc, scan_info.txt and, of a scan that was no raster, scan_scan_coordinates.csv.
//  Names are visible without a grant (file-read-metadata is broad), so the companions are found here; whether each opens is the test.
//  The same files are a part of the scan: an export replaces none of them, and an agent follows none out of its folder (`files`).
//

import Foundation
import Darwin
import FormatoMIB
import FormatoMRC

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
            guard let raw = empadRawFile(named: url), raw.standardizedFileURL.deletingPathExtension() != url.standardizedFileURL.deletingPathExtension(),
                  FileManager.default.fileExists(atPath: raw.path), !canOpen(raw.path) else { return nil }
            return Need(description: "the EMPAD header of \(raw.lastPathComponent)", folder: url.deletingLastPathComponent())
        case "h5", "hdf5", "emd":
            guard files(readWith: url).contains(where: { FileManager.default.fileExists(atPath: $0.path) && !canOpen($0.path) }) else { return nil }
            return Need(description: "the master file of a DECTRIS ARINA scan (the patterns are in its _data_ files)", folder: url.deletingLastPathComponent())
        case "mrc":
            let folder = url.deletingLastPathComponent(), info = DEMovieReader.infoFile(ofMovie: url.path)
            if let info {
                guard !([info] + [DEMovieReader.positionsFile(ofMovie: url.path)].compactMap { $0 }).allSatisfy(canOpen) else { return nil }
            } else {
                // The settings of 20250429_06688_0_movie.mrc are in 20250429_06688_info.txt, found by listing the folder.
                guard url.lastPathComponent.range(of: #"^\d{8}_\d+_(.*_)?movie\.mrc$"#, options: [.regularExpression, .caseInsensitive]) != nil,
                      (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) == nil else { return nil }
            }
            return Need(description: "the movie of a Direct Electron camera (its settings are in \(info.map { ($0 as NSString).lastPathComponent } ?? "an _info.txt file"))",
                        folder: folder)
        default:
            return nil
        }
    }

    /// The files that the dataset at `url` is read from besides `url`; those that a header names, there or not. Of a Merlin acquisition `url` is among them.
    package static func files(readWith url: URL) -> [URL] {
        let folder = url.deletingLastPathComponent(), stem = url.deletingPathExtension()
        switch url.pathExtension.lowercased() {
        case "mib", "hdr":
            guard let set = MerlinSet.containing(url.path) else { return ["hdr", "mib"].map(stem.appendingPathExtension) }
            return ([set.header] + set.parts).map { URL(fileURLWithPath: $0) }
        case "xml":
            // A path in the name counts only without a scan in the header (`EMPADReader`): the file it leads to and the one beside it.
            guard let raw = rawFileName(in: url) else { return [] }
            return [folder.appendingPathComponent(lastName(raw)), URL(fileURLWithPath: raw, relativeTo: folder).standardizedFileURL]
        case "raw":
            let xml = stem.appendingPathExtension("xml")
            return [xml] + files(readWith: xml)
        case "h5", "hdf5", "emd":
            // The detector names it scan_master.h5; renamed, it is known by its content, as the readers know it.
            let name = url.lastPathComponent, data = arinaDataFiles(named: url, ofAnyFile: name.lowercased().hasSuffix("_master.h5"))
            guard !data.isEmpty else { return [] }                       // it holds its own patterns, or is no such scan
            // The reader takes a scan step from `scan.h5` beside `scan_master.h5`; no file names it, so without one the name is free for an export.
            let step = folder.appendingPathComponent(name.replacingOccurrences(of: "_master.h5", with: "") + ".h5")
            return data.map(folder.appendingPathComponent) + (FileManager.default.fileExists(atPath: step.path) ? [step] : [])
        case "mrc":
            return [DEMovieReader.infoFile(ofMovie: url.path), DEMovieReader.positionsFile(ofMovie: url.path)].compactMap { $0 }.map { URL(fileURLWithPath: $0) }
        default:
            return []
        }
    }

    /// Whether `url` is one of `files(readWith: source)`, by file identity, so that a link to one is too. One that is not there yet is known
    /// by its path. One `stat` for each file: a scan can have a thousand.
    package static func isRead(_ url: URL, with source: URL) -> Bool {
        let identity = identity(url), path = url.standardizedFileURL.path
        return files(readWith: source).contains { file in
            if let identity, let other = Self.identity(file) { return identity == other }
            return file.standardizedFileURL.path == path
        }
    }

    private static func identity(_ url: URL) -> [UInt64]? {
        var status = stat()
        return stat(url.path, &status) == 0 ? [UInt64(bitPattern: Int64(status.st_dev)), UInt64(status.st_ino)] : nil
    }

    /// The data files an ARINA master names. HDF5 keeps the name of a linked file as plain text between two zero bytes: they are found
    /// by it, before the HDF5 library may open the file. Without `ofAnyFile` a file that is no master by its content names none.
    /// The detector's names end in .h5. A master that names a file not found here is not opened (`DetectorScanReader.arinaScan`), so that
    /// no scan is read from a file which an export could replace or an agent could follow out of its folder.
    package static func arinaDataFiles(named master: URL, ofAnyFile: Bool = true) -> [String] {
        // The largest public master is 8 MB; a file far above that holds more than names.
        let most = 64 << 20
        guard let file = try? FileHandle(forReadingFrom: master) else { return [] }
        defer { try? file.close() }
        // Any other HDF5 file, mostly GB of patterns, is left alone by its size or by its first bytes.
        guard ofAnyFile || ((try? master.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max) <= most,
              let bytes = try? file.read(upToCount: most), ofAnyFile || bytes.range(of: Data("detectorSpecific".utf8)) != nil else { return [] }
        var names: [String] = [], from = bytes.startIndex
        while let end = bytes.range(of: Data(".h5\0".utf8), in: from..<bytes.endIndex) {
            from = end.upperBound
            let last = end.upperBound - 1, first = max(bytes.startIndex, last - 255)
            guard let zero = bytes[first..<last].lastIndex(of: 0), let name = String(bytes: bytes[(zero + 1)..<last], encoding: .utf8),
                  !name.contains("/"), !names.contains(name) else { continue }
            names.append(name)
        }
        return names
    }

    /// The raw file an EMPAD XML names (`<raw_file filename="…">`), where `EMPADReader` looks for it: in a folder below the XML's when it
    /// is there, else under its own name beside the XML; nil when the XML names none.
    package static func empadRawFile(named xml: URL) -> URL? {
        guard let place = rawFileName(in: xml) else { return nil }
        let folder = xml.deletingLastPathComponent(), below = folder.appendingPathComponent(place)
        let isBelow = !place.hasPrefix("/") && !place.hasPrefix("~") && !place.split(separator: "/").contains("..")
        return isBelow && FileManager.default.fileExists(atPath: below.path) ? below : folder.appendingPathComponent(lastName(place))
    }

    /// The file's own name in a path as the microscope's computer wrote it: Windows writes backslashes.
    private static func lastName(_ place: String) -> String { place.split { $0 == "/" || $0 == "\\" }.last.map(String.init) ?? place }

    private static func rawFileName(in xml: URL) -> String? {
        guard let parser = XMLParser(contentsOf: xml) else { return nil }
        let finder = RawFileFinder()
        parser.delegate = finder
        parser.shouldResolveExternalEntities = false
        parser.parse()
        return finder.filename.flatMap { $0.isEmpty ? nil : $0 }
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
