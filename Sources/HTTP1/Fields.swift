import Foundation

/// A single header field: name and value, preserving order and duplicates.
public struct Field: Equatable {
    public let name: String
    public let value: String
    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

/// An ordered collection of header fields that preserves duplicates and order.
/// Combines list-valued fields (e.g. `Accept`) on request as RFC 9110 §5.3
/// requires: repeated fields are joined with commas.
public struct Fields: Equatable {
    private var storage: [Field] = []

    public init() {}

    /// All fields in order, including duplicates.
    public var all: [Field] { storage }

    /// The number of fields.
    public var count: Int { storage.count }

    /// Append a field.
    public mutating func append(name: String, value: String) {
        storage.append(Field(name: name, value: value))
    }

    /// The first value for a field name (case-insensitive), or nil.
    public func first(_ name: String) -> String? {
        let lower = name.lowercased()
        return storage.first { $0.name.lowercased() == lower }?.value
    }

    /// All values for a field name (case-insensitive), in order.
    public func all(_ name: String) -> [String] {
        let lower = name.lowercased()
        return storage.filter { $0.name.lowercased() == lower }.map { $0.value }
    }

    /// The combined value for a list-valued field: all values joined with
    /// commas, per RFC 9110 §5.3. Returns nil if the field is absent.
    public func combined(_ name: String) -> String? {
        let vals = all(name)
        guard !vals.isEmpty else { return nil }
        return vals.joined(separator: ",")
    }

    /// Whether a field name is present (case-insensitive).
    public func contains(_ name: String) -> Bool {
        let lower = name.lowercased()
        return storage.contains { $0.name.lowercased() == lower }
    }
}
