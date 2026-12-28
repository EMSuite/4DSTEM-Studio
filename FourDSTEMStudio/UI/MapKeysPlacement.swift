//
//  MapKeysPlacement.swift
//  Role: where a map's colour bar and keys stand: beside the picture, under it, or over its lower right corner. The data is not covered while
//        the pane has a free strip that holds them. Pure geometry, so a test holds it.
//

import CoreGraphics

nonisolated struct MapKeysPlacement: Equatable {
    enum Place: Equatable { case beside, under, over }

    private static let gap: CGFloat = 10
    /// ShellControls' `PaneFooter` stands this far inside the picture's edges.
    private static let footerInset: CGFloat = 8

    let place: Place
    /// How far the picture moves from the pane's middle to make room.
    let picture: CGSize
    /// How far the keys stand from the picture's lower right corner, inside which they lie when they are over it.
    let keys: CGSize
    /// The same from the footer's lower right corner, where the keys are built.
    var fromFooter: CGSize {
        place == .over ? .zero : CGSize(width: keys.width + Self.footerInset, height: keys.height + Self.footerInset)
    }

    init(pane: CGSize, picture box: CGSize, keys size: CGSize) {
        let free = CGSize(width: pane.width - box.width, height: pane.height - box.height)
        let need = CGSize(width: size.width + Self.gap, height: size.height + Self.gap)
        if size.width <= 0 || size.height <= 0 {
            (place, picture, keys) = (.over, .zero, .zero)
        } else if need.width <= free.width, size.height <= pane.height {
            // The picture stays in the middle while one of the two strips beside it holds the keys.
            (place, picture, keys) = (.beside, CGSize(width: -max(0, need.width - free.width / 2), height: 0), CGSize(width: need.width, height: 0))
        } else if need.height <= free.height, size.width <= pane.width {
            (place, picture, keys) = (.under, CGSize(width: 0, height: -max(0, need.height - free.height / 2)), CGSize(width: 0, height: need.height))
        } else {
            (place, picture, keys) = (.over, .zero, .zero)
        }
    }
}

/// The room the keys are given. It only grows while the same result is on screen: the numbers on its bar change at every step of a dragged
/// contrast handle or detector, and the map must not move with them.
nonisolated struct MapKeysRoom: Equatable {
    nonisolated struct Reading: Equatable {
        /// What the keys belong to; another one starts afresh.
        let subject: String
        let size: CGSize
    }

    private(set) var size = CGSize.zero
    private var subject: String?

    mutating func take(_ reading: Reading) {
        let kept = reading.subject == subject ? size : .zero
        size = CGSize(width: max(kept.width, reading.size.width), height: max(kept.height, reading.size.height))
        subject = reading.subject
    }
}
