//
//  UnsavedWork.swift
//  Role: Which results of this window took a run to get and go when another dataset takes its place, so that opening one, closing
//        the window or quitting can ask first (#583). They are the detected disks, the strain, orientation and phase maps and the
//        parallax and ptychography reconstructions, each up to hours of work on a large scan. A preview or a map of a region is a
//        trial and does not count, nor does what one pass over the patterns gives again (virtual images, DPC, groups).
//
//  Whether the result is still held is the window's to say (`AppState.unsavedResults`). A saved session gives the disks back, so a
//  save settles them. It keeps a picture of a map with its values, not the map the analyses work on, so no save settles a map.
//

import Foundation

final class UnsavedWork {
    enum Item: String, CaseIterable {
        case disks, strain, orientation, phase, parallax, ptychography

        /// The result in a sentence.
        var name: String {
            switch self {
            case .disks: "the detected disks"
            case .strain: "the strain map"
            case .orientation: "the orientation map"
            case .phase: "the phase map"
            case .parallax: "the parallax reconstruction"
            case .ptychography: "the ptychography reconstruction"
            }
        }
    }

    private var items: Set<Item> = []

    /// What the person agreed to lose when they went on to Open with Options. It stands until Load, which asks only about what came
    /// since (#606).
    private(set) var givenUp: Set<Item> = []

    /// Set while an open that the person has already confirmed goes ahead, so that it is not asked about again.
    private(set) var isWaived = false

    func isUnsaved(_ item: Item) -> Bool { items.contains(item) }

    /// A run of this kind published its result.
    func landed(_ item: Item) { items.insert(item); givenUp.remove(item) }

    func giveUp(_ agreed: [Item]) { givenUp = Set(agreed) }

    /// The session file now gives this result back.
    func saved(_ item: Item) { items.remove(item) }

    /// Another dataset, or the same one opened again.
    func clear() { items = []; givenUp = [] }

    func withoutAsking(_ action: () -> Void) {
        isWaived = true
        defer { isWaived = false }
        action()
    }

    /// "the strain map and the phase map", in the app's language whatever the Mac's is.
    static func list(_ items: [Item]) -> String {
        let formatter = ListFormatter()
        formatter.locale = Locale(identifier: "en_US")
        return formatter.string(from: items.map(\.name)) ?? ""
    }
}
