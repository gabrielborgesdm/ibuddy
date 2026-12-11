internal import Foundation

/// The permanent identity of a tool: `<pluginId>.<toolName>`.
///
/// The name the model sees can change (it is qualified with the plugin id only when two enabled plugins
/// declare the same tool name), but a `ToolID` never does. Preferences such as "always allow", routing
/// history and logs are keyed by it.
public struct ToolID: Sendable, Hashable, Codable, CustomStringConvertible, Comparable {
    /// The id of the plugin that declares the tool.
    public let pluginID: String
    /// The tool's own name, unique within its plugin.
    public let toolName: String

    /// Creates the id of `toolName` in the plugin `pluginID`.
    public init(pluginID: String, toolName: String) {
        self.pluginID = pluginID
        self.toolName = toolName
    }

    /// Parses `<pluginId>.<toolName>`.
    ///
    /// The tool name is everything after the last dot.
    public init?(rawValue: String) {
        guard let dot = rawValue.lastIndex(of: "."), dot != rawValue.startIndex,
            rawValue.index(after: dot) != rawValue.endIndex
        else { return nil }
        self.init(
            pluginID: String(rawValue[..<dot]),
            toolName: String(rawValue[rawValue.index(after: dot)...]))
    }

    /// The `<pluginId>.<toolName>` form, stable across launches.
    public var rawValue: String { "\(pluginID).\(toolName)" }

    public var description: String { rawValue }

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let id = Self(rawValue: raw) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Invalid tool id '\(raw)'"))
        }
        self = id
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}
