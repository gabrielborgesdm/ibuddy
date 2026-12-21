public import Foundation
public import Observation
internal import SwiftUI

/// The undo and redo history of a text, kept as whole texts.
///
/// A run of typing is one step, and a pause starts a new one. A toolbar edit is always a step of its own. It is a plain
/// value, so it can be tested without a view.
struct MarkdownEditHistory: Equatable {
    private(set) var past: [String] = []
    private(set) var future: [String] = []
    private var lastTypedAt = Date.distantPast

    /// How long a pause in typing starts a new undo step.
    static let pause: TimeInterval = 1
    /// The most steps kept.
    static let limit = 100

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    /// The user typed: `previous` is the text before.
    ///
    /// It becomes a step unless the typing goes on from a moment ago.
    mutating func recordTyping(from previous: String, at now: Date) {
        if now.timeIntervalSince(lastTypedAt) > Self.pause { push(previous) }
        lastTypedAt = now
        future.removeAll()
    }

    /// An edit that is a step of its own, such as a toolbar button.
    mutating func recordEdit(from previous: String) {
        push(previous)
        lastTypedAt = .distantPast
        future.removeAll()
    }

    /// The text to go back to, with `current` kept for redo.
    mutating func undo(from current: String) -> String? {
        guard let previous = past.popLast() else { return nil }
        future.append(current)
        lastTypedAt = .distantPast
        return previous
    }

    /// The text to go forward to, with `current` kept for undo.
    mutating func redo(from current: String) -> String? {
        guard let next = future.popLast() else { return nil }
        past.append(current)
        lastTypedAt = .distantPast
        return next
    }

    private mutating func push(_ text: String) {
        if past.last != text { past.append(text) }
        if past.count > Self.limit { past.removeFirst() }
    }
}

/// What the Markdown editor edits: the text with its syntax styled, the selection, and the undo history.
///
/// It is owned above the Markdown / Formatted switch, so switching and coming back keeps the history and the
/// selection. Undo and redo put the cursor at the first character that changed, where the user will look.
@MainActor @Observable
final class MarkdownEditorModel {
    /// The text with its Markdown styled.
    ///
    /// The editor's `TextEditor` is bound to it.
    var attributed: AttributedString
    /// The editor's selection.
    var selection: AttributedTextSelection
    private var history = MarkdownEditHistory()
    /// The text as it was after the last change this model saw, to tell typing from its own restyling.
    private var lastText: String

    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }

    /// The plain Markdown.
    var text: String { String(attributed.characters) }

    init(text: String) {
        let styled = MarkdownSyntaxStyler.styled(text)
        attributed = styled
        selection = AttributedTextSelection(insertionPoint: styled.endIndex)
        lastText = text
    }

    // MARK: Selection

    /// The selected range, in UTF-16 units of ``text``.
    ///
    /// The cursor at the end of the text when nothing is selected.
    var selectedRange: NSRange {
        let end = NSRange(location: (text as NSString).length, length: 0)
        switch selection.indices(in: attributed) {
        case .insertionPoint(let point): return NSRange(point..<point, in: attributed)
        case .ranges(let ranges):
            guard let first = ranges.ranges.first else { return end }
            return NSRange(first, in: attributed)
        }
    }

    /// Selects `range`, clamped to the text.
    func select(_ range: NSRange) {
        let length = (text as NSString).length
        let location = min(max(0, range.location), length)
        let clamped = NSRange(location: location, length: min(max(0, range.length), length - location))
        guard let bounds = Range(clamped, in: attributed) else { return }
        selection =
            clamped.length == 0
            ? AttributedTextSelection(insertionPoint: bounds.lowerBound) : AttributedTextSelection(range: bounds)
    }

    // MARK: Changes

    /// The editor changed `attributed`: styles the text again, and keeps a step of undo when the characters changed.
    ///
    /// The change the styling itself makes comes back here too, and is ignored.
    func textDidChange(now: Date = Date()) {
        let new = text
        guard new != lastText else { return }
        history.recordTyping(from: lastText, at: now)
        lastText = new
        attributed.transform(updating: &selection) { MarkdownSyntaxStyler.style(&$0) }
    }

    /// Applies a toolbar format to the selection, as one undoable step.
    func apply(_ format: MarkdownFormat) {
        let before = text
        let edit = MarkdownFormatting.edit(format, in: before, selection: selectedRange)
        let updated = (before as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        history.recordEdit(from: before)
        replace(with: updated, selecting: edit.selection)
    }

    /// Goes back one step, with the cursor at the first character that changed.
    func undo() {
        let current = text
        guard let previous = history.undo(from: current) else { return }
        replace(with: previous, selecting: Self.firstChange(between: current, and: previous))
    }

    /// Goes forward one step, with the cursor at the first character that changed.
    func redo() {
        let current = text
        guard let next = history.redo(from: current) else { return }
        replace(with: next, selecting: Self.firstChange(between: current, and: next))
    }

    private func replace(with new: String, selecting range: NSRange) {
        attributed = MarkdownSyntaxStyler.styled(new)
        lastText = new
        select(range)
    }

    /// An empty selection at the first character where `old` and `new` differ, in UTF-16 units of `new`.
    static func firstChange(between old: String, and new: String) -> NSRange {
        var location = 0
        for (left, right) in zip(old, new) {
            guard left == right else { break }
            location += right.utf16.count
        }
        return NSRange(location: location, length: 0)
    }
}
