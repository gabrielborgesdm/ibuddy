public import SwiftUI

/// What a source's row in Settings › Sources shows.
public struct SourceStatusContent: Sendable, Hashable {
    /// Whether the row shows progress, and which kind.
    public enum Progress: Sendable, Hashable {
        case none
        /// Work with no known end, such as preparing the search model.
        case indeterminate
        /// `done` of `total`, in whatever the status text counts (files, megabytes).
        case determinate(done: Double, total: Double)
    }

    /// The source's name, such as the vault's.
    public var name: String
    /// What it is doing, such as "Indexing 40 of 338 files" or "Updated 5 min ago · 163 notes".
    public var status: String
    public var progress: Progress
    /// Whether the status is a problem, shown with a warning symbol.
    public var isProblem: Bool

    /// What VoiceOver reads when the row is focused: the name, then the status as its value.
    public var spoken: String { "\(name), \(status)" }

    /// Creates the content.
    public init(name: String, status: String, progress: Progress = .none, isProblem: Bool = false) {
        self.name = name
        self.status = status
        self.progress = progress
        self.isProblem = isProblem
    }
}

/// A source in Settings: its name, then what it is doing, with a bar when it has progress.
///
/// VoiceOver reads the row as one element, the name and then the status as its value. Progress advancing is not
/// announced: it is read when the row is focused. The text is never cut off, at any size.
public struct SourceStatusRow: View {
    private let content: SourceStatusContent

    /// Creates the row.
    public init(_ content: SourceStatusContent) { self.content = content }

    public var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(content.name).font(.body)
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                if content.isProblem {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(IBColor.warning).accessibilityHidden(
                        true)
                }
                Text(content.status).font(.subheadline).foregroundStyle(.secondary)
            }
            switch content.progress {
            case .none: EmptyView()
            case .indeterminate: ProgressView().progressViewStyle(.linear).accessibilityHidden(true)
            case .determinate(let done, let total):
                ProgressView(value: min(done, max(total, 1)), total: max(total, 1)).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(content.name))
        .accessibilityValue(Text(content.status))
        .accessibilityIdentifier("source.status.row")
    }
}

#if DEBUG
    #Preview("Source status") {
        List {
            SourceStatusRow(
                SourceStatusContent(
                    name: "Personal", status: "Indexing 40 of 338 files", progress: .determinate(done: 40, total: 338)))
            SourceStatusRow(
                SourceStatusContent(name: "Personal", status: "Updated 5 min ago · 163 notes, 25 PDFs, 150 images"))
            SourceStatusRow(SourceStatusContent(name: "Personal", status: "Can't open Personal", isProblem: true))
            SourceStatusRow(
                SourceStatusContent(
                    name: String(repeating: "A long vault name ", count: 5).prefix(80).description,
                    status: "Indexing 40 of 338 files", progress: .determinate(done: 40, total: 338)))
        }
    }

    #Preview("Source status: largest text, dark") {
        List {
            SourceStatusRow(
                SourceStatusContent(
                    name: String(repeating: "A long vault name ", count: 5).prefix(80).description,
                    status: "Indexing 40 of 338 files", progress: .determinate(done: 40, total: 338)))
            SourceStatusRow(
                SourceStatusContent(name: "Personal", status: "Preparing the search model…", progress: .indeterminate))
        }
        .dynamicTypeSize(.accessibility5)
        .preferredColorScheme(.dark)
    }
#endif
