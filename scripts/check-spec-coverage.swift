// TDD traceability: every OpenSpec scenario must have at least one test tagged with its identifier.
//
//   Spec:  openspec/specs/<capability>/spec.md  →  "#### Scenario: Untrusted content forces confirmation"
//   Test:  @Test(.spec("confirmations/untrusted-content-forces-confirmation"))
//
// What is enforced (exit 1 when a scenario has no tagged test):
//   - archived specs (openspec/specs) — always;
//   - an active change (openspec/changes/<id>, not archive/) once every task in its tasks.md is checked;
//   - any change named with --change <id> (used by the change's Definition of Done).
// Other active changes are in progress: they are only reported (e.g. "12/111 covered"), so proposal-only
// PRs and partially applied branches don't fail CI. Scenarios under "## REMOVED Requirements" are skipped.
//
// A scenario only a person can judge (how a screen reads, what the on-device model says) may instead be listed in
// openspec/manual-checks.txt, one line per scenario: `<capability>/<slug>  <who> on <device>, <YYYY-MM-DD>`, written
// after the person tried it and said it works (ADR 0021). Lines starting with # are comments.
//
// The slug rule matches `SpecTrait.slug(fromTitle:)` in IBuddyTestSupport.
//
// Usage: swift scripts/check-spec-coverage.swift [--change <id>]... [--strict-orphans]

import Foundation

let fileManager = FileManager.default
let arguments = CommandLine.arguments
let strictOrphans = arguments.contains("--strict-orphans")
let forcedChanges: Set<String> = Set(
    arguments.indices.compactMap { index in
        arguments[index] == "--change" && index + 1 < arguments.count ? arguments[index + 1] : nil
    })

func slug(_ title: String) -> String {
    var out = ""
    var pendingDash = false
    for scalar in title.lowercased().unicodeScalars {
        if scalar.isASCII && CharacterSet.alphanumerics.contains(scalar) {
            if pendingDash && !out.isEmpty { out.append("-") }
            out.unicodeScalars.append(scalar)
            pendingDash = false
        } else {
            pendingDash = true
        }
    }
    return out
}

func files(under root: String, named suffix: String, skipping skip: [String] = []) -> [String] {
    guard let walker = fileManager.enumerator(atPath: root) else { return [] }
    return walker.compactMap { $0 as? String }
        .filter { $0.hasSuffix(suffix) && !skip.contains(where: $0.contains) }
        .map { "\(root)/\($0)" }
}

/// Returns `capability/slug` → "file:line" for every scenario in a spec file.
func scenarios(inSpec path: String) -> [String: String] {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [:] }
    let capability = URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent
    var result: [String: String] = [:]
    var inRemovedSection = false
    for (index, line) in text.components(separatedBy: .newlines).enumerated() {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("## ") {
            inRemovedSection = trimmed.uppercased().contains("REMOVED")
        }
        guard !inRemovedSection, trimmed.hasPrefix("#### Scenario:") else { continue }
        let title = String(trimmed.dropFirst("#### Scenario:".count))
        result["\(capability)/\(slug(title))"] = "\(path):\(index + 1)"
    }
    return result
}

/// A change is finished when its tasks.md has at least one task and none left unchecked.
func isFinished(change: String) -> Bool {
    guard let text = try? String(contentsOfFile: "openspec/changes/\(change)/tasks.md", encoding: .utf8) else {
        return false
    }
    let boxes = text.components(separatedBy: .newlines)
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { $0.hasPrefix("- [") }
    let done = boxes.filter { $0.range(of: #"^- \[\s*[xX]\s*\]"#, options: .regularExpression) != nil }
    return !boxes.isEmpty && boxes.count == done.count
}

var required: [String: String] = [:]
var inProgress: [String: [String: String]] = [:]
for spec in files(under: "openspec/specs", named: "spec.md") {
    required.merge(scenarios(inSpec: spec)) { current, _ in current }
}
for spec in files(under: "openspec/changes", named: "spec.md", skipping: ["archive/"]) {
    let change = spec.dropFirst("openspec/changes/".count).split(separator: "/").first.map(String.init) ?? ""
    if forcedChanges.contains(change) || isFinished(change: change) {
        required.merge(scenarios(inSpec: spec)) { current, _ in current }
    } else {
        inProgress[change, default: [:]].merge(scenarios(inSpec: spec)) { current, _ in current }
    }
}
let unknownChanges = forcedChanges.filter { !fileManager.fileExists(atPath: "openspec/changes/\($0)") }
if !unknownChanges.isEmpty {
    print("✘ spec-coverage: unknown change(s): \(unknownChanges.sorted().joined(separator: ", "))")
    exit(1)
}

let tagPattern = try NSRegularExpression(pattern: #"\.spec\(\s*"([^"]+)"\s*\)"#)
var tagged: Set<String> = []
let testRoots = [
    "Packages/IBuddyKit/Tests", "Packages/IBuddyPlugins/Tests", "AppTests", "UITests", "Evals",
]
for root in testRoots {
    for file in files(under: root, named: ".swift") {
        guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { continue }
        let range = NSRange(text.startIndex..., in: text)
        for match in tagPattern.matches(in: text, range: range) {
            if let idRange = Range(match.range(at: 1), in: text) { tagged.insert(String(text[idRange])) }
        }
    }
}

var checkedByHand: Set<String> = []
if let text = try? String(contentsOfFile: "openspec/manual-checks.txt", encoding: .utf8) {
    for line in text.components(separatedBy: .newlines) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), let id = trimmed.split(separator: " ").first else { continue }
        checkedByHand.insert(String(id))
    }
}

let missing = required.keys.filter { !tagged.contains($0) && !checkedByHand.contains($0) }.sorted()
let allKnown = inProgress.values.reduce(into: Set(required.keys)) { $0.formUnion($1.keys) }
let orphans = tagged.union(checkedByHand).subtracting(allKnown).sorted()

for (change, ids) in inProgress.sorted(by: { $0.key < $1.key }) {
    let covered = ids.keys.filter(tagged.contains).count
    print(
        "… spec-coverage: change '\(change)' in progress: \(covered)/\(ids.count) scenario(s) tagged (enforced when finished)"
    )
}

if required.isEmpty {
    print("✔ spec-coverage: no enforced scenarios yet")
} else if missing.isEmpty {
    let byHand = required.keys.filter { checkedByHand.contains($0) && !tagged.contains($0) }.count
    print("✔ spec-coverage: all \(required.count) scenario(s) have a tagged test or a check by hand (\(byHand))")
} else {
    print("✘ spec-coverage: \(missing.count) of \(required.count) scenario(s) have no test tagged .spec(\"…\")")
    for id in missing { print("  \(required[id] ?? ""): \(id)") }
}

if !orphans.isEmpty {
    print("\(strictOrphans ? "✘" : "⚠") spec-coverage: \(orphans.count) tag(s) match no scenario (renamed or removed?)")
    for id in orphans { print("  \(id)") }
}

if !missing.isEmpty || (strictOrphans && !orphans.isEmpty) { exit(1) }
