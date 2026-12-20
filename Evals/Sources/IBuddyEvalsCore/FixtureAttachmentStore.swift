public import Foundation
public import IBuddyCore
public import IBuddyServices

/// Serves the files scenarios attach to a message from a directory of fixtures.
///
/// It only reads. A scenario names a file such as `dog.jpg`, and that file in the directory is what the model
/// receives. Nothing is saved, so nothing is written to the device.
struct FixtureAttachmentStore: AttachmentStore {
    let directory: URL

    func save(_: PreparedAttachment, in _: UUID) async throws -> InputAttachment {
        throw AttachmentStoreError.missing
    }

    func data(for attachment: InputAttachment) async throws -> Data {
        guard let data = try? Data(contentsOf: fileURL(for: attachment)) else { throw AttachmentStoreError.missing }
        return data
    }

    func extractedText(for _: InputAttachment) async throws -> String {
        throw AttachmentStoreError.missing
    }

    func fileURL(for attachment: InputAttachment) -> URL {
        directory.appending(path: attachment.storagePath)
    }

    func remove(_: InputAttachment) async throws {}

    func removeAll(conversationID _: UUID) async throws {}

    func sweep(keeping _: [UUID: Set<UUID>]) async throws {}
}
