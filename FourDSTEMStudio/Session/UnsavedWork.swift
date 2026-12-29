//
//  UnsavedWork.swift
//  Role: which finished results of this window are not in the session file yet (#576), so that closing the window, opening another
//        file in it or quitting can ask first (#583). Only results that take a run to get back count, each up to hours of work on a
//        large scan: the detected disks, the strain, orientation and phase maps, the grain map and the parallax and ptychography
//        reconstructions. A preview or a map of a region is a trial and does not, nor does what one pass over the patterns gives again.
//
//  A result is unsaved from the moment its run lands until a save that carried it has been written. A result restored from the
//  session is saved by definition. Whether the result is still held is the window's to say (`AppState.unsavedResults`).
//

import Foundation
import Observation
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
#endif

@Observable
package final class UnsavedWork {

    package nonisolated init() {}

    package nonisolated enum Item: String, CaseIterable, Sendable {
        case disks, strain, orientation, phase, grains, parallax, ptychography

        /// Whether the session file keeps the result itself, to work with after a reopen. Of the others it holds a picture with its
        /// values, when one was saved to Results (#306), and no save settles them.
        package var isKept: Bool {
            switch self {
            case .disks, .strain, .orientation, .phase: true
            case .grains, .parallax, .ptychography: false
            }
        }

        package init(_ kind: StoredWorkingMap.Kind) {
            switch kind {
            case .strain: self = .strain
            case .orientation: self = .orientation
            case .phase: self = .phase
            }
        }

        /// The result in a sentence.
        package var name: String {
            switch self {
            case .disks: "the detected disks"
            case .strain: "the strain map"
            case .orientation: "the orientation map"
            case .phase: "the phase map"
            case .grains: "the grain map"
            case .parallax: "the parallax reconstruction"
            case .ptychography: "the ptychography reconstruction"
            }
        }
    }

    /// Set while an open that the person has already confirmed goes ahead, so that it is not asked about again.
    @ObservationIgnored package private(set) var isWaived = false

    /// The unsaved results a confirmed open was told it may lose; none when nothing was confirmed. An open in two steps keeps them with
    /// its sheet (`PendingLoad.answered`): one that lands later was not answered for (#606).
    package var waived: Stamp { isWaived ? stamp(for: Item.allCases) : .none }

    package func withoutAsking(_ action: () -> Void) {
        isWaived = true
        defer { isWaived = false }
        action()
    }

    /// What a save carries, taken when it starts: a run that lands while the file is written stays unsaved.
    package nonisolated struct Stamp: Equatable, Sendable {
        fileprivate let runs: [Item: Int]
        package static let none = Stamp(runs: [:])
    }

    /// The run each unsaved result came from, counted up per window.
    private var runs: [Item: Int] = [:]
    @ObservationIgnored private var count = 0

    package func isUnsaved(_ item: Item) -> Bool { runs[item] != nil }

    /// A run of this kind published its result, made from the disks of this revision (`ResultPresentation.braggVectorsRevision`).
    package func landed(_ item: Item, disks revision: Int? = nil) {
        count += 1
        runs[item] = count
        madeFrom[item] = revision
    }

    /// The result came back from the session file: saved, and made from the disks of this revision (nil: from others).
    package func restored(_ item: Item, disks revision: Int?) {
        runs[item] = nil
        madeFrom[item] = revision
    }

    /// The result was taken out of the session file. One that the window still holds is not saved any more.
    package func leftTheFile(_ kind: StoredWorkingMap.Kind, stillHeld: Bool) {
        notUsed[kind] = nil
        guard stillHeld else { return }
        count += 1
        runs[Item(kind)] = count
    }

    /// The other way round: a map the session file keeps and this window could not use, with the reason
    /// ("it was made from other disks than the ones here. Run it again").
    package private(set) var notUsed: [StoredWorkingMap.Kind: String] = [:]

    package func cannotUse(_ kind: StoredWorkingMap.Kind, because reason: String) { notUsed[kind] = reason }

    /// The disks each map was made from. The file keeps a stamp of them with the map, and a map that is older than the window's disks
    /// must not get theirs.
    @ObservationIgnored private var madeFrom: [Item: Int] = [:]

    package func isMade(_ item: Item, fromDisks revision: Int) -> Bool { madeFrom[item] == revision }

    /// Taken before a save, for the results it carries.
    package func stamp(for items: some Sequence<Item>) -> Stamp {
        Stamp(runs: runs.filter { Set(items).contains($0.key) })
    }

    /// The unsaved results of `items` that are not in `stamp`: they landed after it was taken.
    package func landed(since stamp: Stamp, among items: [Item]) -> [Item] {
        items.filter { runs[$0] != nil && runs[$0] != stamp.runs[$0] }
    }

    /// The save was written.
    package func saved(_ stamp: Stamp) {
        for (item, run) in stamp.runs where runs[item] == run { runs[item] = nil }
        for kind in notUsed.keys where stamp.runs[Item(kind)] != nil { notUsed[kind] = nil }   // the file has the newer one now
    }

    /// Another dataset, or the same one opened again.
    package func clear() {
        runs = [:]
        madeFrom = [:]
        notUsed = [:]
    }

    /// "the strain map and the phase map".
    package static func list(_ items: [Item]) -> String {
        SentenceList.and(items.map(\.name))
    }
}

/// "a, b, and c" for the app's English sentences, on a Mac of any language: `ListFormatter.localizedString` writes the "and" in the
/// Mac's own.
package nonisolated enum SentenceList {
    package static func and(_ parts: [String]) -> String {
        let formatter = ListFormatter()
        formatter.locale = Locale(identifier: "en_US")
        return formatter.string(from: parts) ?? parts.joined(separator: ", ")
    }
}
