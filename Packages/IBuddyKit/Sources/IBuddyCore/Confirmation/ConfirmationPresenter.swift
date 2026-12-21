public import Foundation

/// What the user is asked to approve.
public struct ConfirmationRequest: Sendable, Hashable {
    /// The tool that wants to run.
    public let toolID: ToolID
    /// A plain-language description of the action, including its key arguments.
    public let summary: String
    /// Whether the user may choose "always allow" for this tool.
    public let allowsAlwaysAllow: Bool
    /// Why IBuddy asks even though the user may have always-allowed the tool, or `nil` for an ordinary ask.
    public let reason: ConfirmationReason?
    /// Whether the action deletes data.
    ///
    /// A destructive confirmation is marked as one: the app's approve button is a red "Delete" and Siri offers a
    /// destructive "Delete" instead of "Continue".
    public let isDestructive: Bool
    /// A heading for the confirmation such as "Send email", or `nil` for the usual one.
    public let title: String?
    /// The name of an SF Symbol shown with the title, or `nil` for the usual one.
    public let symbol: String?
    /// The action the approve button names. ``ConfirmationAction/allow`` is the usual "Allow".
    public let action: ConfirmationAction
    /// Labeled fields and a long text to show instead of the plain summary, or `nil`.
    public let details: ConfirmationDetails?

    /// Creates a confirmation request.
    public init(
        toolID: ToolID, summary: String, allowsAlwaysAllow: Bool, reason: ConfirmationReason? = nil,
        isDestructive: Bool = false, title: String? = nil, symbol: String? = nil,
        action: ConfirmationAction = .allow, details: ConfirmationDetails? = nil
    ) {
        self.toolID = toolID
        self.summary = summary
        self.allowsAlwaysAllow = allowsAlwaysAllow
        self.reason = reason
        self.isDestructive = isDestructive
        self.title = title
        self.symbol = symbol
        self.action = action
        self.details = details
    }
}

/// The action a confirmation's approve button names.
public enum ConfirmationAction: String, Sendable, Hashable, Codable {
    /// The usual "Allow" and "Don't allow".
    case allow
    /// "Send" and "Don't send".
    case send
    /// "Save Draft" and "Don't save".
    case saveDraft
    /// "Delete" and "Don't delete".
    case delete
    /// "Add" and "Cancel".
    case add
    /// "Change" and "Cancel".
    case change
    /// "Create" and "Cancel".
    case create
    /// "Save" and "Cancel".
    case save
    /// A red "Remove" and "Cancel": the action takes something out, such as a line of a note, but deletes no file.
    case remove
}

/// What a confirmation shows besides its one-line summary: labeled fields, a long text, and rows.
///
/// Plain values only. The app lays them out so the fields and the buttons stay on screen while the text scrolls.
public struct ConfirmationDetails: Sendable, Hashable {
    /// A labeled value, such as "To" and an address.
    public struct Field: Sendable, Hashable {
        /// The label.
        public let label: String
        /// The value, shown whole.
        public let value: String

        /// Creates a field.
        public init(label: String, value: String) {
            self.label = label
            self.value = value
        }
    }

    /// A titled block of text such as the original a forward quotes.
    public struct Section: Sendable, Hashable {
        /// The heading.
        public let title: String
        /// The text.
        public let text: String

        /// Creates a section.
        public init(title: String, text: String) {
            self.title = title
            self.text = text
        }
    }

    /// The labeled fields, in order.
    public let fields: [Field]
    /// The main text, such as a message body.
    public let body: String?
    /// A second block of text after the body.
    public let quoted: Section?
    /// One line per item, such as the messages a change touches.
    public let rows: [String]
    /// What the user may change before approving, or `nil` when the confirmation can't be edited.
    ///
    /// The app shows a form instead of the fields and the body. Siri ignores it and shows the fields.
    public let form: ConfirmationForm?
    /// A before/after preview of lines the action changes, or empty.
    public let changes: [ChangeLine]

    /// Creates details.
    public init(
        fields: [Field] = [], body: String? = nil, quoted: Section? = nil, rows: [String] = [],
        form: ConfirmationForm? = nil, changes: [ChangeLine] = []
    ) {
        self.fields = fields
        self.body = body
        self.quoted = quoted
        self.rows = rows
        self.form = form
        self.changes = changes
    }
}

/// One line of a before/after preview.
public struct ChangeLine: Sendable, Hashable {
    /// What the action does to the line.
    public enum Kind: String, Sendable, Hashable {
        /// The line is there before and after: shown for context.
        case context
        /// The line is there after the action only.
        case added
        /// The line is there before the action only.
        case removed
        /// Lines that are left out of the preview. The text is empty.
        case skipped
    }

    /// What the action does to the line.
    public let kind: Kind
    /// The line, without its line break.
    public let text: String

    /// Creates a line.
    public init(_ kind: Kind, _ text: String = "") {
        self.kind = kind
        self.text = text
    }
}

/// The editable part of a confirmation: lines of text and the files that go with the action.
public struct ConfirmationForm: Sendable, Hashable {
    /// One editable value.
    public struct Field: Sendable, Hashable, Identifiable {
        /// What the value is.
        public enum Kind: String, Sendable, Hashable {
            /// Email addresses, separated by commas.
            case addresses
            /// One line, such as a subject.
            case line
            /// Text over several lines, such as a message.
            case text
            /// Markdown, edited in a Markdown editor pushed from the review page.
            case markdown
        }

        /// The key the edit comes back under, such as `to`.
        public let key: String
        /// The label, such as "To".
        public let label: String
        /// What the value is.
        public let kind: Kind
        /// The value the tool would use.
        public let value: String
        /// Whether the action needs a value here.
        public let isRequired: Bool

        public var id: String { key }

        /// Creates a field.
        public init(key: String, label: String, kind: Kind, value: String, isRequired: Bool = false) {
            self.key = key
            self.label = label
            self.kind = kind
            self.value = value
            self.isRequired = isRequired
        }
    }

    /// A file that goes with the action.
    public struct File: Sendable, Hashable, Identifiable {
        /// The id an edit names to remove it.
        public let id: String
        /// The name shown.
        public let name: String
        /// Its size in bytes.
        public let size: Int
        /// Whether the user may remove it.
        ///
        /// A file a forward brings from the original can't be removed.
        public let isRemovable: Bool
        /// A small picture of the file (image data), or `nil`.
        public let thumbnail: Data?
        /// A line under the name, such as "includes its location", or `nil`.
        public let detail: String?

        /// Creates a file.
        public init(
            id: String, name: String, size: Int, isRemovable: Bool, thumbnail: Data? = nil, detail: String? = nil
        ) {
            self.id = id
            self.name = name
            self.size = size
            self.isRemovable = isRemovable
            self.thumbnail = thumbnail
            self.detail = detail
        }
    }

    /// Lines the user can read but not change, shown first, such as who it is from.
    public let readOnly: [ConfirmationDetails.Field]
    /// The fields, in order.
    public let fields: [Field]
    /// The files.
    public let files: [File]
    /// Whether the user may add photos and files.
    public let allowsAddingFiles: Bool
    /// The most the files may add up to, in bytes, or `nil` for no limit.
    public let maxTotalBytes: Int?
    /// Bytes the action carries besides the files, such as the text, counted against `maxTotalBytes`.
    public let otherBytes: Int
    /// The most files there may be, or `nil` for no limit.
    public let maxFiles: Int?
    /// Whether the action needs some text or a file, such as a message with nothing in it.
    public let needsTextOrFile: Bool
    /// The key of the text that `needsTextOrFile` counts.
    public let textKey: String?
    /// How the preview of the changes is made again when the user edits a Markdown field, or `nil`.
    public let livePreview: LivePreview?

    /// Makes the lines of a before/after preview from the values the user has typed.
    ///
    /// A pure function of the values, run off the main actor. Two previews are equal when they are the same value.
    public struct LivePreview: Sendable, Hashable {
        private let id = UUID()
        /// The lines the preview shows for `values`, by field key.
        public let lines: @Sendable (_ values: [String: String]) async -> [ChangeLine]

        /// Creates a live preview.
        public init(_ lines: @escaping @Sendable (_ values: [String: String]) async -> [ChangeLine]) {
            self.lines = lines
        }

        public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
        public func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    /// Creates a form.
    public init(
        readOnly: [ConfirmationDetails.Field] = [], fields: [Field], files: [File] = [],
        allowsAddingFiles: Bool = false, maxTotalBytes: Int? = nil,
        otherBytes: Int = 0, maxFiles: Int? = nil, needsTextOrFile: Bool = false, textKey: String? = nil,
        livePreview: LivePreview? = nil
    ) {
        self.livePreview = livePreview
        self.readOnly = readOnly
        self.fields = fields
        self.files = files
        self.allowsAddingFiles = allowsAddingFiles
        self.maxTotalBytes = maxTotalBytes
        self.otherBytes = otherBytes
        self.maxFiles = maxFiles
        self.needsTextOrFile = needsTextOrFile
        self.textKey = textKey
    }
}

extension ConfirmationForm {
    /// The form with a thumbnail on each file whose id is in `thumbnails`.
    ///
    /// A file that has one keeps it.
    public func settingThumbnails(_ thumbnails: [String: Data]) -> ConfirmationForm {
        guard !thumbnails.isEmpty else { return self }
        let filled = files.map { file in
            guard file.thumbnail == nil, let data = thumbnails[file.id] else { return file }
            return File(
                id: file.id, name: file.name, size: file.size, isRemovable: file.isRemovable, thumbnail: data,
                detail: file.detail)
        }
        return ConfirmationForm(
            readOnly: readOnly, fields: fields, files: filled, allowsAddingFiles: allowsAddingFiles,
            maxTotalBytes: maxTotalBytes, otherBytes: otherBytes, maxFiles: maxFiles, needsTextOrFile: needsTextOrFile,
            textKey: textKey, livePreview: livePreview)
    }
}

extension ConfirmationDetails {
    /// The details with `thumbnails` set on the form's files (see ``ConfirmationForm/settingThumbnails(_:)``).
    public func settingThumbnails(_ thumbnails: [String: Data]) -> ConfirmationDetails {
        guard let form, !thumbnails.isEmpty else { return self }
        return ConfirmationDetails(
            fields: fields, body: body, quoted: quoted, rows: rows, form: form.settingThumbnails(thumbnails),
            changes: changes)
    }
}

/// What the user changed in a ``ConfirmationForm`` before approving.
///
/// It reaches the tool apart from the model's arguments, so the model can't write it.
public struct ConfirmationEdits: Sendable, Hashable {
    /// A file the user added in the confirmation.
    ///
    /// It is never saved into the conversation or sent to a model.
    public struct AddedFile: Sendable, Hashable, Identifiable {
        public let id: UUID
        /// The file name.
        public let name: String
        /// The uniform type identifier, such as `public.jpeg`.
        public let typeIdentifier: String
        /// The bytes.
        public let data: Data

        /// Creates an added file.
        public init(id: UUID = UUID(), name: String, typeIdentifier: String, data: Data) {
            self.id = id
            self.name = name
            self.typeIdentifier = typeIdentifier
            self.data = data
        }
    }

    /// Every field's value as the user left it, by key.
    public let values: [String: String]
    /// The ids of the files the user removed.
    public let removedFiles: Set<String>
    /// The files the user added.
    public let addedFiles: [AddedFile]

    /// Creates edits.
    public init(values: [String: String], removedFiles: Set<String> = [], addedFiles: [AddedFile] = []) {
        self.values = values
        self.removedFiles = removedFiles
        self.addedFiles = addedFiles
    }
}

/// Why a confirmation is shown although the user always-allowed the tool.
public enum ConfirmationReason: Sendable, Hashable {
    /// The conversation holds content that someone else may have written, such as web search results, an
    /// attachment, a reminder or a calendar event, which could be trying to make IBuddy act.
    case untrustedContent
}

extension ConfirmationRequest {
    /// What Siri asks before the tool runs: the summary, then why it asks when the turn read untrusted content.
    public var spokenQuestion: String {
        guard reason == .untrustedContent else { return summary }
        return summary + "\n" + localized("confirmation.reason.untrusted.spoken")
    }
}

/// The user's answer to a ``ConfirmationRequest``.
public enum ConfirmationAnswer: Sendable, Hashable {
    /// Run the tool. `alwaysAllow` remembers the choice for next time.
    case approve(alwaysAllow: Bool)
    /// Run the tool with what the user changed in the confirmation's form.
    case approveEdited(ConfirmationEdits, alwaysAllow: Bool)
    /// Don't run the tool.
    case deny
    /// The confirmation went away without an answer. The tool doesn't run.
    case dismissed
}

/// Asks the user to approve a side effect, in whatever surface owns the turn.
///
/// The app shows a sheet, and intents use the system's confirmation UI. The agent only knows this port.
public protocol ConfirmationPresenter: Sendable {
    /// Shows `request` and returns the user's answer.
    func confirm(_ request: ConfirmationRequest) async -> ConfirmationAnswer
}
