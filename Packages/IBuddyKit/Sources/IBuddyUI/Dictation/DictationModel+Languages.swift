internal import Foundation
internal import IBuddyCore
internal import IBuddyDesignSystem
internal import IBuddyPluginSDK

// MARK: - Languages and the transcript

extension DictationModel {
    // MARK: Loading

    /// Finds out whether the device can dictate, which languages it supports and which one to use.
    ///
    /// Call it when the screen appears.
    public func load() async {
        guard phase == .unavailable || phase == .idle else { return }
        guard await service.isAvailable else {
            phase = .unavailable
            return
        }
        await loadSupportedLanguages()
        resolveCurrentLanguage()
        if phase == .unavailable { phase = .idle }
    }

    /// Finds out which languages still need a download.
    ///
    /// Call it when the language list appears.
    public func refreshInstallStates() async {
        var missing = Set<String>()
        for language in supportedLanguages where await service.installState(of: language) == .notInstalled {
            missing.insert(language.id)
        }
        notInstalled = missing
    }

    func loadSupportedLanguages() async {
        supportedLanguages = await service.supportedLanguages().sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    /// Works out the recent languages and the one to use now, from what the device supports.
    func resolveCurrentLanguage() {
        let byID = Dictionary(supportedLanguages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A saved language the device doesn't support any more is dropped without a word.
        for identifier in memory.recentDictationLocales where byID[identifier] == nil {
            memory.forgetDictationLocale(identifier)
        }
        recentLanguages = memory.recentDictationLocales.compactMap { byID[$0] }
        currentLanguage = recentLanguages.first ?? defaultLanguage(in: supportedLanguages)
    }

    /// The first of the keyboard's language, the preferred languages in order, and English (United States) that
    /// the device supports.
    func defaultLanguage(in supported: [DictationLanguage]) -> DictationLanguage? {
        let candidates = [keyboardLanguage()].compactMap { $0 } + preferredLanguages + ["en-US"]
        for candidate in candidates {
            if let match = Self.match(candidate, in: supported) { return match }
        }
        return nil
    }

    static func match(_ identifier: String, in supported: [DictationLanguage]) -> DictationLanguage? {
        let wanted = Locale(identifier: identifier)
        if let exact = supported.first(where: {
            $0.id.caseInsensitiveCompare(wanted.identifier(.bcp47)) == .orderedSame
        }) {
            return exact
        }
        let code = wanted.language.languageCode
        guard let code else { return nil }
        let sameLanguage = supported.filter { $0.locale.language.languageCode == code }
        if let region = wanted.region, let sameRegion = sameLanguage.first(where: { $0.locale.region == region }) {
            return sameRegion
        }
        return wanted.region == nil ? sameLanguage.min { $0.id < $1.id } : nil
    }

    // MARK: What the composer shows

    /// What the composer shows for the draft and the words heard so far.
    var transcript: ComposerDictation.Text {
        let draft = chat.draft
        let locale = currentLanguage?.locale ?? .current
        let range = indices(of: insertion, in: draft)
        let settled = DictationInsertion.join(text: draft, range: range, insert: committed, locale: locale)
        let leading = String(settled.text[..<settled.cursor])
        let trailing = String(settled.text[settled.cursor...])
        guard !tail.isEmpty else { return ComposerDictation.Text(leading: leading, trailing: trailing) }
        let withTail = DictationInsertion.join(
            text: settled.text, range: settled.cursor..<settled.cursor, insert: tail, locale: locale)
        let characters = Array(withTail.text)
        let provisional = String(characters[leading.count..<(characters.count - trailing.count)])
        return ComposerDictation.Text(leading: leading, provisional: provisional, trailing: trailing)
    }
}
