public import Foundation
public import IBuddyCore

/// Keeps attachments as files under a directory, each conversation in its own folder.
///
/// Files are written with complete file protection, so they can't be read while the device is locked. A turn
/// reads its files once, at its start, in the foreground (see the design of `rework-chat-experience`).
public struct FileAttachmentStore: AttachmentStore {
    private let directory: URL

    /// Creates a store under `directory`, which is created when the first file is written.
    public init(directory: URL) {
        self.directory = directory
    }

    /// The store inside the app group container, at `Library/Application Support/Attachments`.
    public static func appGroup(identifier: String, fileManager: FileManager = .default) throws -> Self {
        guard let container = fileManager.containerURL(forSecurityApplicationGroupIdentifier: identifier) else {
            throw StoreError.appGroupUnavailable(identifier)
        }
        return Self(directory: container.appending(path: "Library/Application Support/Attachments"))
    }

    public func save(_ prepared: PreparedAttachment, in conversationID: UUID) async throws -> InputAttachment {
        let folder = directory.appending(path: conversationID.uuidString)
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "\(prepared.id.uuidString).\(prepared.fileExtension)"
        try prepared.data.write(to: folder.appending(path: name), options: [.atomic, .completeFileProtection])
        var textPath: String?
        if let text = prepared.extractedText {
            let textName = "\(prepared.id.uuidString).txt"
            try Data(text.utf8).write(
                to: folder.appending(path: textName), options: [.atomic, .completeFileProtection])
            textPath = "\(conversationID.uuidString)/\(textName)"
        }
        var original: AttachmentOriginal?
        if let bytes = prepared.original {
            // The original keeps its own extension, so the file can be told apart from the copy sent to models.
            let ext = URL(fileURLWithPath: prepared.filename).pathExtension
            let originalName = "\(prepared.id.uuidString).orig.\(ext.isEmpty ? "bin" : ext)"
            try bytes.write(to: folder.appending(path: originalName), options: [.atomic, .completeFileProtection])
            original = AttachmentOriginal(
                path: "\(conversationID.uuidString)/\(originalName)", byteCount: bytes.count,
                hasLocation: prepared.originalHasLocation)
        }
        return InputAttachment(
            id: prepared.id, filename: prepared.filename, typeIdentifier: prepared.typeIdentifier, kind: prepared.kind,
            storagePath: "\(conversationID.uuidString)/\(name)", byteCount: prepared.data.count,
            extractedTextPath: textPath, extraction: prepared.extraction, original: original)
    }

    public func data(for attachment: InputAttachment) async throws -> Data {
        try read(attachment.storagePath)
    }

    public func originalData(for attachment: InputAttachment) async throws -> Data {
        try read(attachment.original?.path ?? attachment.storagePath)
    }

    public func originalHead(for attachment: InputAttachment, length: Int) async throws -> Data {
        let path = attachment.original?.path ?? attachment.storagePath
        guard !path.split(separator: "/").contains("..") else { throw AttachmentStoreError.missing }
        do {
            let handle = try FileHandle(forReadingFrom: directory.appending(path: path))
            defer { try? handle.close() }
            return try handle.read(upToCount: length) ?? Data()
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            throw AttachmentStoreError.missing
        }
    }

    public func extractedText(for attachment: InputAttachment) async throws -> String {
        guard let path = attachment.extractedTextPath else { throw AttachmentStoreError.missing }
        guard let text = String(bytes: try read(path), encoding: .utf8) else { throw AttachmentStoreError.missing }
        return text
    }

    public func fileURL(for attachment: InputAttachment) -> URL {
        directory.appending(path: attachment.storagePath)
    }

    public func remove(_ attachment: InputAttachment) async throws {
        for path in [attachment.storagePath, attachment.extractedTextPath, attachment.original?.path].compactMap({ $0 })
        where !path.split(separator: "/").contains("..") {
            try removeIfPresent(directory.appending(path: path))
        }
    }

    public func removeAll(conversationID: UUID) async throws {
        try removeIfPresent(directory.appending(path: conversationID.uuidString))
    }

    public func sweep(keeping referenced: [UUID: Set<UUID>]) async throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: directory.path) else { return }
        let keptFolders = Dictionary(uniqueKeysWithValues: referenced.map { ($0.key.uuidString, $0.value) })
        for folder in try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            guard let keep = keptFolders[folder.lastPathComponent] else {
                try removeIfPresent(folder)
                continue
            }
            for file in try fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                let stem = file.lastPathComponent.split(separator: ".", maxSplits: 1).first.map(String.init) ?? ""
                if let id = UUID(uuidString: stem), keep.contains(id) { continue }
                try removeIfPresent(file)
            }
        }
    }

    // MARK: Files

    private func read(_ path: String) throws -> Data {
        // A path that climbs out of the directory is never one this store wrote.
        guard !path.split(separator: "/").contains("..") else { throw AttachmentStoreError.missing }
        do {
            return try Data(contentsOf: directory.appending(path: path))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            throw AttachmentStoreError.missing
        }
    }

    private func removeIfPresent(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }
}
