internal import Foundation
public import IBuddyPluginSDK

/// What both tools do the same way.
enum ObsidianTools {
    /// The cap on the text `read_note` returns.
    static let readLimit = 8_000
    /// The most images `read_note` returns.
    static let imageLimit = 4

    /// What the model is told when no vault is connected, with a button to connect one.
    static func noVault() -> ToolOutput {
        .error(
            "No Obsidian vault is connected. Tell the user to connect their vault in Settings › Sources.",
            actions: [.openSources])
    }

    /// The link the model puts in its answer to cite a source, for the key `key`.
    static func link(_ key: String) -> String { "ibuddy-source://\(key)" }

    /// How the model is told to cite a source.
    static let citationRule =
        "Cite each note or file you use as ([title](link)), with the exact link given in the result, never "
        + "with https:// in front. Never invent a link. When a result says checklist_shown, the user sees those "
        + "tasks as a list they can tick: summarize them in a sentence and never repeat them as a list or a table. "
        + "Otherwise show tasks as a Markdown checklist, one \"- [ ] task\" or \"- [x] task\" line each, as the "
        + "note has them, never as a table."

    /// A date from an argument: `2026-12-20`, or a date and time.
    static func date(_ text: String?, in zone: TimeZone, endOfDay: Bool = false) -> Date? {
        guard let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        let full = ISO8601DateFormatter()
        full.timeZone = zone
        if let date = full.date(from: text) { return date }
        let day = ISO8601DateFormatter()
        day.formatOptions = [.withFullDate]
        day.timeZone = zone
        guard let start = day.date(from: String(text.prefix(10))) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return endOfDay ? calendar.date(byAdding: DateComponents(day: 1, second: -1), to: start) : start
    }

    /// The vault a call is about.
    ///
    /// With one vault connected the name is ignored: models fill in "Obsidian" or the folder's name. With several, the
    /// name matches whatever the case and the accents, and none is the first. A name that matches no vault is `nil`: a
    /// call is never moved to another vault than the one it named.
    static func vault(named name: String?, in vaults: [ObsidianVault]) -> ObsidianVault? {
        if vaults.count == 1 { return vaults.first }
        guard let name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return vaults.first }
        return vaults.first { sameName($0.name, name) }
    }

    /// Whether two vault names are the same, whatever the case and the accents.
    static func sameName(_ lhs: String, _ rhs: String) -> Bool {
        lhs.compare(rhs, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    /// Whether a vault that is connected to the plugin is registered with the retrieval service.
    ///
    /// One that isn't (its registration failed, or hasn't happened yet) has no data policy of its own there, so what is
    /// read from it stays on the device.
    static func unregistered(_ vaults: [ObsidianVault], in knowledge: any KnowledgeIndex) async -> Bool {
        let registered = Set(await knowledge.sourceIDs())
        return vaults.contains { !registered.contains($0.sourceID) }
    }

    /// A path from the model that can't be inside the vault: absolute, or going up with `..`.
    static func isOutsideVault(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") { return true }
        return trimmed.split(whereSeparator: { $0 == "/" || $0 == "\\" }).contains { $0 == ".." || $0 == "." }
    }
}
