internal import CryptoKit
internal import Foundation
public import IBuddyPluginSDK

/// A vault as the retrieval service reads it: a list of files, and each one as blocks.
///
/// It reads notes, PDFs, Office files and images. A PDF or an Office file is read by the platform's text
/// extractors; an image is described by its file name, the notes that show it and the text read from it.
struct ObsidianSource: KnowledgeSource {
    let id: String
    let name: String
    let vault: ObsidianVault
    /// Most pages of a PDF that are read.
    var maxPDFPages = 400

    /// What the vault's owner allows by default: the per-vault switch can restrict it later.
    let dataPolicy = DataPolicy.unrestricted
    let trust = OutputTrust.untrusted

    init(vault: ObsidianVault) {
        self.id = vault.sourceID
        self.name = vault.name
        self.vault = vault
    }

    func inventory() async throws -> [DocumentStamp] {
        let listing = try await vault.scan()
        return listing.files.compactMap { path, entry in
            guard VaultFiles.isIndexed(path) else { return nil }
            return DocumentStamp(id: path, size: entry.size, modified: entry.modified, isInCloud: entry.isInCloud)
        }.sorted { $0.id < $1.id }
    }

    func requestDownload(_ documentID: String) async {
        await vault.startDownloading(documentID)
    }

    func load(_ documentID: String) async throws -> SourceDocument {
        let listing: ObsidianVault.Listing
        do {
            listing = try await vault.listing()
        } catch {
            throw SourceReadError.unreadable(Self.reason(for: error))
        }
        guard let entry = listing.files[documentID] else { throw SourceReadError.missing }
        if entry.isInCloud { throw SourceReadError.inCloud }
        do {
            if VaultFiles.isNote(documentID) { return try await note(documentID, entry) }
            if VaultFiles.isPDF(documentID) { return try await pdf(documentID, entry) }
            if VaultFiles.isImage(documentID) { return try await image(documentID, entry) }
            return try await office(documentID, entry)
        } catch {
            throw Self.readError(for: error)
        }
    }

    /// What a failed read of a file says to the index.
    private static func readError(for error: any Error) -> SourceReadError {
        if let error = error as? SourceReadError { return error }
        if let error = error as? FileAccessError {
            switch error {
            case .inCloud: return .inCloud
            case .missing: return .missing
            default: break
            }
        }
        return .unreadable(reason(for: error))
    }

    // MARK: Notes

    private func note(_ path: String, _ entry: FileEntry) async throws -> SourceDocument {
        let data = try await vault.data(of: path)
        guard let text = String(data: data, encoding: .utf8) else {
            throw SourceReadError.unreadable("Isn't saved as UTF-8 text")
        }
        let parsed = NoteParser.parse(text)
        var metadata: [String: String] = [:]
        var headerKeys: [String] = []
        let folder = (path as NSString).deletingLastPathComponent
        if !folder.isEmpty {
            metadata["folder"] = folder
            headerKeys.append("folder")
        }
        if !parsed.tags.isEmpty {
            metadata["tags"] = parsed.tags.joined(separator: ", ")
            headerKeys.append("tags")
        }
        let aliases = parsed.frontmatter.items("aliases") + parsed.frontmatter.items("alias")
        if !aliases.isEmpty {
            metadata["aliases"] = aliases.joined(separator: ", ")
            headerKeys.append("aliases")
        }
        let hidden: Set<String> = ["tags", "aliases", "alias", "cssclasses", "cssclass", "folder"]
        for (key, value) in parsed.frontmatter.properties
        where !hidden.contains(key.lowercased()) && !value.isEmpty && value.count < 120 {
            metadata[key] = value.replacingOccurrences(of: ",", with: ", ")
            headerKeys.append(key)
        }
        return SourceDocument(
            id: path, title: ObsidianVault.title(of: path), format: "markdown", modified: entry.modified,
            contentHash: Self.hash(data), metadata: metadata, headerKeys: headerKeys, blocks: parsed.blocks)
    }

    // MARK: PDFs, Office files and images

    private func pdf(_ path: String, _ entry: FileEntry) async throws -> SourceDocument {
        let extracted = try await vault.extractedText(of: path)
        let pages = extracted.pages.prefix(maxPDFPages)
        let blocks = pages.enumerated().compactMap { index, text -> Block? in
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : Block(kind: .page, text: trimmed, location: Location(page: index + 1))
        }
        return await document(path, entry, format: "pdf", blocks: blocks, hashSource: pages.joined(separator: "\n"))
    }

    private func office(_ path: String, _ entry: FileEntry) async throws -> SourceDocument {
        let extracted = try await vault.extractedText(of: path)
        let blocks = extracted.pages.flatMap { page in
            page.components(separatedBy: "\n\n").compactMap { part -> Block? in
                let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : Block(kind: .paragraph, text: trimmed)
            }
        }
        return await document(
            path, entry, format: VaultFiles.fileExtension(path), blocks: blocks,
            hashSource: extracted.pages.joined(separator: "\n"))
    }

    private func image(_ path: String, _ entry: FileEntry) async throws -> SourceDocument {
        let name = ObsidianVault.title(of: path)
        let contexts = await vault.embedContexts()[path] ?? []
        var lines = [name]
        for context in contexts.prefix(3) {
            var line = "Embedded in note \(context.title)"
            if !context.headingPath.isEmpty { line += " > " + context.headingPath.joined(separator: " > ") }
            if !context.nearby.isEmpty { line += ". Nearby text: " + context.nearby }
            lines.append(line)
        }
        // Reading text from an image is best effort: a picture with no text is still found by its name.
        let extracted = try? await vault.extractedText(of: path)
        let text = extracted?.pages.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !text.isEmpty { lines.append("Text in the image: " + text) }
        let joined = lines.joined(separator: "\n")
        return await document(
            path, entry, format: "image", blocks: [Block(kind: .image, text: joined)], hashSource: joined)
    }

    /// A document for a file that isn't a note: its folder and where notes show it go in the header.
    private func document(
        _ path: String, _ entry: FileEntry, format: String, blocks: [Block], hashSource: String
    ) async -> SourceDocument {
        var metadata: [String: String] = [:]
        var headerKeys: [String] = []
        let folder = (path as NSString).deletingLastPathComponent
        if !folder.isEmpty {
            metadata["folder"] = folder
            headerKeys.append("folder")
        }
        let titles = Array(Set((await vault.embedContexts()[path] ?? []).map(\.title))).sorted()
        if !titles.isEmpty {
            metadata["embedded in"] = titles.joined(separator: ", ")
            headerKeys.append("embedded in")
        }
        return SourceDocument(
            id: path, title: ObsidianVault.title(of: path), format: format, modified: entry.modified,
            contentHash: Self.hash(Data((hashSource + titles.joined()).utf8)), metadata: metadata,
            headerKeys: headerKeys, blocks: blocks)
    }

    // MARK: Helpers

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Why a file couldn't be read, in words for the list of unreadable files.
    static func reason(for error: any Error) -> String {
        switch error {
        case FileAccessError.accessLost: "IBuddy can't open the vault"
        case FileAccessError.outsideFolder: "Is outside the vault"
        case FileAccessError.notGranted: "The vault isn't connected"
        case VaultError.notUTF8: "Isn't saved as UTF-8 text"
        default: "Couldn't be read"
        }
    }
}
