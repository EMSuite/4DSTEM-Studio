import Foundation

/// Immutable description of the scientific product presented by the viewer.
/// Pixel payload, coordinate domain, validity, units, provenance, and fit
/// evidence travel together so UI code never has to infer semantics from a
/// display title or array dimensions.
package enum ProductDomain: String, Codable, Sendable {
    case scan
    case detector
    case reconstruction
}

package enum ProductQuantitativeStatus: String, Codable, Sendable {
    case quantitative
    case relative
    case exploratory
    case categorical
}

/// A result's badge and, where it is not `quantitative`, why (#414, #539). The badge, its tooltip, the inspector, the exports and
/// the agent door all read this one verdict: the reasons travel in the product's provenance under `reasonKey`.
package nonisolated struct ProductQuantitativeVerdict: Sendable {
    package static let reasonKey = "quantitative_status_reason"
    /// Which rule gave a "quantitative", in a result's provenance (#570). Until 5.6.0 strain and DPC were quantitative by their kind
    /// alone, and a result saved then says nothing here, so a later version can tell the two apart.
    package static let ruleKey = "quantitative_status_rule"
    /// The calibration and what the app flagged about the run were looked at (#414, #539).
    package static let checkedRule = "calibration_checked"

    package let status: ProductQuantitativeStatus
    /// Short sentences, each naming what is in the way; empty when the status needs no explanation.
    package let reasons: [String]

    package init(status: ProductQuantitativeStatus, reasons: [String] = []) {
        self.status = status
        self.reasons = reasons
    }

    /// A result with physical values: quantitative only when nothing is in the way.
    package init(reasons: [String]) {
        self.init(status: reasons.isEmpty ? .quantitative : .exploratory, reasons: reasons)
    }

    /// A saved result's badge, and its provenance saying the same: as it was saved, except that a "quantitative" nobody checked is not
    /// repeated (#570). `verdict` stands in where the result says no status at all.
    package static func saved(_ provenance: [String: String],
                              otherwise verdict: ProductQuantitativeVerdict) -> (status: ProductQuantitativeStatus, provenance: [String: String]) {
        guard let recorded = provenance["quantitative_status"].flatMap(ProductQuantitativeStatus.init) else {
            return (verdict.status, provenance.merging(verdict.reasonProvenance) { own, _ in own })
        }
        guard recorded == .quantitative, provenance[ruleKey] == nil else { return (recorded, provenance) }
        let unchecked = ProductQuantitativeVerdict(status: .exploratory, reasons: [
            "An earlier version saved this result as quantitative without recording what it had checked. Run it again to have its "
                + "calibration checked."])
        var provenance = provenance.merging(unchecked.reasonProvenance) { _, new in new }
        provenance["quantitative_status"] = unchecked.status.rawValue
        if provenance["quantitative"] != nil { provenance["quantitative"] = "false" }   // an iDPC phase in rad says it a second time
        return (unchecked.status, provenance)
    }

    /// The provenance keys that carry the reasons; none when there are no reasons.
    package var reasonProvenance: [String: String] {
        reasons.isEmpty ? [:] : [Self.reasonKey: reasons.joined(separator: " ")]
    }

    /// The provenance key that says a "quantitative" was checked; none for any other status.
    package var ruleProvenance: [String: String] {
        status == .quantitative ? [Self.ruleKey: Self.checkedRule] : [:]
    }
}

package nonisolated struct ProductSampling: Equatable, Sendable {
    package let row: Double?
    package let column: Double?
    package let units: String?

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
    package nonisolated init(row: Double?, column: Double?, units: String?) {
        self.row = row
        self.column = column
        self.units = units
    }
}

package nonisolated enum ProductPayload {
    case scalar(FloatImage)
    case rgba(RGBAImage)

    package var dimensions: (width: Int, height: Int) {
        switch self {
        case .scalar(let image): (image.width, image.height)
        case .rgba(let image): (image.width, image.height)
        }
    }
}

package nonisolated struct ProductQualityField {
    package let name: String
    package let units: String
    package let image: FloatImage

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
    package nonisolated init(name: String, units: String, image: FloatImage) {
        self.name = name
        self.units = units
        self.image = image
    }
}

package nonisolated struct ProductOverlayDescriptor: Equatable, Sendable {
    package let kind: String
    package let provenance: String

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
    package nonisolated init(kind: String, provenance: String) {
        self.kind = kind
        self.provenance = provenance
    }
}

/// Where a product came from. Not persisted: a re-saved restored product is
/// a fresh write. Lets persistence tell a live result from one read back
/// without a parallel `restored*` field set (v2.5 step 3d).
package nonisolated enum ProductOrigin: Equatable, Sendable {
    case computed
    case restoredFromSidecar
}

package nonisolated struct DisplayedProduct {
    package let origin: ProductOrigin
    package let kind: String
    package let displayName: String
    package let payload: ProductPayload
    package let domain: ProductDomain
    package let validityMask: [Bool]
    package let qualityFields: [ProductQualityField]
    package let sampling: ProductSampling
    package let valueUnits: String
    package let quantitativeStatus: ProductQuantitativeStatus
    package let provenance: [String: String]
    package let overlays: [ProductOverlayDescriptor]

    /// The same product with these provenance keys added (a key already there
    /// is replaced). Nothing else about it changes — pixels, mask, quality
    /// fields and origin travel as they are.
    package func addingProvenance(_ extra: [String: String]) -> DisplayedProduct {
        DisplayedProduct(
            origin: origin, kind: kind, displayName: displayName, payload: payload,
            domain: domain, validityMask: validityMask, qualityFields: qualityFields,
            sampling: sampling, valueUnits: valueUnits, quantitativeStatus: quantitativeStatus,
            provenance: provenance.merging(extra) { _, new in new }, overlays: overlays)
    }

    package func removingProvenance(_ keys: [String]) -> DisplayedProduct {
        DisplayedProduct(
            origin: origin, kind: kind, displayName: displayName, payload: payload,
            domain: domain, validityMask: validityMask, qualityFields: qualityFields,
            sampling: sampling, valueUnits: valueUnits, quantitativeStatus: quantitativeStatus,
            provenance: provenance.filter { !keys.contains($0.key) }, overlays: overlays)
    }

    package var width: Int { payload.dimensions.width }
    package var height: Int { payload.dimensions.height }

    package init(
        origin: ProductOrigin = .computed,
        kind: String, displayName: String, payload: ProductPayload,
        domain: ProductDomain, validityMask: [Bool]? = nil,
        qualityFields: [ProductQualityField] = [], sampling: ProductSampling,
        valueUnits: String, quantitativeStatus: ProductQuantitativeStatus,
        provenance: [String: String] = [:], overlays: [ProductOverlayDescriptor] = []
    ) {
        self.origin = origin
        self.kind = kind
        self.displayName = displayName
        self.payload = payload
        self.domain = domain
        let count = payload.dimensions.width * payload.dimensions.height
        if let validityMask, validityMask.count == count {
            self.validityMask = validityMask
        } else if case .scalar(let image) = payload {
            self.validityMask = image.pixels.map(\.isFinite)
        } else {
            self.validityMask = [Bool](repeating: true, count: count)
        }
        self.qualityFields = qualityFields.filter {
            $0.image.width == payload.dimensions.width
                && $0.image.height == payload.dimensions.height
        }
        self.sampling = sampling
        self.valueUnits = valueUnits
        self.quantitativeStatus = quantitativeStatus
        var recorded = provenance
        recorded["display_domain"] = domain.rawValue
        recorded["quantitative_status"] = quantitativeStatus.rawValue
        self.provenance = recorded
        self.overlays = overlays
    }

    package func sample(x: Int, y: Int) -> ProductSample? {
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        let index = y * width + x
        guard validityMask[index] else {
            return ProductSample(x: x, y: y, value: nil, units: valueUnits, quality: [:])
        }
        var quality: [String: Float] = [:]
        for field in qualityFields {
            let value = field.image.pixels[index]
            if value.isFinite { quality[field.name] = value }
        }
        let value: Float?
        switch payload {
        case .scalar(let image):
            let candidate = image.pixels[index]
            value = candidate.isFinite ? candidate : nil
        case .rgba:
            value = nil
        }
        return ProductSample(x: x, y: y, value: value, units: valueUnits, quality: quality)
    }
}

package struct ProductSample: Equatable {
    package let x: Int
    package let y: Int
    package let value: Float?
    package let units: String
    package let quality: [String: Float]

    /// Four significant digits. A raw `Float` prints seven or more, which
    /// beside an "Exploratory" badge claims a precision the number does not
    /// have (UI review 2026-09-04, finding e). Four is what the display range
    /// and the inspector's own rows print.
    package var accessibilityText: String {
        guard let value else { return "X \(x), Y \(y): no data" }
        return "X \(x), Y \(y): \(String(format: "%.4g", value)) \(units)"
    }

    // Explicit so the memberwise initializer is `package` (synthesized ones are internal). // v2.5 step 2b
    package nonisolated init(x: Int, y: Int, value: Float?, units: String, quality: [String: Float]) {
        self.x = x
        self.y = y
        self.value = value
        self.units = units
        self.quality = quality
    }
}

package enum ProductComparison {
    package enum Compatibility: Equatable {
        case compatible
        case incompatible(String)
    }

    package static func compatibility(_ lhs: DisplayedProduct, _ rhs: DisplayedProduct)
        -> Compatibility {
        guard case .scalar = lhs.payload, case .scalar = rhs.payload else {
            return .incompatible("Difference requires two scalar products.")
        }
        guard lhs.width == rhs.width, lhs.height == rhs.height else {
            return .incompatible("Pixel dimensions differ.")
        }
        guard lhs.domain == rhs.domain else {
            return .incompatible("Coordinate domains differ.")
        }
        guard lhs.valueUnits == rhs.valueUnits else {
            return .incompatible("Value units differ.")
        }
        guard lhs.sampling == rhs.sampling else {
            return .incompatible("Axis sampling differs.")
        }
        guard lhs.quantitativeStatus == rhs.quantitativeStatus else {
            return .incompatible("Quantitative status differs.")
        }
        return .compatible
    }

    package static func difference(_ lhs: DisplayedProduct, _ rhs: DisplayedProduct)
        -> DisplayedProduct? {
        guard compatibility(lhs, rhs) == .compatible,
              case .scalar(let a) = lhs.payload,
              case .scalar(let b) = rhs.payload else { return nil }
        var pixels = [Float](repeating: .nan, count: a.pixels.count)
        var valid = [Bool](repeating: false, count: pixels.count)
        for index in pixels.indices where lhs.validityMask[index] && rhs.validityMask[index] {
            let av = a.pixels[index], bv = b.pixels[index]
            guard av.isFinite, bv.isFinite else { continue }
            pixels[index] = av - bv
            valid[index] = true
        }
        return DisplayedProduct(
            kind: "difference", displayName: "\(lhs.displayName) − \(rhs.displayName)",
            payload: .scalar(FloatImage(width: a.width, height: a.height, pixels: pixels)),
            domain: lhs.domain, validityMask: valid, sampling: lhs.sampling,
            valueUnits: lhs.valueUnits, quantitativeStatus: lhs.quantitativeStatus,
            provenance: ["left_kind": lhs.kind, "right_kind": rhs.kind]
        )
    }

    package static func provenanceDifferences(_ lhs: DisplayedProduct, _ rhs: DisplayedProduct)
        -> [(key: String, left: String?, right: String?)] {
        // The rule behind the badge is no difference in how the two were made.
        Set(lhs.provenance.keys).union(rhs.provenance.keys).subtracting([ProductQuantitativeVerdict.ruleKey]).sorted().compactMap { key in
            let left = lhs.provenance[key], right = rhs.provenance[key]
            return left == right ? nil : (key, left, right)
        }
    }
}
