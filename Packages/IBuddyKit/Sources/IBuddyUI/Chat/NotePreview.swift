public import Foundation
internal import IBuddyCore
internal import IBuddyDesignSystem
public import IBuddyPluginSDK
public import Observation
internal import PDFKit
internal import QuickLook
public import SwiftUI

/// Opens the notes and files an answer cites.
public protocol NotePreviewing: Sendable {
    /// The preview of `citation`.
    func preview(of citation: NoteCitation) async -> SourcePreview
}

/// The preview of one cited note or file.
@Observable @MainActor
public final class NotePreviewModel {
    /// What the sheet shows.
    public enum State {
        case loading
        case loaded(SourcePreview)
    }

    public let citation: NoteCitation
    public private(set) var state = State.loading
    /// The file Quick Look shows, written by the model so it can be deleted when the preview goes.
    public var quickLookURL: URL?
    private let previewer: any NotePreviewing
    private let temporaryDirectory: URL
    private var writtenFolder: URL?

    public init(
        citation: NoteCitation, previewer: any NotePreviewing,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) {
        self.citation = citation
        self.previewer = previewer
        self.temporaryDirectory = temporaryDirectory
    }

    /// A model that is already showing `preview`, for previews and tests.
    init(
        citation: NoteCitation, preview: SourcePreview, temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) {
        self.citation = citation
        self.previewer = NoPreviewer()
        self.temporaryDirectory = temporaryDirectory
        self.state = .loaded(preview)
    }

    public func load() async {
        if case .loaded = state { return }
        state = .loaded(await previewer.preview(of: citation))
    }

    /// Opens the document in its own app.
    ///
    /// When that can't, it opens the file in the Files app, which can show where the vault's files are; `false` only
    /// when both failed.
    ///
    /// - Parameter open: Opens an address and says whether it could.
    /// - Returns: Whether the document or the Files app was opened.
    public func openInOwnApp(using open: (URL) async -> Bool) async -> Bool {
        guard case .loaded(let preview) = state else { return false }
        if let url = preview.openInAppURL, await open(url) { return true }
        if let file = preview.fileURL, let files = Self.filesURL(for: file), await open(files) { return true }
        return false
    }

    /// `shareddocuments://` and the file's path: the address the Files app opens.
    static func filesURL(for file: URL) -> URL? {
        guard let path = file.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "shareddocuments://" + path)
    }

    // MARK: Temporary files

    /// Writes `data` where Quick Look can read it, under a folder of its own, and shows it.
    ///
    /// A name that could leave the folder is cleaned.
    func showInQuickLook(_ data: Data, named name: String) {
        quickLookURL = write(data, named: name)
    }

    private func write(_ data: Data, named name: String) -> URL? {
        let folder =
            writtenFolder
            ?? temporaryDirectory.appending(
                path: "ibuddy-preview-" + UUID().uuidString, directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            writtenFolder = folder
            let url = folder.appending(path: Self.safeName(name), directoryHint: .notDirectory)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// Deletes what the preview wrote.
    ///
    /// Called when the preview goes away.
    public func cleanUp() {
        quickLookURL = nil
        guard let folder = writtenFolder else { return }
        try? FileManager.default.removeItem(at: folder)
        writtenFolder = nil
    }

    /// A file name with no folder and no control character: only its last component, never `.` or `..`.
    static func safeName(_ name: String) -> String {
        let last = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        let cleaned = String(last.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty || cleaned == "." || cleaned == ".." ? "file" : cleaned
    }

    private struct NoPreviewer: NotePreviewing {
        func preview(of citation: NoteCitation) async -> SourcePreview {
            SourcePreview(title: citation.title, content: .unavailable)
        }
    }
}

/// A cited note or file in a sheet of its own, with Done.
public struct NotePreviewSheet: View {
    private let model: NotePreviewModel
    private let openInApp: (URL) async -> Bool
    private let onOpenSources: () -> Void
    private let onClose: () -> Void

    /// Creates the sheet.
    ///
    /// - Parameters:
    ///   - model: The preview's model.
    ///   - openInApp: Opens an address in the app that owns the document, and says whether it could. The system
    ///     doesn't say ahead of time whether an app is installed, so the button is always offered and a failure is
    ///     explained.
    ///   - onOpenSources: What "Open Sources" does when the vault's folder can't be opened any more.
    ///   - onClose: What the Close button does.
    public init(
        model: NotePreviewModel, openInApp: @escaping (URL) async -> Bool, onOpenSources: @escaping () -> Void = {},
        onClose: @escaping () -> Void
    ) {
        self.model = model
        self.openInApp = openInApp
        self.onOpenSources = onOpenSources
        self.onClose = onClose
    }

    public var body: some View {
        NavigationStack {
            NotePreviewScreen(model: model, openInApp: openInApp, onOpenSources: onOpenSources)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close, action: onClose) } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A cited note or file, at the cited section, in whatever navigation stack holds it: a sheet's own, or the
/// Sources sheet's.
///
/// A note is drawn as its blocks, scrolled to the cited heading, with VoiceOver focus there. "Open in Obsidian" is
/// always offered, and falls back to the Files app. A PDF opens in IBuddy at the cited page, and a picture or another
/// file in Quick Look. A note that is gone, or a folder that can't be opened any more, says so.
struct NotePreviewScreen: View {
    let model: NotePreviewModel
    let openInApp: (URL) async -> Bool
    let onOpenSources: () -> Void
    @State private var openFailed = false
    @AccessibilityFocusState private var focusedBlock: Int?

    var body: some View {
        Group {
            switch model.state {
            case .loading: ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .loaded(let preview): content(of: preview)
            }
        }
        .navigationTitle(title)
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if case .loaded(let preview) = model.state, preview.openInAppURL != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button(String(localized: "preview.openInObsidian", bundle: .module)) {
                        Task { openFailed = !(await model.openInOwnApp(using: openInApp)) }
                    }
                    .accessibilityAddTraits(.isLink)
                    .accessibilityIdentifier("preview.openInObsidian")
                }
            }
        }
        .alert(String(localized: "preview.openInObsidian.failed", bundle: .module), isPresented: $openFailed) {
            Button(String(localized: "preview.ok", bundle: .module), role: .cancel) {}
        }
        .task { await model.load() }
        .onDisappear { model.cleanUp() }
        .accessibilityIdentifier("chat.notePreview")
    }

    private var title: String {
        if case .loaded(let preview) = model.state { return preview.title }
        return model.citation.title
    }

    @ViewBuilder
    private func content(of preview: SourcePreview) -> some View {
        switch preview.content {
        case .note(let blocks, let images, let scrollTo):
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        if let location = preview.location {
                            Text(location).font(.subheadline).foregroundStyle(.secondary)
                        }
                        ForEach(blocks) { block in
                            NoteBlocksView(blocks: [block], imageLoader: preview.imageLoader, isCapped: false)
                                .id(block.id)
                                .accessibilityFocused($focusedBlock, equals: block.id)
                        }
                        if !images.isEmpty {
                            NoteBlocksView(
                                blocks: [], images: images, imageLoader: preview.imageLoader, isCapped: false)
                        }
                    }
                    .padding(Spacing.l)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .task(id: scrollTo) {
                    guard let target = NotePreviewSheet.blockID(of: scrollTo, in: blocks) else { return }
                    proxy.scrollTo(target, anchor: .top)
                    focusedBlock = target
                }
            }
        case .file(let name, let data, let page, let isPDF):
            FilePreview(model: model, name: name, data: data, page: page, isPDF: isPDF)
        case .unavailable:
            EmptyState(
                title: String(localized: "preview.unavailable.title", bundle: .module),
                message: String(localized: "preview.unavailable.message", bundle: .module),
                systemImage: "doc.questionmark")
        case .accessLost(let folderName):
            VStack(spacing: Spacing.m) {
                EmptyState(
                    title: String(
                        format: String(localized: "preview.accessLost.title %@", bundle: .module), folderName),
                    message: String(localized: "preview.accessLost.message", bundle: .module), systemImage: "lock")
                Button(String(localized: "action.openSources", bundle: .module), action: onOpenSources)
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("preview.openSources")
            }
        }
    }
}

extension NotePreviewSheet {
    /// The block that holds the heading `section`, which is the last part of a path of headings.
    static func blockID(of section: String?, in blocks: [NoteBlock]) -> Int? {
        guard let name = section?.split(separator: ">").last?.trimmingCharacters(in: .whitespaces), !name.isEmpty else {
            return nil
        }
        func fold(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
        for block in blocks {
            guard case .markdown(let id, let text) = block else { continue }
            for line in text.components(separatedBy: "\n") where line.hasPrefix("#") {
                if fold(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)) == fold(name) { return id }
            }
        }
        return nil
    }
}

/// A PDF at a page, a picture, or another file in Quick Look.
struct FilePreview: View {
    let model: NotePreviewModel
    let name: String
    let data: Data
    let page: Int?
    let isPDF: Bool

    var body: some View {
        if isPDF {
            PDFPreview(data: data, page: page).accessibilityLabel(Text(name))
        } else {
            VStack(spacing: Spacing.m) {
                EmptyState(title: name, message: "", systemImage: "doc")
                Button(String(localized: "preview.openFile", bundle: .module)) {
                    model.showInQuickLook(data, named: name)
                }
                .buttonStyle(.bordered)
            }
            .quickLookPreview(Binding(get: { model.quickLookURL }, set: { model.quickLookURL = $0 }))
            .task { model.showInQuickLook(data, named: name) }
        }
    }
}

#if canImport(UIKit)
    struct PDFPreview: UIViewRepresentable {
        let data: Data
        let page: Int?

        /// The document is built once, here, and not every time SwiftUI updates the view.
        func makeUIView(context _: Context) -> PDFView {
            let view = PDFView()
            view.autoScales = true
            let document = PDFDocument(data: data)
            view.document = document
            if let page, let target = document?.page(at: page - 1) { view.go(to: target) }
            return view
        }

        func updateUIView(_: PDFView, context _: Context) {}
    }
#else
    struct PDFPreview: NSViewRepresentable {
        let data: Data
        let page: Int?

        func makeNSView(context _: Context) -> PDFView {
            let view = PDFView()
            view.autoScales = true
            let document = PDFDocument(data: data)
            view.document = document
            if let page, let target = document?.page(at: page - 1) { view.go(to: target) }
            return view
        }

        func updateNSView(_: PDFView, context _: Context) {}
    }
#endif
