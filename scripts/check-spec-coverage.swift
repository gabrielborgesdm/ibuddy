#!/usr/bin/env swift
// TDD traceability: every OpenSpec scenario must have at least one test tagged with its identifier.
//
//   Spec:  openspec/specs/<capability>/spec.md  →  "#### Scenario: Untrusted content forces confirmation"
//   Test:  @Test(.spec("confirmations/untrusted-content-forces-confirmation"))
//
// Scenarios are read from the archived specs (openspec/specs) and from active changes
// (openspec/changes/<id>/specs/<capability>/spec.md, excluding changes/archive). Scenarios under
// "## REMOVED Requirements" in a change are skipped.
//
// The slug rule matches `SpecTrait.slug(fromTitle:)` in IBuddyTestSupport.
//
// Usage: swift scripts/check-spec-coverage.swift [--strict-orphans]   (exit 1 when scenarios are uncovered)

import Foundation

let fileManager = FileManager.default
let strictOrphans = CommandLine.arguments.contains("--strict-orphans")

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

var required: [String: String] = [:]
for spec in files(under: "openspec/specs", named: "spec.md") {
    required.merge(scenarios(inSpec: spec)) { current, _ in current }
}
for spec in files(under: "openspec/changes", named: "spec.md", skipping: ["archive/"]) {
    required.merge(scenarios(inSpec: spec)) { current, _ in current }
}

let tagPattern = try NSRegularExpression(pattern: #"\.spec\(\s*"([^"]+)"\s*\)"#)
var tagged: Set<String> = []
let testRoots = ["Packages/IBuddyKit/Tests", "Packages/IBuddyPlugins/Tests", "AppTests", "AppUITests"]
for root in testRoots {
    for file in files(under: root, named: ".swift") {
        guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { continue }
        let range = NSRange(text.startIndex..., in: text)
        for match in tagPattern.matches(in: text, range: range) {
            if let idRange = Range(match.range(at: 1), in: text) { tagged.insert(String(text[idRange])) }
        }
    }
}

let missing = required.keys.filter { !tagged.contains($0) }.sorted()
let orphans = tagged.subtracting(required.keys).sorted()

if required.isEmpty {
    print("✔ spec-coverage: no scenarios yet (openspec/ is empty or missing)")
} else if missing.isEmpty {
    print("✔ spec-coverage: all \(required.count) scenario(s) have a tagged test")
} else {
    print("✘ spec-coverage: \(missing.count) of \(required.count) scenario(s) have no test tagged .spec(\"…\")")
    for id in missing { print("  \(required[id] ?? ""): \(id)") }
}

if !orphans.isEmpty {
    print("\(strictOrphans ? "✘" : "⚠") spec-coverage: \(orphans.count) tag(s) match no scenario (renamed or removed?)")
    for id in orphans { print("  \(id)") }
}

if !missing.isEmpty || (strictOrphans && !orphans.isEmpty) { exit(1) }
