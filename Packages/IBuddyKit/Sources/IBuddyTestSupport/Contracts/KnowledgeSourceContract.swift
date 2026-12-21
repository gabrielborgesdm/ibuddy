internal import Foundation
public import IBuddyPluginSDK
internal import Testing

/// The rules every ``KnowledgeSource`` must follow, as one reusable check.
///
/// ```swift
/// @Test func myFolderFollowsTheContract() async {
///     await KnowledgeSourceContract.verify(MyFolderSource(folder: copyOfTheFixture))
/// }
/// ```
///
/// Run it on a temporary copy of a folder with a few documents in it, never on the user's own files.
public enum KnowledgeSourceContract {
    /// The most documents whose content is read.
    private static let sampleSize = 25

    /// Checks a source: its identity, its inventory, and that every document in it can be read the same way twice.
    ///
    /// - Parameters:
    ///   - source: The source to check.
    ///   - minimumDocuments: How many documents the folder behind it holds at least. The default is one: a source
    ///     over an empty folder can't be checked.
    public static func verify(_ source: any KnowledgeSource, minimumDocuments: Int = 1) async {
        #expect(!source.id.isEmpty, "A source needs an id")
        #expect(!source.name.isEmpty, "A source needs a name to show the user")

        let stamps: [DocumentStamp]
        do {
            stamps = try await source.inventory()
        } catch {
            Issue.record("inventory() threw: \(error)")
            return
        }
        #expect(stamps.count >= minimumDocuments, "The inventory holds \(stamps.count) documents")
        let ids = stamps.map(\.id)
        #expect(Set(ids).count == ids.count, "Two documents have the same id")
        for id in ids {
            #expect(!id.isEmpty, "A document has an empty id")
            #expect(!id.hasPrefix("/"), "\(id) is an absolute path: ids are relative to the source")
            #expect(!id.split(separator: "/").contains(".."), "\(id) leaves the source")
        }
        let again = (try? await source.inventory())?.map(\.id) ?? []
        #expect(Set(again) == Set(ids), "Two inventories of the same folder list different documents")

        for stamp in stamps.filter({ !$0.isInCloud }).prefix(sampleSize) { await verify(stamp, of: source) }
        await verifyMissing(in: source)
    }

    private static func verify(_ stamp: DocumentStamp, of source: any KnowledgeSource) async {
        do {
            let document = try await source.load(stamp.id)
            #expect(document.id == stamp.id, "\(stamp.id) loads as '\(document.id)'")
            #expect(!document.title.isEmpty, "\(stamp.id) has no title")
            #expect(!document.format.isEmpty, "\(stamp.id) has no format")
            #expect(!document.contentHash.isEmpty, "\(stamp.id) has no content hash")
            for key in document.headerKeys {
                #expect(document.metadata[key] != nil, "\(stamp.id) names the header key '\(key)' it doesn't have")
            }
            let second = try await source.load(stamp.id)
            #expect(second.contentHash == document.contentHash, "\(stamp.id) hashes differently each time it is read")
            let found = try await source.stamp(of: stamp.id)
            #expect(found?.id == stamp.id && found?.size == stamp.size, "stamp(of:) disagrees with the inventory")
        } catch {
            Issue.record("\(stamp.id) is in the inventory but can't be read: \(error)")
        }
    }

    private static func verifyMissing(in source: any KnowledgeSource) async {
        let missing = "contract-check/no-such-document.md"
        do {
            _ = try await source.load(missing)
            Issue.record("Loading a document that isn't there succeeded")
        } catch SourceReadError.missing {
        } catch {
            Issue.record("A missing document must throw SourceReadError.missing, not \(error)")
        }
        let stamp = try? await source.stamp(of: missing)
        #expect(stamp == nil, "stamp(of:) found a document that isn't there")
        await source.requestDownload(missing)
    }
}
