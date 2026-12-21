internal import Foundation
public import IBuddyPluginSDK

/// Opens a cited note or file of a vault in the preview.
struct ObsidianPreviewer: SourcePreviewer {
    let pluginID: String
    let registry: VaultRegistry

    /// The largest file the preview loads into memory.
    static let fileLimit = 60_000_000

    func preview(of citation: NoteCitation) async -> SourcePreview {
        let title = citation.title
        guard let vault = await registry.vault(citation.sourceID) else {
            return SourcePreview(title: title, content: .unavailable)
        }
        let listing: ObsidianVault.Listing
        do {
            listing = try await vault.scan()
        } catch {
            return SourcePreview(
                title: title, location: citation.locationLabel, content: .accessLost(folderName: vault.name))
        }
        let path = citation.documentID
        guard let entry = listing.files[path] else {
            return SourcePreview(title: title, location: citation.locationLabel, content: .unavailable)
        }
        let loader = IBImageLoader { id in await vault.thumbnail(of: id) }
        do {
            if VaultFiles.isNote(path) {
                return try await notePreview(of: citation, in: vault, links: listing.links, loader: loader)
            }
            guard entry.size <= Self.fileLimit else {
                return SourcePreview(title: title, content: .unavailable)
            }
            let data = try await vault.data(of: path)
            return SourcePreview(
                title: title, location: citation.locationLabel,
                content: .file(
                    name: (path as NSString).lastPathComponent, data: data, page: citation.page,
                    isPDF: VaultFiles.isPDF(path)),
                imageLoader: loader)
        } catch FileAccessError.accessLost {
            return SourcePreview(title: title, content: .accessLost(folderName: vault.name))
        } catch {
            return SourcePreview(title: title, content: .unavailable)
        }
    }

    /// A note: its blocks, tasks included and uncut, and its pictures.
    private func notePreview(
        of citation: NoteCitation, in vault: ObsidianVault, links: VaultLinks, loader: IBImageLoader
    ) async throws -> SourcePreview {
        let title = citation.title
        let path = citation.documentID
        let (_, note) = try await vault.note(at: path)
        let payload = JSONValue.object([
            "title": .string(title),
            "blocks": .array(
                NoteCards.blocks(of: note, indices: Array(note.blocks.indices), capped: false, includingTasks: true)),
        ])
        let images = Self.imagePaths(in: note, path: path, links: links)
        return SourcePreview(
            title: title, location: citation.locationLabel,
            content: .note(
                blocks: NoteCards.content(of: payload).blocks,
                images: images.map { VaultImage(id: $0, name: ($0 as NSString).lastPathComponent, noteTitle: title) },
                scrollTo: citation.section),
            openInAppURL: Self.obsidianURL(vault: vault.name, path: path),
            fileURL: await vault.fileURL(of: path), imageLoader: loader)
    }

    /// The pictures a note shows, in the order it shows them.
    static func imagePaths(in note: ParsedNote, path: String, links: VaultLinks) -> [String] {
        var found: [String] = []
        for reference in note.references where !reference.isRemote {
            let target =
                reference.kind == .image
                ? (reference.target.removingPercentEncoding ?? reference.target) : reference.target
            if let resolved = links.resolve(target, from: path), VaultFiles.isImage(resolved), !found.contains(resolved)
            {
                found.append(resolved)
            }
        }
        return found
    }

    /// `obsidian://open?vault=…&file=…`: how Obsidian names a note to open.
    static func obsidianURL(vault: String, path: String) -> URL? {
        var components = URLComponents()
        components.scheme = "obsidian"
        components.host = "open"
        let file = VaultFiles.isNote(path) ? String(path.dropLast(3)) : path
        components.queryItems = [URLQueryItem(name: "vault", value: vault), URLQueryItem(name: "file", value: file)]
        return components.url
    }
}
