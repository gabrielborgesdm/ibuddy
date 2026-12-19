public import SwiftUI

/// The text field and the send button, which becomes a stop button while an answer streams in.
///
/// With a ``ComposerDictation`` it also has a mic. While the person dictates, the field is replaced by a
/// ``DictationTranscript`` and the controls move to a second row. Without one it has no mic and looks as it
/// always did.
public struct Composer: View {
    @Binding private var text: String
    private let isStreaming: Bool
    private let dictation: ComposerDictation?
    private let attachments: ComposerAttachments?
    private let onSend: () -> Void
    private let onStop: () -> Void
    private let autofocus: Bool
    @FocusState private var isFocused: Bool
    @State private var selection: TextSelection?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Creates a composer.
    ///
    /// - Parameters:
    ///   - text: What the user is typing.
    ///   - isStreaming: Whether an answer is coming in. The send button becomes a stop button.
    ///   - autofocus: Whether the text field takes focus as soon as the composer appears.
    ///   - dictation: The mic and what it shows, or `nil` for a composer without a mic.
    ///   - attachments: The **+** menu, the draft's attachments and their notice, or `nil` for a composer without them.
    ///   - onSend: Called when the user sends the text.
    ///   - onStop: Called when the user stops the answer.
    public init(
        text: Binding<String>, isStreaming: Bool, autofocus: Bool = false, dictation: ComposerDictation? = nil,
        attachments: ComposerAttachments? = nil, onSend: @escaping () -> Void, onStop: @escaping () -> Void
    ) {
        self.attachments = attachments
        self.autofocus = autofocus
        _text = text
        self.isStreaming = isStreaming
        self.dictation = dictation
        self.onSend = onSend
        self.onStop = onStop
    }

    /// Whether there is something to send: typed text, words heard while listening, or an attachment that is ready.
    ///
    /// A draft with an attachment that is still being prepared, or that couldn't be read, can't be sent.
    static func canSend(text: String, dictation: ComposerDictation?, attachments: ComposerAttachments? = nil) -> Bool {
        if attachments?.blockedHint != nil { return false }
        if case .listening(let words, _) = dictation?.state, !words.isEmpty { return true }
        if attachments?.items.isEmpty == false { return true }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canSend: Bool { Self.canSend(text: text, dictation: dictation, attachments: attachments) }

    public var body: some View {
        content
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.xs)
            .ibSurface(in: RoundedRectangle(cornerRadius: Radius.bubble))
            .modifier(DropFilesModifier(onDrop: attachments?.onDropFiles))
            .task { if autofocus { isFocused = true } }
            .onChange(of: selection) { _, new in reportSelection(new) }
            .onChange(of: dictation?.cursor) { _, request in if let request { place(request) } }
            .onChange(of: dictation?.isListening ?? false) { _, listening in if listening { isFocused = false } }
            .sensoryFeedback(.start, trigger: dictation?.isListening ?? false) { _, listening in listening }
            .sensoryFeedback(.stop, trigger: dictation?.isListening ?? false) { _, listening in !listening }
    }

    /// The dictation to show, or `nil` when there is none or the device can't dictate.
    private var offeredDictation: ComposerDictation? {
        guard let dictation, dictation.isOffered else { return nil }
        return dictation
    }

    // The field keeps one place in the view tree in every state that shows it: one row or two, with or without a
    // mic. Moving it would make a new field, which loses the keyboard focus, for example when the mic appears after
    // the composer has already focused its field.
    private var content: some View {
        let dictation = offeredDictation
        let twoRows = dictation?.usesTwoRows(isAccessibilitySize: dynamicTypeSize.isAccessibilitySize) ?? false
        return VStack(alignment: .leading, spacing: twoRows ? Spacing.xs : 0) {
            notice(dictation)
            if let attachments, !attachments.items.isEmpty {
                AttachmentTray(
                    items: attachments.items, destinationNote: attachments.destinationNote,
                    onRemove: attachments.onRemove)
            }
            HStack(alignment: .bottom, spacing: Spacing.s) {
                if !twoRows, let attachments { addButton(attachments, dictation: dictation) }
                mainArea(dictation)
                if !twoRows {
                    if let dictation { micButton(dictation) }
                    sendButton
                }
            }
            if twoRows, let dictation { controlsRow(dictation) }
        }
    }

    /// The notice to show: the most important of the dictation's and the attachments'.
    @ViewBuilder
    private func notice(_ dictation: ComposerDictation?) -> some View {
        let fromDictation = dictation?.notice.map { ComposerNoticeContent($0) }
        if let shown = ComposerNoticeContent.mostImportant(of: [fromDictation, attachments?.notice]) {
            if let dictation, shown == fromDictation {
                ComposerNotice(shown, onAction: dictation.onNoticeAction, onDismiss: dictation.onNoticeDismiss)
            } else if let attachments {
                ComposerNotice(shown, onAction: attachments.onNoticeAction, onDismiss: attachments.onNoticeDismiss)
            }
        }
    }

    /// The **+** button and its menu.
    private func addButton(_ attachments: ComposerAttachments, dictation: ComposerDictation?) -> some View {
        Menu {
            attachments.addMenu
        } label: {
            ComposerIcon("plus")
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .tint(IBColor.brandTint)
        .disabled((dictation?.isListening ?? false) || (dictation?.isPreparing ?? false))
        .accessibilityLabel(DSString.resolve("composer.add"))
        .accessibilityIdentifier("composer.add")
    }

    /// The field, or what takes its place while listening or downloading.
    @ViewBuilder
    private func mainArea(_ dictation: ComposerDictation?) -> some View {
        switch dictation?.state {
        case .listening(let words, _):
            Button(action: dictation?.onTapTranscript ?? {}) { DictationTranscript(words) }
                .buttonStyle(.plain)
        case .preparing(let progress):
            if let dictation { downloadStatus(dictation, progress: progress) }
        case .idle, .unavailable, nil:
            field
        }
    }

    // MARK: Parts

    private var field: some View {
        TextField(DSString.resolve("composer.placeholder"), text: $text, selection: $selection, axis: .vertical)
            .lineLimit(1...6)
            .textFieldStyle(.plain)
            .padding(.vertical, Spacing.s)
            .focused($isFocused)
            .modifier(PasteImagesModifier(onPaste: attachments?.onPasteImages))
            .accessibilityLabel(DSString.resolve("composer.placeholder"))
            .accessibilityIdentifier("composer.field")
    }

    private var sendButton: some View {
        Button(action: isStreaming ? onStop : onSend) {
            ComposerIcon(isStreaming ? "stop.fill" : "arrow.up")
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.circle)
        .tint(IBColor.brandTint)
        .disabled(!isStreaming && !canSend)
        .accessibilityLabel(DSString.resolve(isStreaming ? "composer.stop" : "composer.send"))
        .accessibilityHint(sendHint)
        .accessibilityIdentifier(isStreaming ? "composer.stop" : "composer.send")
    }

    /// What Send's hint says: why it is disabled, or what sending will do.
    static func sendHint(isStreaming: Bool, attachments: ComposerAttachments?) -> String {
        guard !isStreaming else { return "" }
        return attachments?.blockedHint ?? attachments?.sendHint ?? ""
    }

    private var sendHint: String { Self.sendHint(isStreaming: isStreaming, attachments: attachments) }

    /// The language, the level and the controls, on their own row while listening, downloading, or at accessibility
    /// text sizes.
    private func controlsRow(_ dictation: ComposerDictation) -> some View {
        HStack(spacing: Spacing.s) {
            if let attachments { addButton(attachments, dictation: dictation) }
            if dictation.isListening || dictation.isPreparing {
                Button(action: dictation.onLanguage) {
                    LanguageChip(name: dictation.languageName, code: dictation.languageCode)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("composer.language")
            }
            if case .listening(_, let level) = dictation.state { DictationLevelMeter(level: level) }
            Spacer(minLength: 0)
            micButton(dictation)
            sendButton
        }
        .padding(.bottom, Spacing.xs)
    }

    private func downloadStatus(_ dictation: ComposerDictation, progress: Double?) -> some View {
        let percent = Int(((progress ?? 0) * 100).rounded())
        return Text(String(format: DSString.resolve("composer.downloading"), dictation.languageName, percent))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Spacing.s)
            .accessibilityIdentifier("composer.downloading")
    }

    @ViewBuilder
    private func micButton(_ dictation: ComposerDictation) -> some View {
        switch dictation.control {
        case .mic:
            if let menu = dictation.quickMenu {
                Menu {
                    menu
                } label: {
                    ComposerIcon(ComposerDictation.Control.mic.symbol)
                } primaryAction: {
                    dictation.onMic()
                }
                .menuStyle(.button)
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .tint(IBColor.brandTint)
                .modifier(ControlAccessibility(control: .mic))
            } else {
                controlButton(.mic, action: dictation.onMic)
            }
        case .done:
            controlButton(.done, action: dictation.onDone)
        case .cancelDownload:
            controlButton(.cancelDownload, action: dictation.onCancelDownload)
        case nil:
            EmptyView()
        }
    }

    private func controlButton(_ control: ComposerDictation.Control, action: @escaping () -> Void) -> some View {
        Button(action: action) { ComposerIcon(control.symbol) }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .tint(IBColor.brandTint)
            .modifier(ControlAccessibility(control: control))
    }

    // MARK: Selection and cursor

    /// Tells the dictation where the selection is, as character offsets.
    private func reportSelection(_ selection: TextSelection?) {
        guard let dictation else { return }
        guard let selection, case .selection(let range) = selection.indices else {
            dictation.onSelectionChange(nil)
            return
        }
        guard range.lowerBound <= text.endIndex, range.upperBound <= text.endIndex else { return }
        let lower = text.distance(from: text.startIndex, to: range.lowerBound)
        let upper = text.distance(from: text.startIndex, to: range.upperBound)
        dictation.onSelectionChange(lower..<upper)
    }

    private func place(_ request: ComposerDictation.Cursor) {
        let offset = min(max(request.offset, 0), text.count)
        selection = TextSelection(insertionPoint: text.index(text.startIndex, offsetBy: offset))
        if request.focus { isFocused = true }
    }
}

/// A symbol in one of the composer's round buttons.
///
/// Every symbol gets the same square, so **+**, the mic and send are circles of one size that line up, and send
/// keeps its size when its arrow becomes the stop square. The square grows with Dynamic Type.
private struct ComposerIcon: View {
    let symbol: String
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 22

    init(_ symbol: String) { self.symbol = symbol }

    var body: some View {
        Image(systemName: symbol)
            .font(.body.weight(.semibold))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: side, height: side)
    }
}

/// The label, hint, Voice Control names and identifier of a control beside send.
private struct ControlAccessibility: ViewModifier {
    let control: ComposerDictation.Control

    func body(content: Content) -> some View {
        content
            .accessibilityLabel(control.label)
            .accessibilityHint(control.hint ?? "")
            .accessibilityInputLabels(control.inputLabels)
            .accessibilityIdentifier(control.identifier)
    }
}
