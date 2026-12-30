import Foundation

/// Existing record keys remain canonical. Keep a single readable previous version.
/// An unreadable original stays untouched. New scores use a separate recovery slot.
enum LocalGameSave {
    struct Snapshot<Value> {
        let value: Value
        let notice: String?
    }

    static func read<Value: Codable>(_ fallback: @autoclosure () -> Value, key: String,
                                     defaults: UserDefaults?) -> Snapshot<Value> {
        guard let defaults else { return Snapshot(value: fallback(), notice: nil) }
        for slot in [key, key + ".recovery", key + ".previous"] {
            guard let bytes = defaults.data(forKey: slot),
                  let loaded = try? JSONDecoder().decode(Value.self, from: bytes) else { continue }
            return Snapshot(value: loaded, notice: slot == key ? nil : "已从本机备份恢复，原存档仍保留。")
        }
        let existing = [key, key + ".recovery", key + ".previous"].contains { defaults.object(forKey: $0) != nil }
        return Snapshot(value: fallback(), notice: existing ? "原存档暂时无法读取，已保留原件。新成绩将单独保存。" : nil)
    }

    @discardableResult
    static func write<Value: Codable>(_ value: Value, key: String, defaults: UserDefaults?) -> Bool {
        guard let defaults else { return true } // Deliberately isolated, in-memory demo.
        guard let bytes = try? JSONEncoder().encode(value),
              (try? JSONDecoder().decode(Value.self, from: bytes)) != nil else { return false }
        let original = defaults.data(forKey: key)
        let validOriginal = original.flatMap { try? JSONDecoder().decode(Value.self, from: $0) } != nil
        let needsRecovery = !validOriginal && (defaults.object(forKey: key) != nil || defaults.object(forKey: key + ".recovery") != nil)
        let slot = needsRecovery ? key + ".recovery" : key
        if let previous = defaults.data(forKey: slot) {
            guard (try? JSONDecoder().decode(Value.self, from: previous)) != nil else { return false }
            if previous == bytes { return true }
            defaults.set(previous, forKey: key + ".previous")
            guard defaults.data(forKey: key + ".previous") == previous else { return false }
        }
        defaults.set(bytes, forKey: slot)
        return defaults.data(forKey: slot) == bytes
    }
}
