import Foundation
import IBuddyTestSupport
import Testing

@testable import IBuddyCore

@Suite("JSONValue")
struct JSONValueTests {
    @Test("every case survives a Codable round trip")
    func roundTrip() throws {
        let value: JSONValue = .object([
            "title": .string("Buy milk"),
            "priority": .number(2),
            "done": .bool(false),
            "due": .null,
            "tags": .array([.string("home"), .number(1.5)]),
            "nested": .object(["a": .array([])]),
        ])
        let data = try JSONEncoder().encode(value)
        let decoded = try JSONDecoder().decode(JSONValue.self, from: data)
        #expect(decoded == value)
    }

    @Test("encodes to plain JSON, not a tagged enum")
    func plainJSON() throws {
        let data = try JSONEncoder().encode(JSONValue.object(["a": .number(1)]))
        #expect(try #require(String(bytes: data, encoding: .utf8)) == #"{"a":1}"#)
    }

    @Test("decodes JSON text")
    func decodesText() throws {
        let json = #"{"list":["x",true,null,2.5]}"#
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        #expect(value == .object(["list": .array([.string("x"), .bool(true), .null, .number(2.5)])]))
    }
}

@Suite("JSONSchema")
struct JSONSchemaTests {
    private let reminder = JSONSchema.object(
        properties: [
            "title": .string(description: "What to remember"),
            "priority": .integer(),
            "flagged": .boolean(),
            "list": .string(allowedValues: ["Inbox", "Groceries"]),
            "tags": .array(items: .string()),
            "score": .number(),
        ],
        required: ["title"]
    )

    @Test("accepts a value that matches")
    func accepts() throws {
        try reminder.validate(
            .object([
                "title": .string("Buy milk"), "priority": .number(1), "flagged": .bool(true),
                "list": .string("Groceries"), "tags": .array([.string("a")]), "score": .number(0.5),
            ]))
    }

    @Test("rejects a type mismatch and names the path")
    func typeMismatch() {
        #expect(throws: JSONSchemaError.typeMismatch(path: "title", expected: "string", actual: "number")) {
            try reminder.validate(.object(["title": .number(3)]))
        }
    }

    @Test("rejects a missing required field")
    func missingRequired() {
        #expect(throws: JSONSchemaError.missingRequired(path: "", name: "title")) {
            try reminder.validate(.object(["priority": .number(1)]))
        }
    }

    @Test("rejects an unexpected enum value")
    func unexpectedEnumValue() {
        #expect(
            throws: JSONSchemaError.unexpectedValue(path: "list", value: "Work", allowed: ["Inbox", "Groceries"])
        ) {
            try reminder.validate(.object(["title": .string("x"), "list": .string("Work")]))
        }
    }

    @Test("rejects a fractional number where an integer is required")
    func integerRequired() {
        #expect(throws: JSONSchemaError.typeMismatch(path: "priority", expected: "integer", actual: "number")) {
            try reminder.validate(.object(["title": .string("x"), "priority": .number(1.5)]))
        }
    }

    @Test("reports the path of a bad array element")
    func arrayElementPath() {
        #expect(throws: JSONSchemaError.typeMismatch(path: "tags[1]", expected: "string", actual: "bool")) {
            try reminder.validate(.object(["title": .string("x"), "tags": .array([.string("a"), .bool(true)])]))
        }
    }

    @Test("ignores properties the schema doesn't mention")
    func extraPropertiesAreIgnored() throws {
        try reminder.validate(.object(["title": .string("x"), "other": .null]))
    }

    @Test("encodes as standard JSON Schema")
    func encodesAsJSONSchema() throws {
        let schema = JSONSchema.object(
            properties: ["list": .string(allowedValues: ["a", "b"])], required: ["list"], description: "Args")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(schema)
        let json = try #require(String(bytes: data, encoding: .utf8))
        #expect(
            json
                == #"{"description":"Args","properties":{"list":{"enum":["a","b"],"type":"string"}},"required":["list"],"type":"object"}"#
        )
        let decoded = try JSONDecoder().decode(JSONSchema.self, from: Data(json.utf8))
        #expect(decoded == schema)
    }
}

@Suite("JSONValue accessors")
struct JSONValueAccessorTests {
    @Test("typed accessors return the payload for their case and nil otherwise")
    func accessors() {
        #expect(JSONValue.string("a").stringValue == "a")
        #expect(JSONValue.number(2).numberValue == 2)
        #expect(JSONValue.bool(true).boolValue == true)
        #expect(JSONValue.array([.null]).arrayValue == [.null])
        #expect(JSONValue.object(["k": .null]).objectValue == ["k": .null])
        #expect(JSONValue.null.stringValue == nil)
        #expect(JSONValue.string("a").numberValue == nil)
        #expect(JSONValue.string("a").boolValue == nil)
        #expect(JSONValue.string("a").arrayValue == nil)
        #expect(JSONValue.string("a").objectValue == nil)
    }

    @Test("subscript reads object members")
    func subscriptReads() {
        let value = JSONValue.object(["a": .number(1)])
        #expect(value["a"] == .number(1))
        #expect(value["b"] == nil)
        #expect(JSONValue.null["a"] == nil)
    }

    @Test("validation errors describe the problem for the model")
    func errorDescriptions() {
        #expect(
            JSONSchemaError.typeMismatch(path: "", expected: "object", actual: "string").description
                == "the arguments must be object, but was string")
        #expect(
            JSONSchemaError.missingRequired(path: "a", name: "b").description
                == "'a' is missing the required property 'b'")
        #expect(
            JSONSchemaError.unexpectedValue(path: "x", value: "z", allowed: ["a", "b"]).description
                == "'x' must be one of a, b, but was 'z'")
    }

    @Test("decoding an unsupported schema type fails")
    func unsupportedSchemaType() {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(JSONSchema.self, from: Data(#"{"type":"null"}"#.utf8))
        }
    }

    @Test("every schema kind round-trips")
    func schemaRoundTrip() throws {
        let schema = JSONSchema.object(
            properties: [
                "a": .number(description: "n"), "b": .integer(), "c": .boolean(description: "c"),
                "d": .array(items: .string(), description: "d"),
            ], required: ["a"])
        let data = try JSONEncoder().encode(schema)
        #expect(try JSONDecoder().decode(JSONSchema.self, from: data) == schema)
    }
}
