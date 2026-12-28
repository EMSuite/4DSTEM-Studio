import Foundation
import FormatoCore
import FormatoHDF5

//
//  WorkingMapStore.swift
//  Role: the analyses' own results in the session file (#576): the strain, orientation and phase maps with every number they hold,
//        beside the pictures of them that the result nodes keep. A reopened session gets its maps back to work with, not only to look
//        at.
//
//  On disk, under the session root, one group per analysis:
//      working_maps/<kind>/header       one text dataset, JSON: the store's version, the scan size, the columns, the owner's own words
//      working_maps/<kind>/<column>     one numeric dataset per column, as the numbers are held in memory
//  What a column means is the owner's (`WorkingMapCodec`), never this file's: it only keeps names, types and counts, and checks them.
//
//  Additive, like the replay record: a file without the group reads as it always did, the minimum-reader marker does not move, and a
//  build from before this carries the group through its own saves (`writeFile` copies root children it does not know).
//

package nonisolated struct StoredWorkingMap: Sendable, Equatable {

    /// The analyses whose maps are kept. The raw value is the lineage kind of the run that makes the map, and the group's name.
    package enum Kind: String, CaseIterable, Sendable, Codable {
        case strain
        case orientation = "acom"
        case phase = "phase_mapping"

        /// The map in a sentence.
        package var name: String {
            switch self {
            case .strain: "strain map"
            case .orientation: "orientation map"
            case .phase: "phase map"
            }
        }

        /// The map as a row's title.
        package var title: String { name.prefix(1).uppercased() + name.dropFirst() }
    }

    package enum Column: Sendable, Equatable {
        case uint8([UInt8]), int32([Int32]), float32([Float]), float64([Double])

        package var count: Int {
            switch self {
            case .uint8(let v): v.count
            case .int32(let v): v.count
            case .float32(let v): v.count
            case .float64(let v): v.count
            }
        }

        /// Equal bit for bit, so a NaN equals itself.
        package static func == (a: Self, b: Self) -> Bool {
            switch (a, b) {
            case (.uint8(let x), .uint8(let y)): x == y
            case (.int32(let x), .int32(let y)): x == y
            case (.float32(let x), .float32(let y)): x.count == y.count && zip(x, y).allSatisfy { $0.bitPattern == $1.bitPattern }
            case (.float64(let x), .float64(let y)): x.count == y.count && zip(x, y).allSatisfy { $0.bitPattern == $1.bitPattern }
            default: false
            }
        }
    }

    package let kind: Kind
    package let width: Int
    package let height: Int
    /// The owner's own words about the map, as JSON.
    package let header: String
    /// By name: lower-case letters, digits, `_` and `.`.
    package let columns: [String: Column]

    package init(kind: Kind, width: Int, height: Int, header: String, columns: [String: Column]) {
        self.kind = kind
        self.width = width
        self.height = height
        self.header = header
        self.columns = columns
    }
}

/// What the session file holds for one analysis: its map, or why it cannot be used.
package nonisolated enum StoredWorkingMapRead: Sendable, Equatable {
    case map(StoredWorkingMap)
    case refused(StoredWorkingMap.Kind, String)
}

nonisolated extension BraggVectorEMDWriter {
    static let workingMapsGroup = "working_maps"
    static var workingMapsPath: String { "\(rootPath)/\(workingMapsGroup)" }
    static let workingMapStoreVersion = 1
    private static let workingMapHeader = "header"

    /// The header dataset. `columns` states every column, the empty ones too (they have no dataset).
    private struct WorkingMapManifest: Codable {
        struct Entry: Codable { var name: String, type: String, count: Int }
        var version: Int
        var width: Int, height: Int
        var columns: [Entry]
        var owner: String
    }

    // MARK: Writing

    /// Writes the maps handed to this save, and copies the ones it says nothing about from the file it replaces.
    static func writeWorkingMaps(
        _ maps: [StoredWorkingMap], removing: Set<StoredWorkingMap.Kind>,
        carriedFrom existing: (url: URL, file: SidecarFile)?, into session: HDF5WriteSession,
        cancellation: AnalysisCancellationToken?
    ) throws {
        let written = Set(maps.map(\.kind.rawValue))
        let dropped = Set(removing.map(\.rawValue))
        // By name, not by `Kind`: an analysis a later build keeps here is carried too.
        let carried = (existing?.file.children(of: workingMapsPath) ?? []).filter { !written.contains($0) && !dropped.contains($0) }
        guard !maps.isEmpty || !carried.isEmpty else { return }
        try session.createGroup(workingMapsPath)
        if let existing {
            for name in carried {
                try checkCancellation(cancellation)
                try session.copyObject(from: existing.url, "\(workingMapsPath)/\(name)", to: "\(workingMapsPath)/\(name)")
            }
        }
        for map in maps {
            let group = "\(workingMapsPath)/\(map.kind.rawValue)"
            try session.createGroup(group)
            var entries: [WorkingMapManifest.Entry] = []
            for (name, column) in map.columns.sorted(by: { $0.key < $1.key }) {
                try checkCancellation(cancellation)
                guard isColumnName(name) else { throw WriterError.invalidDimensions("the \(map.kind.name)'s column \(name) has no usable name") }
                let array = try stored(column)
                entries.append(.init(name: name, type: array.dataType.rawValue, count: column.count))
                if column.count > 0 { try session.writeDataset("\(group)/\(name)", array) }
            }
            let manifest = WorkingMapManifest(version: workingMapStoreVersion, width: map.width, height: map.height,
                                              columns: entries, owner: map.header)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try session.writeText("\(group)/\(workingMapHeader)", String(decoding: try encoder.encode(manifest), as: UTF8.self))
        }
    }

    private static func isColumnName(_ name: String) -> Bool {
        name != workingMapHeader && !name.isEmpty && name.utf8.count <= 80 && name.first != "." && name.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" || $0 == "."
        }
    }

    private static func stored(_ column: StoredWorkingMap.Column) throws -> FormatoArray {
        func array<T>(_ values: [T], _ type: FormatoDataType) throws -> FormatoArray {
            try FormatoArray(dataType: type, shape: [values.count], bytes: values.withUnsafeBytes { Data($0) })
        }
        switch column {
        case .uint8(let v): return try array(v, .uint8)
        case .int32(let v): return try array(v, .int32)
        case .float32(let v): return try array(v, .float32)
        case .float64(let v): return try array(v, .float64)
        }
    }

    // MARK: Reading

    /// The kept maps of a session file, one answer per analysis it holds. A map that is damaged, or was stored by a newer version, is
    /// refused by name and alone: the others and the rest of the session are read.
    package static func loadWorkingMaps(
        from url: URL, supportedSchema: Int = SessionSidecarFormat.currentSchema
    ) throws -> [StoredWorkingMapRead] {
        HDF5Serial.acquire(); defer { HDF5Serial.release() }
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let file = try SidecarFile(opening: url)
        guard file.isGroup(rootPath) else { return [] }
        try enforceMinimumReader(file, supportedSchema: supportedSchema)
        return storedWorkingMapKinds(file).map { kind in
            do { return .map(try workingMap(kind, in: file)) } catch let refusal as WorkingMapRefusal {
                return .refused(kind, refusal.reason)
            } catch {
                return .refused(kind, error.localizedDescription)
            }
        }
    }

    /// The analyses the file keeps a map of, without reading the maps.
    static func storedWorkingMapKinds(_ file: SidecarFile) -> [StoredWorkingMap.Kind] {
        guard file.isGroup(workingMapsPath) else { return [] }
        return StoredWorkingMap.Kind.allCases.filter { file.isGroup("\(workingMapsPath)/\($0.rawValue)") }
    }

    private struct WorkingMapRefusal: Error { let reason: String }

    private static func workingMap(_ kind: StoredWorkingMap.Kind, in file: SidecarFile) throws -> StoredWorkingMap {
        let group = "\(workingMapsPath)/\(kind.rawValue)"
        guard let text = try file.stringDataset(workingMapHeader, in: group) else {
            throw WorkingMapRefusal(reason: "its header is missing")
        }
        // The version first: a newer store may state its columns in words this build does not know.
        struct Stamp: Decodable { var version: Int }
        guard let stamp = try? JSONDecoder().decode(Stamp.self, from: Data(text.utf8)) else {
            throw WorkingMapRefusal(reason: "its header cannot be read")
        }
        guard stamp.version <= workingMapStoreVersion else {
            throw WorkingMapRefusal(reason: "it was saved by a newer \(AppName.display)")
        }
        guard let manifest = try? JSONDecoder().decode(WorkingMapManifest.self, from: Data(text.utf8)),
              manifest.width > 0, manifest.height > 0,
              !manifest.width.multipliedReportingOverflow(by: manifest.height).overflow else {
            throw WorkingMapRefusal(reason: "its header cannot be read")
        }
        var columns: [String: StoredWorkingMap.Column] = [:]
        for entry in manifest.columns {
            guard isColumnName(entry.name), columns[entry.name] == nil, let type = FormatoDataType(rawValue: entry.type) else {
                throw WorkingMapRefusal(reason: "its header names a column that no save writes")
            }
            let path = "\(group)/\(entry.name)"
            if entry.count > 0 {
                // Checked before the read: the header and the dataset must agree on what is there.
                guard let info = try? file.reader.datasetInfo(path), info.shape == [entry.count], case .numeric(let held) = info.type,
                      held == type else {
                    throw WorkingMapRefusal(reason: "its column \(entry.name) is not what the header says")
                }
            }
            let array = entry.count > 0 ? try file.reader.readDataset(path) : try FormatoArray(dataType: type, shape: [0], bytes: Data())
            guard array.dataType == type, let column = column(from: array) else {
                throw WorkingMapRefusal(reason: "its column \(entry.name) is not what the header says")
            }
            columns[entry.name] = column
        }
        return StoredWorkingMap(kind: kind, width: manifest.width, height: manifest.height, header: manifest.owner, columns: columns)
    }

    private static func column(from array: FormatoArray) -> StoredWorkingMap.Column? {
        func values<T>(_ zero: T) -> [T] {
            var out = [T](repeating: zero, count: array.count)
            _ = out.withUnsafeMutableBytes { array.bytes.copyBytes(to: $0) }
            return out
        }
        switch array.dataType {
        case .uint8: return .uint8(values(UInt8(0)))
        case .int32: return .int32(values(Int32(0)))
        case .float32: return .float32(values(Float(0)))
        case .float64: return .float64(values(Double(0)))
        default: return nil
        }
    }
}
