internal import Foundation

/// Finds what a link or an embed in a note points to, the way Obsidian does.
///
/// A target is a file name with or without its extension, or the end of a path. When more than one file
/// matches, the one in the note's own folder wins, then the one with the shortest path.
struct VaultLinks: Sendable {
    /// Every file in the vault that isn't hidden, as a canonical path.
    let paths: [String]
    private let byName: [String: [String]]

    init(paths: [String]) {
        self.paths = paths.sorted()
        var byName: [String: [String]] = [:]
        for path in self.paths {
            let lowered = path.lowercased()
            let base = (lowered as NSString).lastPathComponent
            byName[base, default: []].append(path)
            byName[lowered, default: []].append(path)
            if VaultFiles.isNote(base) {
                byName[String(base.dropLast(3)), default: []].append(path)
                byName[String(lowered.dropLast(3)), default: []].append(path)
            }
        }
        self.byName = byName
    }

    /// The path `target` points to from the note `note`, or `nil` when nothing in the vault matches.
    ///
    /// A heading (`#…`) or a block (`^…`) after the name is ignored here. `[[#Heading]]` points at the note itself.
    func resolve(_ target: String, from note: String) -> String? {
        var name = target
        if let hash = name.firstIndex(of: "#") { name = String(name[..<hash]) }
        if let caret = name.firstIndex(of: "^") { name = String(name[..<caret]) }
        name = VaultFiles.canonical(name.trimmingCharacters(in: .whitespaces)).lowercased()
        if name.isEmpty { return note }
        var candidates = byName[name] ?? []
        if candidates.isEmpty, name.contains("/") {
            // A partial path matches the end of a path.
            candidates = paths.filter {
                let lowered = $0.lowercased()
                return lowered.hasSuffix("/" + name) || lowered.hasSuffix("/" + name + ".md")
            }
        }
        guard !candidates.isEmpty else { return nil }
        if candidates.count == 1 { return candidates[0] }
        let folder = (note as NSString).deletingLastPathComponent
        return candidates.first { folder.isEmpty ? !$0.contains("/") : $0.hasPrefix(folder + "/") }
            ?? candidates.min { $0.count < $1.count }
    }

    /// The path a person or a model wrote for a file in the vault, or `nil`.
    ///
    /// It matches the exact path first, then ignoring case, and then as a link would.
    func path(matching text: String) -> String? {
        let canonical = VaultFiles.canonical(text.trimmingCharacters(in: .whitespaces))
        if paths.contains(canonical) { return canonical }
        let withExtension = canonical + ".md"
        if paths.contains(withExtension) { return withExtension }
        let lowered = canonical.lowercased()
        if let match = paths.first(where: { $0.lowercased() == lowered || $0.lowercased() == lowered + ".md" }) {
            return match
        }
        return resolve(canonical, from: "")
    }
}
