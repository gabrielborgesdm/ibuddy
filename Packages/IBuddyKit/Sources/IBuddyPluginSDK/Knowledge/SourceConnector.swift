public import Foundation

/// Why a folder can't be connected.
public struct SourceConnectionError: Error, Sendable, Hashable {
    /// What to tell the user, such as "This folder isn't an Obsidian vault".
    public let message: String
    /// The things the user can choose between to go on, such as the vaults inside the folder they picked.
    ///
    /// When it isn't empty the screen shows a button for each, and a tap calls
    /// ``SourceConnector/choose(_:in:replacing:)``. The user doesn't pick a folder again.
    public let choices: [String]

    /// Creates an error.
    public init(message: String, choices: [String] = []) {
        self.message = message
        self.choices = choices
    }
}

/// How the Sources screen connects a plugin's source from a folder the user chooses.
public protocol SourceConnector: Sendable {
    /// The id of the plugin that owns the sources.
    var pluginID: String { get }
    /// The plugin's name as the Sources screen titles its section, such as "Obsidian".
    ///
    /// The default is the last part of ``pluginID``, capitalized.
    var displayName: String { get }
    /// The button's title, such as "Choose Vault Folder…".
    var title: String { get }
    /// A hint under the button when nothing is connected.
    var hint: String { get }
    /// Connects the folder and starts indexing it.
    ///
    /// - Returns: The id of the new source.
    /// - Throws: ``SourceConnectionError`` when the folder isn't one this plugin can use.
    func connect(folder: URL) async throws -> String
    /// Disconnects a source: its index is deleted and the folder is forgotten. The user's files are untouched.
    func disconnect(sourceID: String) async throws
    /// Chooses the folder again for a source whose access was lost.
    func reconnect(sourceID: String, folder: URL) async throws
    /// Connects one of the ``SourceConnectionError/choices`` of an error for `folder`, the folder the user already
    /// picked, so that its access is still held.
    ///
    /// - Parameters:
    ///   - choice: One of the error's choices.
    ///   - folder: The folder that was picked.
    ///   - sourceID: The source being chosen again, or `nil` for a new one.
    /// - Returns: The id of the source.
    /// - Throws: A ``SourceConnectionError`` when the choice can't be connected.
    func choose(_ choice: String, in folder: URL, replacing sourceID: String?) async throws -> String
    /// Registers again the sources that were connected before, at launch.
    ///
    /// The index is kept on disk, but a source is code, so the plugin registers each connected one again.
    ///
    /// - Returns: `false` when a source couldn't be registered, such as before the first unlock after a restart.
    ///   The app calls it again when protected data becomes available.
    @discardableResult
    func restore() async -> Bool
}

extension SourceConnector {
    /// The id's last part, capitalized.
    public var displayName: String {
        pluginID.split(separator: ".").last.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? pluginID
    }

    /// Nothing to choose from: a connector that returns ``SourceConnectionError/choices`` also implements this.
    public func choose(_: String, in _: URL, replacing _: String?) async throws -> String {
        throw SourceConnectionError(message: "This folder can't be connected. Choose it again.")
    }

    /// Nothing to register again.
    public func restore() async -> Bool { true }
}
