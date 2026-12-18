internal import Foundation

/// A system permission a plugin may need.
///
/// Plugins request them lazily, when a tool first needs one.
public enum SystemPermission: String, Sendable, Hashable, Codable, CaseIterable {
    case reminders, calendar, calendarWriteOnly, location, contacts, photos, camera, microphone, speech, music
    case localNetwork

    /// The name the user knows the permission by.
    public var displayName: String {
        switch self {
        case .reminders: "Reminders"
        case .calendar, .calendarWriteOnly: "Calendar"
        case .location: "Location"
        case .contacts: "Contacts"
        case .photos: "Photos"
        case .camera: "Camera"
        case .microphone: "Microphone"
        case .speech: "Speech Recognition"
        case .music: "Music"
        case .localNetwork: "Local Network"
        }
    }
}

/// The name of a service one plugin provides and another requires.
public struct ServiceKey: Sendable, Hashable, Codable, ExpressibleByStringLiteral, CustomStringConvertible {
    /// The service name, for example `knowledge`.
    public let name: String

    /// Creates a key from a name.
    public init(_ name: String) { self.name = name }

    public init(stringLiteral value: String) { self.name = value }

    public var description: String { name }
}

/// How a plugin is grouped in Settings.
public enum PluginCategory: String, Sendable, Hashable, Codable, CaseIterable {
    case productivity, knowledge, media, places, communication, developer, other
}

/// Words and phrases that tell the router when a plugin's tools are relevant.
public struct RoutingHints: Sendable, Hashable, Codable {
    /// Single words, matched after lowercasing and folding diacritics.
    public var keywords: [String]
    /// Example requests the plugin handles.
    public var examplePhrases: [String]

    /// Creates routing hints.
    public init(keywords: [String] = [], examplePhrases: [String] = []) {
        self.keywords = keywords
        self.examplePhrases = examplePhrases
    }
}

/// What a plugin declares about itself.
public struct PluginManifest: Sendable, Hashable {
    /// A unique id, lowercase with dots and hyphens, for example `ibuddy.reminders`.
    public let id: String
    /// The name shown in Settings.
    public let name: String
    /// The plugin's own version.
    public let version: SemanticVersion
    /// The SDK version the plugin targets.
    public let sdkVersion: SemanticVersion
    /// One sentence shown in Settings.
    public let summary: String
    /// The Settings group.
    public let category: PluginCategory
    /// What the router matches requests against.
    public let routingHints: RoutingHints
    /// The system permissions its tools may need.
    public let permissions: [SystemPermission]
    /// The services it offers to other plugins.
    public let provides: [ServiceKey]
    /// The services it needs from other plugins.
    public let requires: [ServiceKey]
    /// Whether its data may be sent to cloud models.
    public let dataPolicy: DataPolicy

    /// Creates a manifest.
    ///
    /// Call ``validate()`` before trusting one that came from a plugin.
    public init(
        id: String,
        name: String,
        version: SemanticVersion,
        sdkVersion: SemanticVersion = .sdk,
        summary: String,
        category: PluginCategory = .other,
        routingHints: RoutingHints = RoutingHints(),
        permissions: [SystemPermission] = [],
        provides: [ServiceKey] = [],
        requires: [ServiceKey] = [],
        dataPolicy: DataPolicy = .unrestricted
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.sdkVersion = sdkVersion
        self.summary = summary
        self.category = category
        self.routingHints = routingHints
        self.permissions = permissions
        self.provides = provides
        self.requires = requires
        self.dataPolicy = dataPolicy
    }

    /// Checks that the manifest is well formed.
    ///
    /// - Throws: ``ManifestError`` for the first problem found.
    public func validate() throws {
        guard Self.isValidID(id) else { throw ManifestError.invalidID(id) }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ManifestError.emptyField(plugin: id, field: "name")
        }
        guard !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ManifestError.emptyField(plugin: id, field: "summary")
        }
        if let own = Set(provides).intersection(requires).min(by: { $0.name < $1.name }) {
            throw ManifestError.requiresItsOwnService(plugin: id, service: own)
        }
    }

    private static func isValidID(_ id: String) -> Bool {
        guard let first = id.first, let last = id.last, first.isLetter, last != ".", last != "-" else {
            return false
        }
        return id.allSatisfy { ($0.isASCII && ($0.isLowercase || $0.isNumber)) || $0 == "." || $0 == "-" }
            && !id.contains("..")
    }
}

/// Why a manifest is invalid.
public enum ManifestError: Error, Sendable, Hashable {
    /// The id is empty or not lowercase-with-dots-and-hyphens.
    case invalidID(String)
    /// A required text field is empty.
    case emptyField(plugin: String, field: String)
    /// The plugin both provides and requires the same service.
    case requiresItsOwnService(plugin: String, service: ServiceKey)
}
