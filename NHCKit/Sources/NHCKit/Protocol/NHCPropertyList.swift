import Foundation

/// The Hobby API encodes property collections as an *array of single-key objects*,
/// e.g. `[{"Brightness": "100"}, {"Status": "On"}]`, preserving order and allowing
/// heterogeneous values. This wrapper flattens that shape into an ordered
/// key/value list with dictionary-style access.
public struct NHCPropertyList: Equatable, Sendable {
    public private(set) var entries: [(key: String, value: String)]

    public init(_ entries: [(key: String, value: String)] = []) {
        self.entries = entries
    }

    public init(_ pairs: KeyValuePairs<String, String>) {
        self.entries = pairs.map { ($0.key, $0.value) }
    }

    public subscript(key: String) -> String? {
        get { entries.first(where: { $0.key == key })?.value }
        set {
            if let newValue {
                if let idx = entries.firstIndex(where: { $0.key == key }) {
                    entries[idx].value = newValue
                } else {
                    entries.append((key, newValue))
                }
            } else {
                entries.removeAll { $0.key == key }
            }
        }
    }

    public var isEmpty: Bool { entries.isEmpty }

    public static func == (lhs: NHCPropertyList, rhs: NHCPropertyList) -> Bool {
        lhs.entries.count == rhs.entries.count
            && zip(lhs.entries, rhs.entries).allSatisfy { $0.key == $1.key && $0.value == $1.value }
    }
}

extension NHCPropertyList: Codable {
    private struct DynamicKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var entries: [(String, String)] = []
        while !container.isAtEnd {
            let keyed = try container.nestedContainer(keyedBy: DynamicKey.self)
            for key in keyed.allKeys {
                // Values are documented as strings; tolerate numbers/bools defensively.
                if let s = try? keyed.decode(String.self, forKey: key) {
                    entries.append((key.stringValue, s))
                } else if let d = try? keyed.decode(Double.self, forKey: key) {
                    entries.append((key.stringValue, d.truncatingRemainder(dividingBy: 1) == 0
                        ? String(Int(d)) : String(d)))
                } else if let b = try? keyed.decode(Bool.self, forKey: key) {
                    entries.append((key.stringValue, b ? "True" : "False"))
                }
                // Non-scalar values (e.g. PropertyDefinitions blobs) are skipped here;
                // they are decoded separately where needed.
            }
        }
        self.entries = entries
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()
        for entry in entries {
            var keyed = container.nestedContainer(keyedBy: DynamicKey.self)
            try keyed.encode(entry.value, forKey: DynamicKey(stringValue: entry.key))
        }
    }
}
