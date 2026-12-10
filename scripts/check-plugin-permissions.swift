#!/usr/bin/env swift
// Usage strings have to exist when the app is built, but plugins declare their needs in Swift. This
// script checks that every permission a plugin manifest declares has a matching key in App/Info.plist.
//
// Plugin manifests declare permissions with the SDK enum, e.g. `permissions: [.reminders, .location]`.
// When you add a case to `SystemPermission` in IBuddyPluginSDK, add its key(s) to the map below.
//
// Usage: swift scripts/check-plugin-permissions.swift   (exit 1 when a usage string is missing)

import Foundation

let infoPlistKeys: [String: [String]] = [
    "reminders": ["NSRemindersFullAccessUsageDescription"],
    "calendar": ["NSCalendarsFullAccessUsageDescription"],
    "calendarWriteOnly": ["NSCalendarsWriteOnlyAccessUsageDescription"],
    "location": ["NSLocationWhenInUseUsageDescription"],
    "contacts": ["NSContactsUsageDescription"],
    "photos": ["NSPhotoLibraryUsageDescription"],
    "camera": ["NSCameraUsageDescription"],
    "microphone": ["NSMicrophoneUsageDescription"],
    "speech": ["NSSpeechRecognitionUsageDescription"],
    "music": ["NSAppleMusicUsageDescription"],
    "localNetwork": ["NSLocalNetworkUsageDescription"],
]

let pluginRoot = "Packages/IBuddyPlugins/Sources"
let plistPath = "App/Info.plist"

guard FileManager.default.fileExists(atPath: pluginRoot) else {
    print("✔ plugin-permissions: no plugins yet")
    exit(0)
}

let plistKeys: Set<String> = {
    guard let data = FileManager.default.contents(atPath: plistPath),
        let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    else { return [] }
    return Set(plist.keys)
}()

let listPattern = try NSRegularExpression(pattern: #"permissions\s*:\s*\[([^\]]*)\]"#)
let casePattern = try NSRegularExpression(pattern: #"\.([A-Za-z][A-Za-z0-9]*)"#)

var problems: [String] = []
var declared = 0
let walker = FileManager.default.enumerator(atPath: pluginRoot)
while let relative = walker?.nextObject() as? String {
    guard relative.hasSuffix(".swift") else { continue }
    let file = "\(pluginRoot)/\(relative)"
    guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { continue }
    let fullRange = NSRange(text.startIndex..., in: text)
    for list in listPattern.matches(in: text, range: fullRange) {
        guard let body = Range(list.range(at: 1), in: text) else { continue }
        let bodyText = String(text[body])
        for match in casePattern.matches(in: bodyText, range: NSRange(bodyText.startIndex..., in: bodyText)) {
            guard let nameRange = Range(match.range(at: 1), in: bodyText) else { continue }
            let permission = String(bodyText[nameRange])
            declared += 1
            guard let keys = infoPlistKeys[permission] else {
                problems.append(
                    "\(file): unknown permission .\(permission). Add it to scripts/check-plugin-permissions.swift")
                continue
            }
            for key in keys where !plistKeys.contains(key) {
                problems.append("\(file): .\(permission) needs \(key) in \(plistPath)")
            }
        }
    }
}

if problems.isEmpty {
    print("✔ plugin-permissions: \(declared) declared permission(s) have usage strings")
} else {
    print("✘ plugin-permissions: \(problems.count) problem(s)")
    problems.forEach { print("  \($0)") }
    exit(1)
}
