// Enforces the layer and import rules from AGENTS.md / docs/ARCHITECTURE.md.
//
// SwiftPM target dependencies already turn most violations into compile errors. This script also
// catches what SwiftPM can't: forbidden *Apple* frameworks per layer (for example SwiftUI in the
// Agent), and plugins importing anything but the SDK.
//
// Usage: swift scripts/check-architecture.swift        (run from the repo root; exit 1 on violations)

import Foundation

struct Rule {
    /// Directory (relative to the repo root) whose Swift files the rule applies to.
    let path: String
    /// IBuddy modules this layer may import.
    ///
    /// Any other `IBuddy*` import is a violation.
    let allowedInternal: Set<String>
    /// Non-IBuddy modules this layer must not import.
    let forbiddenExternal: Set<String>
    let reason: String
}

let appleServiceFrameworks: Set<String> = [
    "SwiftUI", "UIKit", "AppKit", "SwiftData", "EventKit", "MusicKit", "CoreLocation", "MapKit",
    "FoundationModels", "AppIntents", "WidgetKit", "Contacts", "HealthKit", "AVFoundation", "Vision",
    "NaturalLanguage", "Security", "PDFKit", "Photos", "PhotosUI",
]

let kit = "Packages/IBuddyKit/Sources"
let rules: [Rule] = [
    Rule(
        path: "\(kit)/IBuddyCore", allowedInternal: [], forbiddenExternal: appleServiceFrameworks,
        reason: "Core is pure domain: Foundation + UniformTypeIdentifiers only"),
    Rule(
        path: "\(kit)/IBuddyDesignSystem", allowedInternal: [],
        forbiddenExternal: appleServiceFrameworks.subtracting(["SwiftUI"]),
        reason: "DesignSystem depends on SwiftUI only"),
    Rule(
        path: "\(kit)/IBuddyPluginSDK", allowedInternal: ["IBuddyCore", "IBuddyDesignSystem"],
        forbiddenExternal: appleServiceFrameworks.subtracting(["SwiftUI"]),
        reason: "The SDK is a public surface of protocols and types, not implementations"),
    Rule(
        path: "\(kit)/IBuddyProviders", allowedInternal: ["IBuddyCore"],
        forbiddenExternal: appleServiceFrameworks.subtracting(["FoundationModels"]),
        reason: "Providers adapt model APIs only"),
    Rule(
        path: "\(kit)/IBuddyServices", allowedInternal: ["IBuddyCore", "IBuddyPluginSDK"],
        forbiddenExternal: ["SwiftUI", "UIKit", "AppKit"],
        reason: "Services hold no UI"),
    Rule(
        path: "\(kit)/IBuddyAgent",
        allowedInternal: ["IBuddyCore", "IBuddyPluginSDK", "IBuddyProviders", "IBuddyServices"],
        forbiddenExternal: ["SwiftUI", "UIKit", "AppKit", "WidgetKit"],
        reason: "The agent loop is UI-free so it runs identically from intents"),
    Rule(
        path: "\(kit)/IBuddyUI",
        allowedInternal: ["IBuddyAgent", "IBuddyPluginSDK", "IBuddyDesignSystem", "IBuddyServices", "IBuddyCore"],
        forbiddenExternal: ["FoundationModels"],
        reason: "Views never talk to providers directly"),
    Rule(
        path: "\(kit)/IBuddyTestSupport", allowedInternal: ["IBuddyCore", "IBuddyPluginSDK"],
        forbiddenExternal: [], reason: "Test support depends on ports only"),
    Rule(
        path: "Packages/IBuddyPlugins/Sources", allowedInternal: ["IBuddyPluginSDK"], forbiddenExternal: [],
        reason: "Plugins may import IBuddyPluginSDK only"),
    Rule(
        path: "ShareExtension", allowedInternal: ["IBuddyCore", "IBuddyServices"],
        forbiddenExternal: ["FoundationModels"],
        reason: "The share extension only copies files into the App Group (memory limits)"),
    Rule(
        path: "Widgets", allowedInternal: ["IBuddyCore", "IBuddyServices", "IBuddyDesignSystem"],
        forbiddenExternal: ["FoundationModels"],
        reason: "Widgets never run the agent (memory limits)"),
]

let importPattern = try NSRegularExpression(
    pattern:
        #"^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|package|internal|fileprivate|private)\s+)?import\s+(?:(?:struct|class|enum|protocol|func|var|let|typealias)\s+)?([A-Za-z_][A-Za-z0-9_]*)"#,
    options: [.anchorsMatchLines]
)

func swiftFiles(under path: String) -> [String] {
    guard let walker = FileManager.default.enumerator(atPath: path) else { return [] }
    return walker.compactMap { $0 as? String }
        .filter { $0.hasSuffix(".swift") && !$0.contains(".build/") }
        .map { "\(path)/\($0)" }
}

func imports(in file: String) -> [(module: String, line: Int)] {
    guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { return [] }
    var result: [(String, Int)] = []
    for (index, line) in text.components(separatedBy: .newlines).enumerated() {
        let range = NSRange(line.startIndex..., in: line)
        if let match = importPattern.firstMatch(in: line, range: range),
            let moduleRange = Range(match.range(at: 1), in: line)
        {
            result.append((String(line[moduleRange]), index + 1))
        }
    }
    return result
}

var violations: [String] = []
var checkedFiles = 0
for rule in rules {
    for file in swiftFiles(under: rule.path) {
        checkedFiles += 1
        for (module, line) in imports(in: file) {
            let isInternal = module.hasPrefix("IBuddy")
            if isInternal && !rule.allowedInternal.contains(module) {
                violations.append("\(file):\(line): imports \(module). \(rule.reason)")
            } else if !isInternal && rule.forbiddenExternal.contains(module) {
                violations.append("\(file):\(line): imports \(module). \(rule.reason)")
            }
        }
    }
}

// Code that hears the microphone keeps audio and transcripts in memory: it may not write, record or send anything.
// (spec dictation/nothing-is-sent-or-saved-while-dictating)
let microphonePaths = ["\(kit)/IBuddyServices/Dictation", "\(kit)/IBuddyUI/Dictation"]
let microphoneForbidden = [
    "AVAudioFile", "AVAudioRecorder", "FileManager", ".write(to", "createFile", "URLSession", "URLRequest",
    "import Network", "NWConnection",
]
for path in microphonePaths {
    for file in swiftFiles(under: path) {
        guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { continue }
        for (index, line) in text.components(separatedBy: .newlines).enumerated() {
            let code = line.trimmingCharacters(in: .whitespaces)
            guard !code.hasPrefix("//") else { continue }
            for symbol in microphoneForbidden where code.contains(symbol) {
                violations.append(
                    "\(file):\(index + 1): uses \(symbol). Dictation may not write, record or send audio or text")
            }
        }
    }
}

if violations.isEmpty {
    print("✔ architecture: \(checkedFiles) files respect the layer rules")
} else {
    print("✘ architecture: \(violations.count) violation(s). See AGENTS.md#layer-rules")
    violations.forEach { print("  \($0)") }
    exit(1)
}
