public import Foundation
public import IBuddyCore
internal import IBuddyServices
public import Observation
public import UniformTypeIdentifiers

/// Where a file in an editable confirmation stands.
public enum FileState: Hashable, Sendable {
    case ready
    case preparing
    case failed
}

/// The state of an editable confirmation: the values the user typed, the files, and whether it can be approved.
///
/// The view only shows it. Validation lives here, so it is tested without a view.
@Observable @MainActor
public final class ConfirmationFormModel {
    /// A file row.
    public struct FileRow: Identifiable, Hashable, Sendable {
        public let id: String
        public let name: String
        public var size: Int
        public let isRemovable: Bool
        /// Whether the file came from the original message, so it is shown read-only.
        public let isFromOriginal: Bool
        public var state: FileState
        /// The bytes of a file the user added here.
        var added: ConfirmationEdits.AddedFile?
        /// A small picture of the file, or `nil`.
        var thumbnail: Data?
        /// A line under the name, such as "includes its location".
        var detail: String?
    }

    /// Why the action can't be approved yet.
    public enum Block: Hashable, Sendable {
        case required(label: String)
        case invalidAddress
        case empty
        case tooLarge(total: Int, limit: Int)
        case tooManyFiles(limit: Int)
        case preparing
    }

    /// Turns a picked photo or file into the bytes that are attached.
    public typealias Preparing =
        @Sendable (_ data: Data, _ name: String, _ type: UTType) async throws -> ConfirmationEdits.AddedFile

    /// The form the tool sent.
    public let form: ConfirmationForm
    /// What each field holds now, by key.
    public var values: [String: String]
    /// The fields the user has left, so their errors may show.
    public private(set) var visited: Set<String> = []
    /// The files, in order.
    public private(set) var files: [FileRow]
    /// Whether Cc and Bcc are shown.
    public var showsCopies: Bool
    /// The before/after preview now: the tool's, made again from the values when the user has edited the text.
    public private(set) var changes: [ChangeLine]

    private let initialValues: [String: String]
    private var removed: Set<String> = []
    private let prepare: Preparing
    private var tasks: [String: Task<Void, Never>] = [:]
    private var previewed: [String: String]
    private var previewTask: Task<Void, Never>?

    /// Creates the model.
    ///
    /// - Parameters:
    ///   - form: The form the tool sent.
    ///   - changes: The lines the review page shows as the change.
    ///   - prepare: Prepares a photo or file the user adds. By default a photo is downscaled and stripped of its
    ///     metadata like a chat photo, and any other file is attached as it is.
    public init(form: ConfirmationForm, changes: [ChangeLine] = [], prepare: Preparing? = nil) {
        self.form = form
        self.changes = changes
        let values = Dictionary(uniqueKeysWithValues: form.fields.map { ($0.key, $0.value) })
        self.values = values
        initialValues = values
        previewed = values
        files = form.files.map {
            FileRow(
                id: $0.id, name: $0.name, size: $0.size, isRemovable: $0.isRemovable, isFromOriginal: !$0.isRemovable,
                state: .ready, thumbnail: $0.thumbnail, detail: $0.detail)
        }
        showsCopies = form.fields.contains { $0.kind == .addresses && !$0.isRequired && !$0.value.isEmpty }
        self.prepare = prepare ?? Self.defaultPrepare
    }

    // MARK: Values

    /// The field's current value.
    public func value(_ key: String) -> String { values[key] ?? "" }

    /// Sets a field's value.
    public func set(_ key: String, _ value: String) { values[key] = value }

    /// Marks a field as left, so its error can show.
    public func leave(_ key: String) { visited.insert(key) }

    /// The addresses in `text`, split on commas, semicolons, spaces and line breaks.
    public nonisolated static func addresses(in text: String) -> [String] {
        text.split(whereSeparator: { ",; \n\t".contains($0) }).map(String.init).filter { !$0.isEmpty }
    }

    /// Whether `address` is one plain email address: one `@`, something before it, and a domain with a dot, with
    /// no spaces, angle brackets or quotes.
    public nonisolated static func isAddress(_ address: String) -> Bool {
        address.range(of: #"^[^@\s<>"']+@[^@\s<>"'.]+(\.[^@\s<>"'.]+)+$"#, options: .regularExpression) != nil
    }

    /// The first address in the field that isn't valid, or `nil`.
    public func invalidAddress(in key: String) -> String? {
        guard form.fields.first(where: { $0.key == key })?.kind == .addresses else { return nil }
        return Self.addresses(in: value(key)).first { !Self.isAddress($0) }
    }

    /// The error under a field, shown only after the user left it.
    public func error(for key: String) -> String? {
        guard visited.contains(key), let bad = invalidAddress(in: key) else { return nil }
        return String(format: String(localized: "confirmForm.invalidAddress", bundle: .module), bad)
    }

    // MARK: Preview

    /// Makes the preview of the changes again from the values, when they differ from the ones it was made for.
    ///
    /// Call it when the user comes back from the editor. The tool's function runs off the main actor, and a newer call
    /// replaces an older one that hasn't finished.
    public func refreshPreview() {
        previewTask?.cancel()
        previewTask = Task { [weak self] in await self?.recomputeChanges() }
    }

    /// The same as ``refreshPreview()``, and returns when the lines are in place.
    public func recomputeChanges() async {
        guard let preview = form.livePreview, values != previewed else { return }
        let current = values
        let lines = await Task.detached { await preview.lines(current) }.value
        guard !Task.isCancelled else { return }
        changes = lines
        previewed = current
    }

    // MARK: Files

    /// The files that go with the action.
    public var shownFiles: [FileRow] { files }

    /// Removes a file.
    public func remove(_ id: String) {
        guard let index = files.firstIndex(where: { $0.id == id }), files[index].isRemovable else { return }
        tasks[id]?.cancel()
        tasks[id] = nil
        if files[index].added == nil && files[index].state == .ready { removed.insert(id) }
        files.remove(at: index)
    }

    /// Adds the files the user picked, or does nothing when picking failed.
    public func addFiles(_ result: Result<[URL], any Error>) {
        guard case .success(let urls) = result else { return }
        for url in urls {
            let type =
                (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)
                ?? UTType(filenameExtension: url.pathExtension) ?? .data
            add(name: url.lastPathComponent, type: type) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return try Data(contentsOf: url)
            }
        }
    }

    /// Adds a photo or file: it shows at once as preparing, then ready or failed.
    public func add(name: String, type: UTType, load: @escaping @Sendable () async throws -> Data?) {
        let id = "added:" + UUID().uuidString
        files.append(FileRow(id: id, name: name, size: 0, isRemovable: true, isFromOriginal: false, state: .preparing))
        let prepare = prepare
        tasks[id] = Task { [weak self] in
            do {
                guard let data = try await load() else { throw AttachmentPreparationError.unreadable }
                let added = try await prepare(data, name, type)
                try Task.checkCancellation()
                self?.finish(id, with: added)
            } catch is CancellationError {
                return
            } catch {
                self?.fail(id)
            }
        }
    }

    private func finish(_ id: String, with added: ConfirmationEdits.AddedFile) {
        tasks[id] = nil
        guard let index = files.firstIndex(where: { $0.id == id }) else { return }
        files[index] = FileRow(
            id: id, name: added.name, size: added.data.count, isRemovable: true, isFromOriginal: false, state: .ready,
            added: added)
    }

    private func fail(_ id: String) {
        tasks[id] = nil
        guard let index = files.firstIndex(where: { $0.id == id }) else { return }
        files[index].state = .failed
    }

    /// Stops preparing files and the preview, when the sheet goes away.
    public func cancelAll() {
        previewTask?.cancel()
        tasks.values.forEach { $0.cancel() }
        tasks = [:]
    }

    // MARK: Approving

    /// Whether the user changed anything.
    public var hasEdits: Bool {
        values != initialValues || !removed.isEmpty || files.contains { $0.added != nil || $0.state != .ready }
    }

    /// Whether a swipe down would throw edits away, so the sheet refuses it.
    ///
    /// Without edits a swipe still declines.
    var interactiveDismissIsDisabled: Bool { hasEdits }

    /// The bytes the action would carry, counted the way mail counts them: files grow by a third on the wire.
    public var totalBytes: Int {
        (form.otherBytes + files.filter { !$0.isFromOriginal }.reduce(0) { $0 + $1.size }) * 4 / 3
    }

    /// Why the action can't be approved yet, or `nil` when it can.
    public var block: Block? {
        for field in form.fields where field.isRequired {
            let value = value(field.key).trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty { return .required(label: field.label) }
        }
        if form.fields.contains(where: { invalidAddress(in: $0.key) != nil }) { return .invalidAddress }
        if form.needsTextOrFile, let key = form.textKey,
            value(key).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !files.contains(where: { $0.state == .ready && !$0.isFromOriginal })
        {
            return .empty
        }
        if files.contains(where: { $0.state == .preparing }) { return .preparing }
        if let limit = form.maxFiles, files.filter({ $0.state != .failed }).count > limit {
            return .tooManyFiles(limit: limit)
        }
        if let limit = form.maxTotalBytes, totalBytes > limit { return .tooLarge(total: totalBytes, limit: limit) }
        return nil
    }

    /// What `block` says to the user.
    public var blockText: String? {
        guard let block else { return nil }
        switch block {
        case .required(let label):
            return String(format: String(localized: "confirmForm.block.required", bundle: .module), label)
        case .invalidAddress: return String(localized: "confirmForm.block.invalid", bundle: .module)
        case .empty: return String(localized: "confirmForm.block.empty", bundle: .module)
        case .preparing: return String(localized: "confirmForm.block.preparing", bundle: .module)
        case .tooManyFiles(let limit):
            return String(format: String(localized: "confirmForm.block.tooMany", bundle: .module), limit)
        case .tooLarge(let total, let limit):
            let style = ByteCountFormatter.CountStyle.file
            return String(
                format: String(localized: "confirmForm.block.tooLarge", bundle: .module),
                ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: style),
                ByteCountFormatter.string(fromByteCount: Int64(limit), countStyle: style))
        }
    }

    /// What the user changed, for the tool.
    ///
    /// A file that failed to prepare is left out.
    public var edits: ConfirmationEdits {
        ConfirmationEdits(
            values: values, removedFiles: removed,
            addedFiles: files.compactMap { $0.state == .ready ? $0.added : nil })
    }

    /// Downscales and strips a photo; attaches any other file as it is.
    nonisolated static let defaultPrepare: Preparing = { data, name, type in
        guard data.count <= AttachmentLimits.maxBytes else { throw AttachmentPreparationError.tooLarge }
        if type.conforms(to: .image) {
            let image = try ImagePreparer().prepare(data)
            let base = (name as NSString).deletingPathExtension
            let identifier = UTType(filenameExtension: image.fileExtension)?.identifier ?? type.identifier
            return ConfirmationEdits.AddedFile(
                name: (base.isEmpty ? "Photo" : base) + "." + image.fileExtension, typeIdentifier: identifier,
                data: image.data)
        }
        return ConfirmationEdits.AddedFile(name: name, typeIdentifier: type.identifier, data: data)
    }
}
