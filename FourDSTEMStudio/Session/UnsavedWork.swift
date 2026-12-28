//
//  UnsavedWork.swift
//  Role: which finished results of this window are not in the session file yet (#576), so that closing the window, opening another
//        file in it or quitting can ask first. Only results that take a run to get back count: the detected disks and the strain,
//        orientation and phase maps. A preview or a map of a region is a trial and does not.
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

    package enum Item: String, CaseIterable, Sendable {
        case disks, strain, orientation, phase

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
            }
        }
    }

    /// Set while an open that the person has already confirmed goes ahead, so that it is not asked about again.
    @ObservationIgnored package private(set) var isWaived = false

    package func withoutAsking(_ action: () -> Void) {
        isWaived = true
        defer { isWaived = false }
        action()
    }

    /// What a save carries, taken when it starts: a run that lands while the file is written stays unsaved.
    package struct Stamp: Equatable, Sendable {
        fileprivate let runs: [Item: Int]
    }

    /// The run each unsaved result came from, counted up per window.
    private var runs: [Item: Int] = [:]
    @ObservationIgnored private var count = 0

    package func isUnsaved(_ item: Item) -> Bool { runs[item] != nil }

    /// A run of this kind published its result.
    package func landed(_ item: Item) {
        count += 1
        runs[item] = count
    }

    /// Taken before a save, for the results it carries.
    package func stamp(for items: some Sequence<Item>) -> Stamp {
        Stamp(runs: runs.filter { Set(items).contains($0.key) })
    }

    /// The save was written.
    package func saved(_ stamp: Stamp) {
        for (item, run) in stamp.runs where runs[item] == run { runs[item] = nil }
    }

    /// Another dataset, or the same one opened again.
    package func clear() { runs = [:] }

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
