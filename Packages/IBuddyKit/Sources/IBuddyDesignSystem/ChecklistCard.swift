public import SwiftUI

/// One task of a checklist card.
public struct ChecklistTask: Identifiable, Sendable, Hashable {
    /// What a row is doing.
    public enum State: Sendable, Hashable {
        /// Nothing: the row can be tapped when the card allows it.
        case idle
        /// A write is running. The box is a spinner and taps are ignored.
        case writing
        /// The last tap failed, or the task is gone, with what to tell the user under the row.
        case message(String)
        /// The task is no longer in the note: the row can't be tapped.
        case missing(String)
    }

    /// Tells the row apart.
    public let id: String
    /// The task as Markdown.
    public var text: String
    /// Whether it is ticked.
    public var isDone: Bool
    /// What the row is doing.
    public var state: State

    /// Creates a task.
    public init(id: String, text: String, isDone: Bool, state: State = .idle) {
        self.id = id
        self.text = text
        self.isDone = isDone
        self.state = state
    }
}

/// A list of tasks under a heading of the note.
public struct ChecklistSection: Identifiable, Sendable, Hashable {
    public let id: Int
    /// The heading the list is under, if any.
    public var heading: String?
    public var tasks: [ChecklistTask]

    /// Creates a section.
    public init(id: Int, heading: String? = nil, tasks: [ChecklistTask]) {
        self.id = id
        self.heading = heading
        self.tasks = tasks
    }
}

/// What a checklist card shows.
public struct ChecklistContent: Sendable, Hashable {
    /// The note's title.
    public var title: String
    public var sections: [ChecklistSection]
    /// How many tasks the card leaves out, which the note holds.
    public var moreCount: Int
    /// The id that opens the note's preview, from the turn's ledger.
    public var sourceID: String?
    /// Whether the rows can be tapped.
    public var isReadOnly: Bool
    /// What to say under a read-only card, such as how to connect the vault again.
    public var readOnlyFooter: String?
    /// Whether the owner hasn't looked at the note yet.
    ///
    /// The rows can't be tapped, and the room of the footer is kept (empty), so the card doesn't change height when the
    /// owner has looked.
    public var isLoading: Bool
    /// Counts that play a haptic when they change: a tap that wrote, and a tap that failed.
    public var successCount: Int
    public var failureCount: Int
    /// What VoiceOver announces once, when a row's message appears.
    ///
    /// The id tells announcements apart.
    public var announcement: Announcement?

    /// A message VoiceOver reads.
    public struct Announcement: Sendable, Hashable {
        public let id: Int
        public let text: String

        /// Creates an announcement.
        public init(id: Int, text: String) {
            self.id = id
            self.text = text
        }
    }

    /// Creates the content.
    public init(
        title: String, sections: [ChecklistSection], moreCount: Int = 0, sourceID: String? = nil,
        isReadOnly: Bool = false, readOnlyFooter: String? = nil, isLoading: Bool = false, successCount: Int = 0,
        failureCount: Int = 0, announcement: Announcement? = nil
    ) {
        self.isLoading = isLoading
        self.title = title
        self.sections = sections
        self.moreCount = moreCount
        self.sourceID = sourceID
        self.isReadOnly = isReadOnly
        self.readOnlyFooter = readOnlyFooter
        self.successCount = successCount
        self.failureCount = failureCount
        self.announcement = announcement
    }
}

/// A note's tasks as a list you can tick in the conversation.
///
/// The whole row is the target, at least 44 pt tall. While a write runs, a small spinner takes the box's exact
/// frame, so nothing moves, and taps are ignored. VoiceOver reads each row as a toggle: "Rent, toggle, done".
/// The card doesn't write anything: it reports the tap, and its owner changes the note and the content.
public struct ChecklistCard: View {
    private let content: ChecklistContent
    private let onToggle: (_ taskID: String) -> Void
    @Environment(\.ibOpenSource) private var openSource

    /// Creates a card.
    ///
    /// - Parameters:
    ///   - content: What to draw.
    ///   - onToggle: Called with the id of the task the user tapped.
    public init(_ content: ChecklistContent, onToggle: @escaping (_ taskID: String) -> Void) {
        self.content = content
        self.onToggle = onToggle
    }

    public var body: some View {
        IBCard(title: content.title, systemImage: "checklist") {
            ForEach(content.sections) { section in
                VStack(alignment: .leading, spacing: 0) {
                    if let heading = section.heading, !heading.isEmpty {
                        Text(heading).font(.subheadline).foregroundStyle(.secondary)
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(section.tasks) { task in
                        ChecklistRow(
                            task: task, isInteractive: !content.isReadOnly && !content.isLoading, onToggle: onToggle)
                    }
                }
            }
            if content.moreCount > 0, let id = content.sourceID {
                Button(DSString.resolve("checklist.open")) { openSource(id) }
                    .font(.subheadline)
                    .frame(minHeight: 44, alignment: .leading)
                    .accessibilityIdentifier("checklist.open")
            }
            if content.isReadOnly || content.isLoading, let footer = content.readOnlyFooter {
                // While the owner looks at the note the footer is there but invisible, so the card keeps its height.
                Text(footer).font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(content.isLoading ? 0 : 1)
                    .accessibilityHidden(content.isLoading)
            }
        }
        .sensoryFeedback(.selection, trigger: content.successCount)
        .sensoryFeedback(.error, trigger: content.failureCount)
        .onChange(of: content.announcement) { _, announcement in
            if let announcement { AccessibilityNotification.Announcement(announcement.text).post() }
        }
        .accessibilityIdentifier("checklist.card")
    }
}

/// One row: the box, the task, and under them what went wrong, if anything.
struct ChecklistRow: View {
    let task: ChecklistTask
    let isInteractive: Bool
    let onToggle: (String) -> Void
    @ScaledMetric(relativeTo: .body) private var boxSize: CGFloat = 24
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Whether a tap on the row reports the task: not while a write runs, not when the task is gone, and not when
    /// the card can't be changed.
    var canTap: Bool {
        guard isInteractive else { return false }
        switch task.state {
        case .idle, .message: return true
        case .writing, .missing: return false
        }
    }

    /// One button whatever the state, so the row keeps its identity and focus while a write runs.
    ///
    /// A tap that can't do anything (a write is running, the task is gone, the card is read-only) is ignored.
    var body: some View {
        Button {
            if canTap { onToggle(task.id) }
        } label: {
            row
        }
        .buttonStyle(.plain)
        // A row is a toggle, not a button: "Rent, toggle, done". A read-only row is neither.
        .accessibilityRemoveTraits(.isButton)
        .accessibilityAddTraits(isInteractive ? .isToggle : [])
        .accessibilityIdentifier("checklist.row")
    }

    private var row: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                box
                text
            }
            if let message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
                    .padding(.leading, boxSize + Spacing.s)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(plain))
        .accessibilityValue(Text(accessibilityValue))
    }

    /// "done" or "not done", then what the row says underneath, which the row's one element would otherwise hide.
    var accessibilityValue: String {
        // While a write runs, the row says so instead of its old state, which is about to change.
        let state = DSString.resolve(
            task.state == .writing
                ? "noteblock.task.saving" : task.isDone ? "noteblock.task.done" : "noteblock.task.notDone")
        guard let message else { return state }
        return state + ". " + message
    }

    private var message: String? {
        switch task.state {
        case .message(let text), .missing(let text): text
        case .idle, .writing: nil
        }
    }

    /// The box, or a spinner of exactly its size while a write runs.
    private var box: some View {
        // The spinner is an overlay, so the box alone sets where the row's first baseline is, and the spinner sits
        // on the box's place instead of moving the row's text.
        Image(systemName: task.isDone ? "checkmark.square.fill" : "square")
            .font(.title3)
            .foregroundStyle(task.isDone ? IBColor.brandTint : Color.secondary)
            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            .opacity(task.state == .writing ? 0 : 1)
            .frame(width: boxSize, height: boxSize)
            .overlay {
                // The system spinner scales with the text size by itself, so at the larger sizes it still fills the box
                // (the largest-size snapshot shows it).
                if task.state == .writing { ProgressView().controlSize(.small) }
            }
            .accessibilityHidden(true)
    }

    private var text: Text {
        Text(styled).font(.body)
    }

    private var styled: AttributedString {
        var value = Self.withoutLinks(task.text)
        if task.isDone { value.strikethroughStyle = .single }
        return value
    }

    /// The task as styled text with no link in it: a task's text comes from a note, which anyone may have written,
    /// and a tap on a row ticks it, it never opens anything.
    static func withoutLinks(_ markdown: String) -> AttributedString {
        var value = (try? AttributedString(markdown: markdown)) ?? AttributedString(markdown)
        for run in value.runs where run.link != nil { value[run.range].link = nil }
        return value
    }

    private var plain: String { String(Self.withoutLinks(task.text).characters) }
}

#if DEBUG
    private enum ChecklistSamples {
        static let sections = [
            ChecklistSection(
                id: 0, heading: "Este mês",
                tasks: [
                    ChecklistTask(id: "a", text: "Unimed - 14", isDone: false),
                    ChecklistTask(id: "b", text: "Aluguel - 5", isDone: true),
                    ChecklistTask(id: "c", text: "**Internet** - 20", isDone: false),
                ])
        ]

        static func with(_ state: ChecklistTask.State, done: Bool = false) -> [ChecklistSection] {
            var sections = Self.sections
            sections[0].tasks[0] = ChecklistTask(id: "a", text: "Unimed - 14", isDone: done, state: state)
            return sections
        }
    }

    #Preview("Checklist: open") {
        ChecklistCard(ChecklistContent(title: "Contas mensais", sections: ChecklistSamples.sections)) { _ in }
            .padding()
    }

    #Preview("Checklist: done") {
        ChecklistCard(
            ChecklistContent(title: "Contas mensais", sections: ChecklistSamples.with(.idle, done: true))
        ) { _ in }
        .padding()
    }

    #Preview("Checklist: writing") {
        ChecklistCard(ChecklistContent(title: "Contas mensais", sections: ChecklistSamples.with(.writing))) { _ in }
            .padding()
    }

    #Preview("Checklist: the note changed") {
        ChecklistCard(
            ChecklistContent(
                title: "Contas mensais", sections: ChecklistSamples.with(.message("The note changed in Obsidian")))
        ) { _ in }
        .padding()
    }

    #Preview("Checklist: read-only, more in the note") {
        ChecklistCard(
            ChecklistContent(
                title: "Contas mensais", sections: ChecklistSamples.with(.missing("No longer in the note")),
                moreCount: 12, sourceID: "s1", isReadOnly: true,
                readOnlyFooter: "Connect Personal in Sources to change this list")
        ) { _ in }
        .padding()
    }

    #Preview("Checklist: loading") {
        ChecklistCard(
            ChecklistContent(
                title: "Contas mensais", sections: ChecklistSamples.sections,
                readOnlyFooter: "Connect Personal in Sources to change this list", isLoading: true)
        ) { _ in }
        .padding()
    }

    #Preview("Checklist: largest text, long title") {
        ChecklistCard(
            ChecklistContent(
                title: "A very long note title that keeps going on for exactly eighty characters.",
                sections: ChecklistSamples.sections)
        ) { _ in }
        .padding()
        .dynamicTypeSize(.accessibility5)
    }
#endif
