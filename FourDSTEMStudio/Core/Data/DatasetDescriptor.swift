import Foundation

// `nonisolated` on the TYPE, so the synthesized `Hashable`/`Equatable`
// conformances are too: the app builds with MainActor default isolation, and
// an isolated conformance used from the readers' nonisolated contexts is an
// error in the Swift 6 language mode. The per-member markers predate this and
// stay — they are what the members mean. // v2 S3
package nonisolated struct DatasetDescriptor: Identifiable, Hashable {
    package let id = UUID()

    /// Absolute path to the .h5 file on disk.
    package let filePath: String
    /// Internal HDF5 path to the dataset, e.g. "/4DSTEM_experiment/.../data".
    package let datasetPath: String
    /// Dataset dimensions in HDF5 order. For 4D-STEM: [Ry, Rx, Qy, Qx].
    package let shape: [Int]
    /// e.g. "float32", "float64", "uint16".
    package let dtypeDescription: String
    /// Chunk dimensions if the dataset is chunked, empty when its reader does not say them, nil for contiguous data.
    package let chunkShape: [Int]?
    /// Rank of the dataset AS STORED. `H5Reader.describe` promotes a rank-3
    /// dataset to one scan row, so `shape.count` is 4 either way; discovery
    /// needs the difference, because a stored rank-4 cube beats a promoted
    /// rank-3 array whatever their paths. Defaults to `shape.count`. // 2026-09-04
    package let storedRank: Int
    /// What the person has to know about how the file was read: a scan taken as a square, patterns that were never recorded,
    /// pixel sizes that were not taken over. Shown wherever the dataset is described; nil when there is nothing to say.
    package let openingNote: String?
    /// The HDF5 root attribute ("/") under which a scan that Preprocess writes keeps the note of the file it was made from (#586).
    package static let openingNoteAttribute = "opening_note"

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
    package nonisolated init(filePath: String, datasetPath: String, shape: [Int], dtypeDescription: String, chunkShape: [Int]?, storedRank: Int? = nil,
                             openingNote: String? = nil) {
        self.filePath = filePath
        self.datasetPath = datasetPath
        self.shape = shape
        self.dtypeDescription = dtypeDescription
        self.chunkShape = chunkShape
        self.storedRank = storedRank ?? shape.count
        self.openingNote = openingNote
    }

    package nonisolated var is4D: Bool { shape.count == 4 }

    package nonisolated var ry: Int { is4D ? shape[0] : 0 }
    package nonisolated var rx: Int { is4D ? shape[1] : 0 }
    package nonisolated var qy: Int { is4D ? shape[2] : 0 }
    package nonisolated var qx: Int { is4D ? shape[3] : 0 }

    /// Bytes if the full cube were resident as float32; `Int.max` when that does not fit an Int (a crafted HDF5 shape, mac4DSTEM#300),
    /// which every admission check reads as "does not fit".
    package nonisolated var byteCountAsFloat32: Int {
        var bytes = 4
        for extent in shape {
            guard extent >= 0 else { return Int.max }
            let (next, overflow) = bytes.multipliedReportingOverflow(by: extent)
            if overflow { return Int.max }
            bytes = next
        }
        return bytes
    }

    package nonisolated var shapeString: String { shape.map(String.init).joined(separator: " x ") }

    package nonisolated var fileName: String { (filePath as NSString).lastPathComponent }
}
