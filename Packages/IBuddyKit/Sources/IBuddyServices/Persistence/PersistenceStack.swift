public import Foundation
public import SwiftData
internal import Synchronization

/// The SwiftData container and the stores built on it.
public struct PersistenceStack: Sendable {
    let container: ModelContainer
    /// Reads and creates projects.
    public let projects: ProjectStore
    /// Reads and writes conversations and their messages.
    public let conversations: ConversationStore
    /// Keeps the files of attachments, or `nil` when the stack has none.
    public let attachments: (any AttachmentStore)?

    /// Makes container creation one at a time.
    ///
    /// Core Data crashes (inside `_generateTriggerSQL`) when two containers for the same schema are created at
    /// the same moment. It guards no data.
    private static let creation = Mutex<Void>(())

    /// Opens the store at `storeURL`, or an in-memory store when it's `nil`, and makes sure "General" exists.
    ///
    /// - Parameters:
    ///   - storeURL: Where the store lives, or `nil` for one in memory.
    ///   - attachments: Keeps the files of attachments, so deleting a conversation also deletes its files. `nil`
    ///     for a stack without attachments.
    /// - Throws: An error when the store's folder can't be created or the store can't be opened or migrated.
    public init(storeURL: URL?, attachments: (any AttachmentStore)? = nil) throws {
        let schema = Schema(versionedSchema: IBuddySchemaV4.self)
        let configuration: ModelConfiguration
        if let storeURL {
            try FileManager.default.createDirectory(
                at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            configuration = ModelConfiguration(schema: schema, url: storeURL)
        } else {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        }
        let container = try Self.creation.withLock { _ in
            let container = try ModelContainer(
                for: schema, migrationPlan: IBuddyMigrationPlan.self, configurations: configuration)
            try Self.seedGeneralProject(in: ModelContext(container))
            return container
        }
        self.container = container
        self.projects = ProjectStore(modelContainer: container)
        self.attachments = attachments
        self.conversations = ConversationStore(modelContainer: container, attachmentStore: attachments)
    }

    /// Deletes attachment files that no saved message references, and folders of conversations that are gone.
    ///
    /// Run it once at launch, before any draft exists.
    public func sweepAttachments() async throws {
        guard let attachments else { return }
        try await attachments.sweep(keeping: try await conversations.attachmentReferences())
    }

    /// The store inside an app group container, shared by the app and its extensions.
    public static func appGroup(identifier: String, fileManager: FileManager = .default) throws -> Self {
        guard let container = fileManager.containerURL(forSecurityApplicationGroupIdentifier: identifier) else {
            throw StoreError.appGroupUnavailable(identifier)
        }
        return try Self(
            storeURL: container.appending(path: "Library/Application Support/IBuddy.store"),
            attachments: FileAttachmentStore(
                directory: container.appending(path: "Library/Application Support/Attachments")))
    }

    private static func seedGeneralProject(in context: ModelContext) throws {
        let generalID = Project.generalID
        let existing = try context.fetchCount(
            FetchDescriptor<ProjectRecord>(predicate: #Predicate { $0.id == generalID }))
        guard existing == 0 else { return }
        context.insert(ProjectRecord(id: generalID, name: Project.generalName, createdAt: Date()))
        try context.save()
    }
}
