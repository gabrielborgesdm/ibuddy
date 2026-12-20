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

/// What a plugin declares about itself.
public struct PluginManifest: Sendable, Hashable {
    /// A unique id, lowercase with dots and hyphens, for example `ibuddy.reminders`.
    public let id: String
    /// The name shown in Settings, and the name of the plugin's opener for the assistant.
    ///
    /// At most ``maxNameLength`` characters, on one line, with no control or format character.
    public let name: String
    /// The plugin's own version.
    public let version: SemanticVersion
    /// The SDK version the plugin targets.
    public let sdkVersion: SemanticVersion
    /// One line that says what the plugin's data or actions are.
    ///
    /// Settings shows it, and it also tells the assistant when the plugin is needed: the assistant chooses
    /// plugins from these summaries, never from lists of words. Write what the plugin reads or does ("Read your
    /// calendar, and add, change and delete events, meetings and appointments."), not an instruction. It is the
    /// description of the plugin's opener, so it is at most ``maxSummaryLength`` characters, on one line, with
    /// no control or format character (Unicode categories Cc and Cf, so no bidirectional or zero-width
    /// characters).
    public let summary: String
    /// The Settings group.
    public let category: PluginCategory
    /// The system permissions its tools may need.
    public let permissions: [SystemPermission]
    /// The services it offers to other plugins.
    public let provides: [ServiceKey]
    /// The services it needs from other plugins.
    public let requires: [ServiceKey]
    /// Whether its data may be sent to cloud models.
    public let dataPolicy: DataPolicy

    /// The longest summary a manifest may have, in characters.
    ///
    /// The assistant reads every enabled plugin's summary to choose plugins, so a long one could do more than
    /// describe the plugin.
    public static let maxSummaryLength = 200

    /// The longest name a manifest may have, in characters.
    public static let maxNameLength = 40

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
        guard Self.isOneVisibleLine(name, upTo: Self.maxNameLength) else { throw ManifestError.invalidName(plugin: id) }
        guard !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ManifestError.emptyField(plugin: id, field: "summary")
        }
        guard Self.isOneVisibleLine(summary, upTo: Self.maxSummaryLength) else {
            throw ManifestError.invalidSummary(plugin: id)
        }
        if let own = Set(provides).intersection(requires).min(by: { $0.name < $1.name }) {
            throw ManifestError.requiresItsOwnService(plugin: id, service: own)
        }
    }

    /// Whether `text` is short, on one line, and has no control or format character.
    private static func isOneVisibleLine(_ text: String, upTo limit: Int) -> Bool {
        text.count <= limit
            && !text.unicodeScalars.contains {
                $0.properties.generalCategory == .control || $0.properties.generalCategory == .format
            }
            && !text.contains { $0.isNewline }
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
    /// The name is longer than ``PluginManifest/maxNameLength`` or holds a line break, control or format character.
    case invalidName(plugin: String)
    /// The summary is longer than ``PluginManifest/maxSummaryLength`` or holds a line break, control or format character.
    case invalidSummary(plugin: String)
    /// The plugin both provides and requires the same service.
    case requiresItsOwnService(plugin: String, service: ServiceKey)
}
