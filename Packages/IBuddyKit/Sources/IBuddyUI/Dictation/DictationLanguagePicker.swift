internal import IBuddyCore
import SwiftUI

/// One language in the list or the quick menu.
struct DictationLanguageRow: Equatable, Identifiable {
    let language: DictationLanguage
    /// Whether it is the language in use, which is checked.
    let isCurrent: Bool
    /// Whether it needs a one-time download, which is marked.
    let needsDownload: Bool

    var id: String { language.id }
}

/// A section of the language list.
struct DictationLanguageSection: Equatable {
    enum Kind: Equatable {
        /// The languages used recently.
        case recent
        /// Every language, sorted by name.
        case all
        /// What a search found, in one flat list.
        case results
    }

    let kind: Kind
    let rows: [DictationLanguageRow]
}

extension DictationModel {
    private func row(_ language: DictationLanguage) -> DictationLanguageRow {
        DictationLanguageRow(
            language: language, isCurrent: language == currentLanguage,
            needsDownload: notInstalled.contains(language.id))
    }

    /// What the language list shows for `query`: Recent and every language, or one flat list while searching.
    ///
    /// A search matches the language's name, its own name and its code.
    func languageSections(matching query: String) -> [DictationLanguageSection] {
        let isSearching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let all = supportedLanguages.filter { $0.matches(query) }.map(row)
        if isSearching { return [DictationLanguageSection(kind: .results, rows: all)] }
        let recent = recentLanguages.map(row)
        return (recent.isEmpty ? [] : [DictationLanguageSection(kind: .recent, rows: recent)])
            + [DictationLanguageSection(kind: .all, rows: all)]
    }

    /// The languages a long-press on the mic offers: up to four recent ones, or the current one.
    var quickMenuRows: [DictationLanguageRow] {
        let recent = recentLanguages
        let languages =
            recent.isEmpty
            ? (currentLanguage.map { [$0] } ?? []) : Array(recent.prefix(DictationLanguageMemoryLimit.count))
        return languages.map(row)
    }
}

/// The list of languages dictation can use: the recent ones on top, then every language sorted by name.
///
/// It searches the language's name, its own name and its code. Languages that need a one-time download are marked.
struct DictationLanguagePicker: View {
    @Bindable var model: DictationModel
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.languageSections(matching: query), id: \.kind) { section in
                    Section(title(of: section.kind)) {
                        ForEach(section.rows) { row($0) }
                    }
                }
            }
            .searchable(text: $query, prompt: Text("dictation.picker.search", bundle: .module))
            .navigationTitle(Text("dictation.picker.title", bundle: .module))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "dictation.picker.done", bundle: .module)) {
                        model.isPickerPresented = false
                    }
                }
            }
        }
        .task { await model.refreshInstallStates() }
        .accessibilityIdentifier("dictation.picker")
    }

    private func title(of kind: DictationLanguageSection.Kind) -> String {
        switch kind {
        case .recent: String(localized: "dictation.picker.recent", bundle: .module)
        case .all: String(localized: "dictation.picker.all", bundle: .module)
        case .results: ""
        }
    }

    private func row(_ row: DictationLanguageRow) -> some View {
        let language = row.language
        return Button {
            model.select(language)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(language.displayName).foregroundStyle(.primary)
                    if language.showsNativeName {
                        Text(language.nativeName).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if row.needsDownload {
                    Label(
                        String(localized: "dictation.picker.download", bundle: .module),
                        systemImage: "arrow.down.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                if row.isCurrent {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
            }
            // The whole row is the target, not only the words.
            .contentShape(Rectangle())
        }
        // A list tints its buttons, which dims the second line below readable contrast. Rows read like the system's
        // own language lists instead: the name in the primary color, its own name in secondary, the check tinted.
        .buttonStyle(.plain)
        .accessibilityAddTraits(row.isCurrent ? .isSelected : [])
        .accessibilityIdentifier("dictation.language.\(language.id)")
    }
}

/// What a long-press on the mic shows: up to four recent languages and "More Languages…".
struct DictationQuickMenu: View {
    let model: DictationModel

    var body: some View {
        ForEach(model.quickMenuRows) { row in
            Button {
                model.select(row.language)
            } label: {
                if row.isCurrent {
                    Label(row.language.displayName, systemImage: "checkmark")
                } else {
                    Text(row.language.displayName)
                }
            }
        }
        Button(Self.moreLanguagesTitle) { model.showAllLanguages() }
    }

    /// The last item, which opens the full list.
    static var moreLanguagesTitle: String { String(localized: "dictation.picker.more", bundle: .module) }
}
