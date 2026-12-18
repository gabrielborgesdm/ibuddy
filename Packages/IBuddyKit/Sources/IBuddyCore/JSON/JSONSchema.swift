internal import Foundation

/// A description of the JSON a tool accepts, in the shape of a JSON Schema subset.
///
/// Providers translate it to their own tool-definition format. The agent uses ``validate(_:)`` to check
/// the arguments a model produced before a tool runs.
public indirect enum JSONSchema: Sendable, Hashable, Codable {
    case string(description: String? = nil, allowedValues: [String]? = nil)
    case number(description: String? = nil)
    case integer(description: String? = nil)
    case boolean(description: String? = nil)
    // swiftlint:disable prefer_self_in_static_references
    // Enum payloads can't be written with `Self`.
    case array(items: JSONSchema, description: String? = nil)
    case object(properties: [String: JSONSchema], required: [String] = [], description: String? = nil)
    // swiftlint:enable prefer_self_in_static_references

    private enum CodingKeys: String, CodingKey {
        case type, description, items, properties, required
        case allowedValues = "enum"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let description = try container.decodeIfPresent(String.self, forKey: .description)
        switch try container.decode(String.self, forKey: .type) {
        case "string":
            self = .string(
                description: description,
                allowedValues: try container.decodeIfPresent([String].self, forKey: .allowedValues))
        case "number": self = .number(description: description)
        case "integer": self = .integer(description: description)
        case "boolean": self = .boolean(description: description)
        case "array":
            self = .array(items: try container.decode(Self.self, forKey: .items), description: description)
        case "object":
            self = .object(
                properties: try container.decodeIfPresent([String: Self].self, forKey: .properties) ?? [:],
                required: try container.decodeIfPresent([String].self, forKey: .required) ?? [],
                description: description)
        case let other:
            throw DecodingError.dataCorruptedError(
                forKey: .type, in: container, debugDescription: "Unsupported schema type \(other)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .string(let description, let allowedValues):
            try container.encode("string", forKey: .type)
            try container.encodeIfPresent(description, forKey: .description)
            try container.encodeIfPresent(allowedValues, forKey: .allowedValues)
        case .number(let description):
            try container.encode("number", forKey: .type)
            try container.encodeIfPresent(description, forKey: .description)
        case .integer(let description):
            try container.encode("integer", forKey: .type)
            try container.encodeIfPresent(description, forKey: .description)
        case .boolean(let description):
            try container.encode("boolean", forKey: .type)
            try container.encodeIfPresent(description, forKey: .description)
        case .array(let items, let description):
            try container.encode("array", forKey: .type)
            try container.encode(items, forKey: .items)
            try container.encodeIfPresent(description, forKey: .description)
        case .object(let properties, let required, let description):
            try container.encode("object", forKey: .type)
            try container.encode(properties, forKey: .properties)
            if !required.isEmpty { try container.encode(required, forKey: .required) }
            try container.encodeIfPresent(description, forKey: .description)
        }
    }

    /// Checks `value` against the schema.
    ///
    /// Properties the schema doesn't mention are ignored.
    ///
    /// - Throws: ``JSONSchemaError`` describing the first mismatch, with the path where it was found.
    public func validate(_ value: JSONValue) throws {
        try validate(value, at: "")
    }

    private var typeName: String {
        switch self {
        case .string: "string"
        case .number: "number"
        case .integer: "integer"
        case .boolean: "bool"
        case .array: "array"
        case .object: "object"
        }
    }

    private func validate(_ value: JSONValue, at path: String) throws {
        switch self {
        case .string(_, let allowedValues): try validateString(value, allowedValues, at: path)
        case .number: try require(value.numberValue != nil, value, at: path)
        case .integer:
            try require(value.numberValue.map { $0.isFinite && $0 == $0.rounded() } ?? false, value, at: path)
        case .boolean: try require(value.boolValue != nil, value, at: path)
        case .array(let items, _): try validateArray(value, items: items, at: path)
        case .object(let properties, let required, _):
            guard let members = value.objectValue else { throw mismatch(value, at: path) }
            try Self.validate(members, against: properties, required: required, at: path)
        }
    }

    private func mismatch(_ value: JSONValue, at path: String) -> JSONSchemaError {
        .typeMismatch(path: path, expected: typeName, actual: value.kindName)
    }

    private func require(_ condition: Bool, _ value: JSONValue, at path: String) throws {
        if !condition { throw mismatch(value, at: path) }
    }

    private func validateString(_ value: JSONValue, _ allowedValues: [String]?, at path: String) throws {
        guard let text = value.stringValue else { throw mismatch(value, at: path) }
        if let allowedValues, !allowedValues.contains(text) {
            throw JSONSchemaError.unexpectedValue(path: path, value: text, allowed: allowedValues)
        }
    }

    private func validateArray(_ value: JSONValue, items: Self, at path: String) throws {
        guard let elements = value.arrayValue else { throw mismatch(value, at: path) }
        for (index, element) in elements.enumerated() {
            try items.validate(element, at: "\(path)[\(index)]")
        }
    }

    private static func validate(
        _ members: [String: JSONValue], against properties: [String: Self], required: [String], at path: String
    ) throws {
        for name in required where members[name] == nil {
            throw JSONSchemaError.missingRequired(path: path, name: name)
        }
        for name in properties.keys.sorted() {
            guard let member = members[name], let schema = properties[name] else { continue }
            try schema.validate(member, at: path.isEmpty ? name : "\(path).\(name)")
        }
    }
}

/// Why a value doesn't match a ``JSONSchema``.
public enum JSONSchemaError: Error, Sendable, Hashable, CustomStringConvertible {
    /// The value at `path` has the wrong JSON type.
    case typeMismatch(path: String, expected: String, actual: String)
    /// An object at `path` lacks a required property.
    case missingRequired(path: String, name: String)
    /// A string at `path` isn't one of the allowed values.
    case unexpectedValue(path: String, value: String, allowed: [String])

    public var description: String {
        func location(_ path: String) -> String { path.isEmpty ? "the arguments" : "'\(path)'" }
        switch self {
        case .typeMismatch(let path, let expected, let actual):
            return "\(location(path)) must be \(expected), but was \(actual)"
        case .missingRequired(let path, let name):
            return "\(location(path)) is missing the required property '\(name)'"
        case .unexpectedValue(let path, let value, let allowed):
            return "\(location(path)) must be one of \(allowed.joined(separator: ", ")), but was '\(value)'"
        }
    }
}
