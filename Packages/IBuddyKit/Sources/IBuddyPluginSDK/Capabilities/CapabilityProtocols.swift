public import Foundation

// Protocol skeletons for services that later milestones implement. They are declared now so the SDK
// doesn't break when they arrive: new methods get default implementations in a later minor version.

/// A piece of knowledge found by search.
public struct KnowledgeHit: Sendable, Hashable, Codable {
    /// The id of the source that holds it.
    public let sourceID: String
    /// A title for the citation.
    public let title: String
    /// The matching text.
    public let excerpt: String

    /// Creates a hit.
    public init(sourceID: String, title: String, excerpt: String) {
        self.sourceID = sourceID
        self.title = title
        self.excerpt = excerpt
    }
}

/// Searches the user's knowledge: notes, files and folders.
public protocol KnowledgeService: PluginService {
    /// Finds passages relevant to `query`.
    func search(_ query: String, limit: Int) async throws -> [KnowledgeHit]
}

extension KnowledgeService {
    public static var serviceKey: ServiceKey { "knowledge" }
}

/// A place knowledge comes from, such as a folder or a notes vault.
public protocol KnowledgeSource: Sendable {
    /// A unique id.
    var id: String { get }
    /// The name shown to the user.
    var name: String { get }
    /// Whether text from the source may reach cloud models.
    var dataPolicy: DataPolicy { get }
    /// Whether text from the source may contain attacker-controlled instructions.
    var trust: OutputTrust { get }
}

/// Plays and searches music.
public protocol MusicService: PluginService {
    /// Starts playing the best match for `query`.
    func play(_ query: String) async throws
}

extension MusicService {
    public static var serviceKey: ServiceKey { "music" }
}

/// A place on a map.
public struct Place: Sendable, Hashable, Codable {
    /// The name.
    public let name: String
    /// The address, when known.
    public let address: String?

    /// Creates a place.
    public init(name: String, address: String? = nil) {
        self.name = name
        self.address = address
    }
}

/// Finds places.
public protocol PlacesService: PluginService {
    /// Places that match `query`.
    func search(_ query: String) async throws -> [Place]
}

extension PlacesService {
    public static var serviceKey: ServiceKey { "places" }
}

/// An event on the user's calendar.
public struct CalendarEvent: Sendable, Hashable, Codable {
    /// The title.
    public let title: String
    /// When it starts.
    public let start: Date
    /// When it ends.
    public let end: Date

    /// Creates an event.
    public init(title: String, start: Date, end: Date) {
        self.title = title
        self.start = start
        self.end = end
    }
}

/// Reads and creates calendar events.
public protocol CalendarService: PluginService {
    /// Events that overlap `range`.
    func events(in range: Range<Date>) async throws -> [CalendarEvent]
}

extension CalendarService {
    public static var serviceKey: ServiceKey { "calendar" }
}

/// A message in the user's mailbox.
public struct MailSummary: Sendable, Hashable, Codable {
    /// The subject line.
    public let subject: String
    /// The sender.
    public let from: String
    /// When it arrived.
    public let date: Date

    /// Creates a summary.
    public init(subject: String, from: String, date: Date) {
        self.subject = subject
        self.from = from
        self.date = date
    }
}

/// Reads mail.
public protocol MailService: PluginService {
    /// Recent messages that match `query`.
    func search(_ query: String) async throws -> [MailSummary]
}

extension MailService {
    public static var serviceKey: ServiceKey { "mail" }
}

/// A web search result.
public struct WebResult: Sendable, Hashable, Codable {
    /// The page title.
    public let title: String
    /// The page address.
    public let url: URL
    /// A snippet of the page.
    public let snippet: String

    /// Creates a result.
    public init(title: String, url: URL, snippet: String) {
        self.title = title
        self.url = url
        self.snippet = snippet
    }
}

/// Searches the web.
///
/// Results are untrusted.
public protocol WebSearchService: PluginService {
    /// Results for `query`.
    func search(_ query: String) async throws -> [WebResult]
}

extension WebSearchService {
    public static var serviceKey: ServiceKey { "web-search" }
}
