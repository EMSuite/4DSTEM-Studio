//
//  MemoryDefaults.swift
//  Role: a settings store of its own for one test, held in memory. A named suite (`UserDefaults(suiteName:)`) leaves an empty .plist
//        in ~/Library/Preferences for every name a test ever used, also after `removePersistentDomain` (#580); this one writes
//        nothing. Each method the app and the door use is overridden, so nothing falls through to the person's settings.
//

import Foundation

nonisolated final class MemoryDefaults: UserDefaults {
    private var values: [String: Any]

    init(holding values: [String: Any] = [:]) {
        self.values = values
        super.init(suiteName: nil)!
    }

    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func data(forKey key: String) -> Data? { values[key] as? Data }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func integer(forKey key: String) -> Int { values[key] as? Int ?? 0 }
    override func double(forKey key: String) -> Double { values[key] as? Double ?? 0 }
    override func float(forKey key: String) -> Float { values[key] as? Float ?? 0 }
    override func url(forKey key: String) -> URL? { values[key] as? URL }
    override func array(forKey key: String) -> [Any]? { values[key] as? [Any] }
    override func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    override func dictionary(forKey key: String) -> [String: Any]? { values[key] as? [String: Any] }
    override func dictionaryRepresentation() -> [String: Any] { values }

    override func set(_ value: Any?, forKey key: String) {
        // The real store raises on a value no property list can hold.
        if let value { precondition(PropertyListSerialization.propertyList(value, isValidFor: .binary), "\(key): \(type(of: value))") }
        values[key] = value
    }

    override func set(_ url: URL?, forKey key: String) { values[key] = url }   // `set(nil, forKey:)` lands here
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func set(_ value: Int, forKey key: String) { values[key] = value }
    override func set(_ value: Double, forKey key: String) { values[key] = value }
    override func set(_ value: Float, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
    override func register(defaults: [String: Any]) { values.merge(defaults) { own, _ in own } }
}
