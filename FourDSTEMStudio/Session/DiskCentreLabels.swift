//
//  DiskCentreLabels.swift
//  Role: the one owner of hand-clicked disk-centre labels (docs/decisions.md
//        "centres, as one attribute"): the click-mode toggle, the labelled
//        positions for the dataset currently open, and the JSON that rides
//        the session sidecar beside calibration
//        (`mac4dstem_disk_centre_labels`, `BraggVectorEMDWriter`). Held by
//        AppState with no forwarding properties; views read
//        `diskCentreLabels.…`.
//
//  A label is a set of hand-clicked disk CENTRES at one scan position, in the
//  detector's NATIVE pixel frame — not a model-size crop, so one labels file
//  scores any model size (the same convention `label_centres.py`
//  of the archived training tools uses). The JSON this store reads and writes is exactly
//  that tool's schema, so archived `tools/disk-detector/evaluate.py` scores app
//  labels and tool labels alike.
//
//  What deliberately does NOT live here: the click gesture and its hit-testing
//  (`DiffractionPane`; the crosses are `DiskLabelOverlay` in `UI/PatternMarks.swift`), the tap-to-pixel mapping
//  (shared with `DetectedDisksOverlay`/`ApertureOverlay`), and the sidecar read/write
//  itself (`AppState`, `Support/SessionSaving.swift`) — this type only holds
//  and (de)serialises the labels.
//

import Foundation
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
#endif
import Observation
import CryptoKit

@Observable
@MainActor
package final class DiskCentreLabelStore {

    // Explicit so the default initializer is `package` (synthesized ones are internal).
    package nonisolated init() {}

    /// One hand-clicked disk centre, in detector pixels: `row` = y, `col` = x.
    /// Encoded as a two-element JSON array `[row, col]`, NOT an object — the
    /// convention `label_centres.py`'s `centres: [[row, col], ...]` uses.
    package struct Centre: Sendable, Codable, Equatable {
        package var row: Float
        package var col: Float

        package init(row: Float, col: Float) {
            self.row = row
            self.col = col
        }

        package init(from decoder: Decoder) throws {
            var container = try decoder.unkeyedContainer()
            row = try container.decode(Float.self)
            col = try container.decode(Float.self)
        }

        package func encode(to encoder: Encoder) throws {
            var container = encoder.unkeyedContainer()
            try container.encode(row)
            try container.encode(col)
        }
    }

    /// One scan position's labels. May carry zero centres — a position the
    /// owner looked at and found nothing to click is still a labelled
    /// position, and `label_centres.py` writes exactly that.
    package struct Position: Sendable, Codable, Equatable {
        package var ry: Int
        package var rx: Int
        package var centres: [Centre]

        package init(ry: Int, rx: Int, centres: [Centre] = []) {
            self.ry = ry
            self.rx = rx
            self.centres = centres
        }
    }

    /// The click-mode toggle (the diffraction pane's "Label centres on
    /// click"). Session-scoped, not dataset-scoped: it survives a dataset
    /// change deliberately, the same way `LearnedDetectionSession`'s
    /// `detectorClass` does — switching datasets to check something and
    /// switching back should not silently drop out of labelling mode.
    package var labelling: Bool = false
    /// `label_centres.py`'s `ingredient` (the ingredients-npz key `evaluate.py`
    /// reads the probe under) and `seed`, carried through a load → save round
    /// trip unchanged; a store that never loaded a tool file writes "app" / 0,
    /// and `evaluate.py --ingredient` names the npz key then (Gate B, 2026-09-08).
    package private(set) var ingredient: String = "app"
    package private(set) var seed: Int = 0

    /// The dataset these labels belong to — the absolute cube path and the
    /// HDF5 dataset path, exactly as `label_centres.py`'s `cube`/`dataset`
    /// fields name them. Set by `reset(filePath:datasetPath:)` on every
    /// dataset activation.
    package private(set) var filePath: String?
    package private(set) var datasetPath: String?

    /// Every labelled position for the current dataset. Kept private so
    /// mutation always goes through `add`/`removeNearest`/`clear`, which
    /// maintain the "one entry per scan position" invariant `centres(ry:rx:)`
    /// relies on.
    package private(set) var positions: [Position] = []

    /// The centres at one scan position, or empty when that position has no
    /// entry yet.
    package func centres(ry: Int, rx: Int) -> [Centre] {
        positions.first(where: { $0.ry == ry && $0.rx == rx })?.centres ?? []
    }

    /// Positions with at least one centre — the "Labelled" count the Disk
    /// centre labels group reports, distinct from `positions.count`, which
    /// would also count zero-centre entries.
    package var labelledPositionCount: Int {
        positions.reduce(0) { $1.centres.isEmpty ? $0 : $0 + 1 }
    }

    /// Every centre across every position.
    package var centreCount: Int {
        positions.reduce(0) { $0 + $1.centres.count }
    }

    package var isEmpty: Bool { centreCount == 0 }

    private func positionIndex(ry: Int, rx: Int, insertingIfMissing: Bool) -> Int? {
        if let index = positions.firstIndex(where: { $0.ry == ry && $0.rx == rx }) {
            return index
        }
        guard insertingIfMissing else { return nil }
        positions.append(Position(ry: ry, rx: rx))
        return positions.count - 1
    }

    /// Add a hand-clicked centre at a scan position, creating the position's
    /// entry if this is its first centre.
    package func add(_ centre: Centre, ry: Int, rx: Int) {
        guard let index = positionIndex(ry: ry, rx: rx, insertingIfMissing: true) else { return }
        positions[index].centres.append(centre)
    }

    /// Remove the centre closest to `centre` at the given position, provided
    /// it lies within `radius` pixels. Returns whether one was removed, so a
    /// caller (the diffraction pane's click handler) can fall back to adding
    /// a new centre when the click missed every existing one.
    package func removeNearest(to centre: Centre, within radius: Float, ry: Int, rx: Int) -> Bool {
        guard let index = positionIndex(ry: ry, rx: rx, insertingIfMissing: false) else { return false }
        var bestOffset: Int?
        var bestDistance = radius
        for (offset, candidate) in positions[index].centres.enumerated() {
            let distance = hypotf(candidate.row - centre.row, candidate.col - centre.col)
            if distance <= bestDistance {
                bestDistance = distance
                bestOffset = offset
            }
        }
        guard let removeOffset = bestOffset else { return false }
        positions[index].centres.remove(at: removeOffset)
        return true
    }

    /// Drop every centre at one scan position (the "Clear This Position"
    /// button). Leaves the position's entry in place, empty, rather than
    /// removing it — a deliberately-empty position is itself information
    /// (see `Position`'s doc comment).
    package func clear(ry: Int, rx: Int) {
        guard let index = positionIndex(ry: ry, rx: rx, insertingIfMissing: false) else { return }
        positions[index].centres.removeAll()
    }

    /// Dataset activation: drop every label and bind to the newly active
    /// dataset. The caller (`AppState`) follows this with a sidecar read
    /// through `load(from:expecting:)` when one exists.
    package func reset(filePath: String, datasetPath: String) {
        self.filePath = filePath
        self.datasetPath = datasetPath
        ingredient = "app"
        seed = 0
        positions = []
        importRefusal = nil
        sidecarHoldsUnrestoredLabels = false
    }

    package enum LabelError: LocalizedError {
        case datasetMismatch(expected: String, found: String)
        case malformed(String)

        package var errorDescription: String? {
            switch self {
            case .datasetMismatch(let expected, let found):
                return "the session file's disk-centre labels belong to \(found), not \(expected) — labels are meaningful only for the dataset the session file sits beside"
            case .malformed(let reason):
                return "the disk-centre labels could not be read: \(reason)"
            }
        }
    }

    /// The wire schema — exactly what archived `tools/disk-detector/label_centres.py`
    /// writes and `evaluate.py`'s `load_labels` reads. `sha256` is optional on
    /// DECODE (a labels file with no positions yet, or one hand-edited, may
    /// lack it); `encodedJSON()` always populates it.
    private struct Document: Codable {
        var cube: String
        var dataset: String
        var ingredient: String
        var frame: String?   // optional on DECODE: a hand-written file may lack it
        var seed: Int
        var positions: [Position]
        var sha256: String?
    }

    /// Encode the current labels in the exact schema `label_centres.py`
    /// writes: `{cube, dataset, ingredient: "app", frame: "native", seed: 0,
    /// positions, sha256}`.
    ///
    /// `sha256` is a hex SHA-256 over the JSON of `positions` ALONE, computed
    /// here with `JSONEncoder`'s `.sortedKeys` output and no pretty-printing
    /// — a canonical encoding, but **not byte-identical to Python's**
    /// `json.dumps(positions, sort_keys=True)`, whose default separators
    /// include a space after every `,` and `:`. The two languages will
    /// therefore compute different hashes over equal content. That is fine:
    /// `evaluate.py`'s `load_labels` only records the value it finds, it
    /// never recomputes or verifies it.
    package func encodedJSON(frame: String = "native") throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let positionsJSON = try encoder.encode(positions)
        let digest = SHA256.hash(data: positionsJSON)
        let sha256 = digest.map { String(format: "%02x", $0) }.joined()
        let document = Document(
            cube: filePath ?? "",
            dataset: datasetPath ?? "",
            ingredient: ingredient,
            frame: frame,
            seed: seed,
            positions: positions,
            sha256: sha256
        )
        return try encoder.encode(document)
    }

    /// Decode a labels JSON document without touching any store state —
    /// used both by `load(from:expecting:)` and directly by tests.
    package static func decode(
        _ data: Data
    ) throws -> (filePath: String, datasetPath: String, ingredient: String, seed: Int, positions: [Position], frame: String?) {
        do {
            let document = try JSONDecoder().decode(Document.self, from: data)
            return (document.cube, document.dataset, document.ingredient, document.seed, document.positions, document.frame)
        } catch let error as LabelError {
            throw error
        } catch {
            throw LabelError.malformed(sessionErrorDetail(error))
        }
    }

    /// Decode `data` and adopt it, but ONLY when its recorded cube path
    /// matches `filePath` — labels clicked against one dataset are meaningless
    /// replayed onto another. On a mismatch (or a malformed document) this
    /// throws and changes nothing: the caller (`AppState`, right after
    /// `reset(filePath:datasetPath:)`) is left with the empty store `reset`
    /// already produced, never a partial or wrong-dataset one.
    package func load(from data: Data, expecting filePath: String) throws {
        let decoded = try Self.decode(data)
        guard decoded.filePath == filePath else {
            throw LabelError.datasetMismatch(expected: filePath, found: decoded.filePath)
        }
        self.filePath = decoded.filePath
        self.datasetPath = decoded.datasetPath
        ingredient = decoded.ingredient
        seed = decoded.seed
        positions = decoded.positions
    }

    /// Why the last "Import Labels…" was refused — ONE line the room shows as an `InspectorWarning`
    /// (T3, owner 2026-10-01: not an alert). Owned here with the labels; cleared by a successful import
    /// and by `reset`.
    package private(set) var importRefusal: String?

    /// "Import Labels…": REPLACE every label with the file's (owner 2026-10-01, answer 1a), but only when
    /// the file's cube path is `filePath` AND every position lies inside the `scanY` × `scanX` scan.
    /// A refusal changes nothing and sets `importRefusal`.
    @discardableResult
    package func importLabels(from data: Data, fileName: String, expecting filePath: String,
                              datasetPath expectedDataset: String, frame expectedFrame: String,
                              scanY: Int, scanX: Int, detectorY: Int, detectorX: Int) -> Bool {
        do {
            let decoded = try Self.decode(data)
            guard decoded.filePath == filePath else {
                importRefusal = "\(fileName) labels another dataset (\(Self.shortPath(decoded.filePath))), not this one (\(Self.shortPath(filePath))) — nothing imported."
                return false
            }
            guard Self.normalisedDataset(decoded.datasetPath) == Self.normalisedDataset(expectedDataset) else {
                importRefusal = "\(fileName) labels the HDF5 dataset \(decoded.datasetPath), not the open one (\(expectedDataset)) — nothing imported."
                return false
            }
            if let line = Self.viewRefusal(decoded.frame, decoded.positions, fileName: fileName, outcome: "nothing imported",
                                           expectedFrame: expectedFrame, scanY: scanY, scanX: scanX,
                                           detectorY: detectorY, detectorX: detectorX) {
                importRefusal = line
                return false
            }
            ingredient = decoded.ingredient
            seed = decoded.seed
            positions = decoded.positions
            importRefusal = nil
            return true
        } catch {
            importRefusal = "\(fileName): \(error.localizedDescription) — nothing imported."
            return false
        }
    }

    /// `label_centres.py` writes the HDF5 dataset without a leading "/", the app's paths carry one: compare without.
    private nonisolated static func normalisedDataset(_ path: String) -> String {
        path.hasPrefix("/") ? String(path.dropFirst()) : path
    }

    /// The one line saying why labels may not apply in THIS view, or nil. A positive frame mismatch refuses; an
    /// ABSENT frame (a hand-written file or an older sidecar) is checked by bounds only. Shared by Import and restore.
    private nonisolated static func viewRefusal(
        _ frame: String?, _ positions: [Position], fileName: String, outcome: String, expectedFrame: String,
        scanY: Int, scanX: Int, detectorY: Int, detectorX: Int
    ) -> String? {
        if let frame, frame != expectedFrame {
            return "\(fileName) was labelled in the \(frame) frame, this view is \(expectedFrame) — \(outcome)."
        }
        if let bad = positions.first(where: { $0.ry < 0 || $0.rx < 0 || $0.ry >= scanY || $0.rx >= scanX }) {
            return "\(fileName) has a position (\(bad.ry), \(bad.rx)) outside this \(scanY) × \(scanX) scan — \(outcome)."
        }
        // Split for the type checker: CI's Swift timed out on the one-expression form (2026-10-04 run 37228021225).
        let rows = Float(detectorY), cols = Float(detectorX)
        func isInside(_ c: Centre) -> Bool { c.row >= 0 && c.col >= 0 && c.row < rows && c.col < cols }
        var outside: Centre?
        for position in positions {
            if let centre = position.centres.first(where: { !isInside($0) }) { outside = centre; break }
        }
        if let centre = outside {
            return "\(fileName) has a centre (\(centre.row), \(centre.col)) outside this \(detectorY) × \(detectorX) detector — \(outcome)."
        }
        return nil
    }

    /// Restore the labels a sidecar carries (reopen, promote). The cube must be the one the sidecar sits beside: the same
    /// path, or the same file name when the folder moved (the recorded file is gone and `filePath` is on disk; the labels
    /// record an absolute path, and a sidecar found beside `filePath` belongs to it by name, as `SessionSourceStamp`
    /// decides for the session; 4DSTEM-Studio#467: labels written before a folder rename never came back). A same-named
    /// cube whose recorded file still exists, or a path not on disk, is refused. Then the labels apply only in the view they were clicked in
    /// (frame tag; an absent frame by bounds). Otherwise the store stays empty — the sidecar keeps them, nothing is
    /// applied silently — and `importRefusal` says why. Returns whether applied. An applied restore is bound to
    /// `filePath`, so the next save records where the cube is now.
    @discardableResult
    package func restore(from data: Data, expecting filePath: String, frame expectedFrame: String,
                         scanY: Int, scanX: Int, detectorY: Int, detectorX: Int) throws -> Bool {
        // Every way out below that applies nothing leaves the sidecar's labels unrestored: flag it first.
        sidecarHoldsUnrestoredLabels = true
        let decoded = try Self.decode(data)
        guard decoded.filePath == filePath || Self.isTheSameFileMoved(recorded: decoded.filePath, current: filePath) else {
            throw LabelError.datasetMismatch(expected: filePath, found: decoded.filePath)
        }
        if let line = Self.viewRefusal(decoded.frame, decoded.positions, fileName: "The saved disk-centre labels",
                                       outcome: "not applied", expectedFrame: expectedFrame, scanY: scanY, scanX: scanX,
                                       detectorY: detectorY, detectorX: detectorX) {
            importRefusal = line
            return false
        }
        sidecarHoldsUnrestoredLabels = false
        self.filePath = filePath
        self.datasetPath = decoded.datasetPath
        ingredient = decoded.ingredient
        seed = decoded.seed
        positions = decoded.positions
        return true
    }

    /// The recorded cube moved to `current`: the same file name, the recorded path gone, the current one on disk.
    static func isTheSameFileMoved(recorded: String, current: String) -> Bool {
        let fileManager = FileManager.default
        return URL(fileURLWithPath: recorded).lastPathComponent == URL(fileURLWithPath: current).lastPathComponent
            && !fileManager.fileExists(atPath: recorded) && fileManager.fileExists(atPath: current)
    }

    /// A refusal decided outside the store (the file could not be read): one line, nothing changed.
    package func refuseImport(_ line: String) { importRefusal = line }

    /// The labels and what rides with them, taken before "Import Labels…" replaces them so Edit > Undo can put
    /// them back (`ReplaceUndo`, UI audit 2026-10-14).
    package struct Snapshot: Equatable {
        package let filePath: String?
        package let datasetPath: String?
        package let ingredient: String
        package let seed: Int
        package let positions: [Position]
    }

    package var snapshot: Snapshot {
        Snapshot(filePath: filePath, datasetPath: datasetPath, ingredient: ingredient, seed: seed, positions: positions)
    }

    /// Puts a snapshot back, but only while the store still describes the dataset the snapshot was taken on:
    /// labels clicked on one cube are meaningless on another (the rule `load` keeps), and a window that opened
    /// another dataset since must not get the first one's labels back by Undo. Returns whether it applied.
    @discardableResult
    package func restoreSnapshot(_ snapshot: Snapshot) -> Bool {
        guard filePath == snapshot.filePath, datasetPath == snapshot.datasetPath else { return false }
        ingredient = snapshot.ingredient
        seed = snapshot.seed
        positions = snapshot.positions
        importRefusal = nil
        return true
    }

    /// The sidecar holds disk-centre labels this view did not restore (another frame, another cube path, an
    /// unreadable labels attribute) — review 2026-10-02 a3. A save carrying the store's labels would REPLACE them
    /// (the writer keeps one labels attribute), so while this is set a sidecar save keeps the sidecar's labels and
    /// says the new ones were not written. Owned here, with the labels (not `AppState`); set by `restore` on every
    /// path that applies nothing and by `noteSidecarLabelsNotRestored()`; cleared by `reset` and by a restore that applies.
    package private(set) var sidecarHoldsUnrestoredLabels = false

    /// The restore never reached `restore` (the labels attribute could not be read from the sidecar).
    package func noteSidecarLabelsNotRestored() { sidecarHoldsUnrestoredLabels = true }

    /// The status-line clause and the Save to Sidecar help while `sidecarHoldsUnrestoredLabels` holds.
    package nonisolated static let withheldLabelsLine =
        "the new disk-centre labels were not written: the session file keeps the labels this view did not restore "
        + "(Export Labels… saves the new ones to a file)"

    /// Parent folder + name, so two same-named cubes in different folders read differently.
    package nonisolated static func shortPath(_ path: String) -> String {
        let url = URL(fileURLWithPath: path)
        let parent = url.deletingLastPathComponent().lastPathComponent
        return parent.isEmpty || parent == "/" ? url.lastPathComponent : "\(parent)/\(url.lastPathComponent)"
    }

    /// The `frame` a labels file is written in and checked against. Labels are clicked in the pixels of the
    /// LOADED view, so a file is valid only in the same view: "native" is the full-extent frame (what
    /// `label_centres.py` writes); any crop or bin makes it name the view, so crops at different offsets differ.
    /// An old export from a cropped or binned view says "native" and is refused there (its frame is unknowable).
    package nonisolated static func frameTag(_ spec: LoadSpecification) -> String {
        if spec.isFullExtent { return "native" }
        func crop(_ c: AxisCrop?) -> String {
            c.map { "\($0.yOffset)+\($0.height),\($0.xOffset)+\($0.width)" } ?? "full"
        }
        return "view(scan \(crop(spec.scanCrop)); detector \(crop(spec.detectorCrop)); bin \(spec.detectorBin))"
    }

    /// Write the current labels to `<datasetName>-centres-<stamp>.json` under
    /// `folder`, creating the folder if needed, and return the file's URL.
    /// `stamp` is an ISO 8601 timestamp with the colons stripped (`:` is not
    /// safe in a filename).
    package func exportForFineTuning(to folder: URL, datasetName: String, frame: String = "native") throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(Self.exportFileName(datasetName: datasetName))
        try encodedJSON(frame: frame).write(to: url, options: .atomic)
        return url
    }

    /// The export's file name, "<dataset>-centres-<ISO 8601 stamp, no colons>.json" — also the Save panel's suggestion.
    package static func exportFileName(datasetName: String, date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let stamp = formatter.string(from: date).replacingOccurrences(of: ":", with: "")
        return "\(datasetName)-centres-\(stamp).json"
    }
}
