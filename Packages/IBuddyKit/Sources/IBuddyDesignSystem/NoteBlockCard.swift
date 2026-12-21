public import SwiftUI

/// A table of a note, as a card shows it: the header and the first rows.
public struct NoteTable: Sendable, Hashable {
    /// The column titles.
    public var header: [String]
    /// The rows that are shown.
    public var rows: [[String]]
    /// How many rows the table has in all.
    public var totalRows: Int

    /// Creates a table.
    public init(header: [String], rows: [[String]], totalRows: Int? = nil) {
        self.header = header
        self.rows = rows
        self.totalRows = totalRows ?? rows.count
    }
}

/// A code block of a note, as a card shows it: the first lines.
public struct NoteCode: Sendable, Hashable {
    /// The language after the fence, if any.
    public var language: String?
    /// The lines that are shown.
    public var lines: [String]
    /// How many lines the block has in all.
    public var totalLines: Int

    /// Creates a code block.
    public init(language: String? = nil, lines: [String], totalLines: Int? = nil) {
        self.language = language
        self.lines = lines
        self.totalLines = totalLines ?? lines.count
    }
}

/// A task of a note: its text and whether it is done.
public struct NoteTask: Sendable, Hashable, Identifiable {
    public let id: Int
    public var text: String
    public var isDone: Bool

    /// Creates a task.
    public init(id: Int, text: String, isDone: Bool) {
        self.id = id
        self.text = text
        self.isDone = isDone
    }
}

/// One block of a note in a card.
public enum NoteBlock: Sendable, Hashable, Identifiable {
    /// Paragraphs, headings, lists and quotes, as Markdown.
    case markdown(id: Int, String)
    case table(id: Int, NoteTable)
    case code(id: Int, NoteCode)
    case tasks(id: Int, [NoteTask])

    public var id: Int {
        switch self {
        case .markdown(let id, _), .table(let id, _), .code(let id, _), .tasks(let id, _): id
        }
    }
}

/// A picture of the vault a card shows.
public struct VaultImage: Sendable, Hashable, Identifiable {
    /// The picture's path in the vault, which tells it apart.
    public var id: String
    /// The file's name, such as `visa.png`.
    public var name: String
    /// The title of the note that shows it.
    public var noteTitle: String

    /// Creates an image.
    public init(id: String, name: String, noteTitle: String) {
        self.id = id
        self.name = name
        self.noteTitle = noteTitle
    }
}

/// What a note card shows.
public struct NoteCardContent: Sendable, Hashable {
    /// The note's title.
    public var title: String
    /// The part of the note it shows, such as a heading.
    public var location: String?
    public var blocks: [NoteBlock]
    public var images: [VaultImage]
    /// The id that opens the note's preview, from the turn's ledger.
    public var sourceID: String?
    /// Where the images went, such as "ChatGPT (OpenAI)", when a cloud model got them.
    public var sentTo: String?

    /// Creates the content.
    public init(
        title: String, location: String? = nil, blocks: [NoteBlock] = [], images: [VaultImage] = [],
        sourceID: String? = nil, sentTo: String? = nil
    ) {
        self.title = title
        self.location = location
        self.blocks = blocks
        self.images = images
        self.sourceID = sourceID
        self.sentTo = sentTo
    }
}

/// Loads the bytes of a picture of the vault by its id.
public struct IBImageLoader: Sendable {
    private let load: @Sendable (String) async -> Data?

    /// Creates a loader.
    public init(_ load: @escaping @Sendable (String) async -> Data?) { self.load = load }

    /// The bytes of the picture `id`, or `nil`.
    public func callAsFunction(_ id: String) async -> Data? { await load(id) }
}

/// A part of a note in the conversation: its blocks as Obsidian shows them, and its pictures.
///
/// A table scrolls sideways and shows its first rows, a code block shows its first lines, and each has a button
/// that opens the note's preview for the rest. Tasks are rows you can read but not change. A remote image is never
/// loaded. It is a link in the text.
public struct NoteBlockCard: View {
    /// The most table rows a card shows.
    public static let tableRowLimit = 20
    /// The most code lines a card shows.
    public static let codeLineLimit = 40

    private let content: NoteCardContent
    private let imageLoader: IBImageLoader
    private let isCapped: Bool
    @Environment(\.ibOpenSource) private var openSource
    @Environment(\.ibToolImagesSentTo) private var sentTo

    /// Creates a card.
    ///
    /// - Parameters:
    ///   - content: The blocks and pictures to draw.
    ///   - imageLoader: Loads the picture of a ``VaultImage``.
    ///   - isCapped: `false` shows every row and every line, for the note's own preview.
    public init(
        _ content: NoteCardContent, imageLoader: IBImageLoader = IBImageLoader { _ in nil }, isCapped: Bool = true
    ) {
        self.content = content
        self.imageLoader = imageLoader
        self.isCapped = isCapped
    }

    public var body: some View {
        IBCard(title: content.title, systemImage: "doc.text") {
            if let location = content.location, !location.isEmpty {
                Text(location).font(.subheadline).foregroundStyle(.secondary)
            }
            NoteBlocksView(
                blocks: content.blocks, images: content.images, sentTo: content.sentTo ?? sentTo,
                imageLoader: imageLoader, isCapped: isCapped, showWhole: showWhole)
        }
        .accessibilityIdentifier("note.card")
    }

    private var showWhole: (() -> Void)? {
        content.sourceID.map { id in { openSource(id) } }
    }
}

/// The blocks of a note and its pictures, with no frame around them: the inside of a card and of the preview.
public struct NoteBlocksView: View {
    private let blocks: [NoteBlock]
    private let images: [VaultImage]
    private let sentTo: String?
    private let imageLoader: IBImageLoader
    private let isCapped: Bool
    private let showWhole: (() -> Void)?

    /// Creates the view.
    public init(
        blocks: [NoteBlock], images: [VaultImage] = [], sentTo: String? = nil,
        imageLoader: IBImageLoader = IBImageLoader { _ in nil }, isCapped: Bool = true, showWhole: (() -> Void)? = nil
    ) {
        self.blocks = blocks
        self.images = images
        self.sentTo = sentTo
        self.imageLoader = imageLoader
        self.isCapped = isCapped
        self.showWhole = showWhole
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ForEach(blocks) { block in
                switch block {
                case .markdown(_, let text): MarkdownText(text)
                case .table(_, let table):
                    NoteTableView(table: table, showWhole: isCapped ? showWhole : nil, isCapped: isCapped)
                case .code(_, let code):
                    NoteCodeView(code: code, showWhole: isCapped ? showWhole : nil, isCapped: isCapped)
                case .tasks(_, let tasks): NoteTaskList(tasks: tasks)
                }
            }
            if !images.isEmpty { VaultImageStrip(images: images, sentTo: sentTo, loader: imageLoader) }
        }
    }
}

// MARK: Tables

struct NoteTableView: View {
    let table: NoteTable
    let showWhole: (() -> Void)?
    var isCapped = true

    private var shown: [[String]] { isCapped ? Array(table.rows.prefix(NoteBlockCard.tableRowLimit)) : table.rows }
    private var hasMore: Bool { table.totalRows > shown.count }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ScrollView(.horizontal, showsIndicators: true) {
                Grid(alignment: .leading, horizontalSpacing: Spacing.l, verticalSpacing: Spacing.xs) {
                    GridRow {
                        ForEach(Array(table.header.enumerated()), id: \.offset) { _, title in
                            Text(title).font(.subheadline.weight(.semibold))
                        }
                    }
                    Divider()
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                Text(cell).font(.subheadline)
                            }
                        }
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .accessibilityLabel(
                Text(
                    String(
                        format: DSString.resolve("noteblock.table.label %lld %lld"), table.totalRows, table.header.count
                    )))
            if hasMore, let showWhole {
                Button(DSString.resolve("noteblock.table.showWhole"), action: showWhole)
                    .font(.subheadline)
                    .multilineTextAlignment(.leading)
                    .frame(minHeight: 44, alignment: .leading)
                    .accessibilityIdentifier("note.table.showWhole")
            }
        }
    }
}

// MARK: Code

struct NoteCodeView: View {
    let code: NoteCode
    let showWhole: (() -> Void)?
    var isCapped = true

    private var shown: [String] { isCapped ? Array(code.lines.prefix(NoteBlockCard.codeLineLimit)) : code.lines }
    private var hasMore: Bool { code.totalLines > shown.count }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                if let language = code.language, !language.isEmpty {
                    Text(language).font(.caption).foregroundStyle(.secondary)
                }
                ScrollView(.horizontal, showsIndicators: true) {
                    Text(shown.joined(separator: "\n"))
                        .font(.system(.footnote, design: .monospaced))
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(Spacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.chip))
            if hasMore, let showWhole {
                Button(DSString.resolve("noteblock.code.showWhole"), action: showWhole)
                    .font(.subheadline)
                    .multilineTextAlignment(.leading)
                    .frame(minHeight: 44, alignment: .leading)
                    .accessibilityIdentifier("note.code.showWhole")
            }
        }
    }
}

// MARK: Tasks

/// Tasks you can read: a symbol for the state, with the state as the row's value, and no button.
struct NoteTaskList: View {
    let tasks: [NoteTask]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            ForEach(tasks) { task in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(task.isDone ? IBColor.brandTint : Color.secondary)
                        .accessibilityHidden(true)
                    Text(task.text).font(.body)
                        .strikethrough(task.isDone, color: .secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(task.text))
                .accessibilityValue(
                    Text(DSString.resolve(task.isDone ? "noteblock.task.done" : "noteblock.task.notDone")))
            }
        }
    }
}

extension EnvironmentValues {
    /// Where a cloud model that answered got the pictures of a note, such as "ChatGPT (OpenAI)", or `nil` when a
    /// model on the device did.
    @Entry public var ibToolImagesSentTo: String?
}
