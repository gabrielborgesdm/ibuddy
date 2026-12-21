public import Foundation
public import IBuddyCore
public import IBuddyDesignSystem

/// What the preview of a cited note or file shows.
public struct SourcePreview: Sendable {
    /// What there is to show.
    public enum Content: Sendable {
        /// A note, as blocks, with the heading to scroll to.
        case note(blocks: [NoteBlock], images: [VaultImage], scrollTo: String?)
        /// A file to open as it is: a PDF at a page, or a picture.
        case file(name: String, data: Data, page: Int?, isPDF: Bool)
        /// The note or file is gone, or was moved.
        case unavailable
        /// The folder can't be opened any more.
        case accessLost(folderName: String)
    }

    /// The document's title.
    public var title: String
    /// The cited section or page, as a label.
    public var location: String?
    public var content: Content
    /// Opens the document in its own app, such as `obsidian://open?vault=…&file=…`.
    public var openInAppURL: URL?
    /// The document's own file, for opening it in the Files app when its own app can't open it.
    public var fileURL: URL?
    /// Loads a picture of the document by the id of a ``VaultImage``.
    public var imageLoader: IBImageLoader

    /// Creates a preview.
    public init(
        title: String, location: String? = nil, content: Content, openInAppURL: URL? = nil, fileURL: URL? = nil,
        imageLoader: IBImageLoader = IBImageLoader { _ in nil }
    ) {
        self.fileURL = fileURL
        self.title = title
        self.location = location
        self.content = content
        self.openInAppURL = openInAppURL
        self.imageLoader = imageLoader
    }
}

/// Shows the notes and files of one plugin's sources when the user opens a citation.
public protocol SourcePreviewer: Sendable {
    /// The plugin whose citations this previewer opens.
    var pluginID: String { get }

    /// The preview of `citation`.
    func preview(of citation: NoteCitation) async -> SourcePreview
}
