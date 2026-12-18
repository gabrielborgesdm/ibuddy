import Foundation
import IBuddyTestSupport
import Testing

/// Apple requires an app to declare why it uses certain system APIs, and what data it collects.
///
/// These tests read the app's `PrivacyInfo.xcprivacy` and the sources, so a new use of such an API can't ship
/// without its declaration. Xcode's privacy report on an archive is still checked by hand before release.
@Suite("Privacy manifest")
struct PrivacyManifestTests {
    private static var root: URL {
        var url = URL(fileURLWithPath: #filePath)
        while url.path != "/", !FileManager.default.fileExists(atPath: url.appending(path: "AGENTS.md").path) {
            url.deleteLastPathComponent()
        }
        return url
    }

    private func manifest() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.root.appending(path: "App/PrivacyInfo.xcprivacy"))
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    /// The source files that ship in the app.
    private func sources() throws -> [(path: String, text: String)] {
        let manager = FileManager.default
        var found: [(String, String)] = []
        for folder in ["App", "Shared", "Widgets", "Packages/IBuddyKit/Sources", "Packages/IBuddyPlugins/Sources"] {
            let base = Self.root.appending(path: folder)
            guard let walker = manager.enumerator(at: base, includingPropertiesForKeys: nil) else { continue }
            for case let file as URL in walker where file.pathExtension == "swift" {
                // The mock provider and fakes are debug-only, but the scan treats everything as shipped.
                found.append((file.path, try String(contentsOf: file, encoding: .utf8)))
            }
        }
        return found
    }

    /// What the app's code uses, by the category Apple asks about.
    private static let usages: [String: [String]] = [
        "NSPrivacyAccessedAPICategoryUserDefaults": ["UserDefaults"],
        "NSPrivacyAccessedAPICategoryFileTimestamp": [
            "modificationDate", "creationDate", "contentModificationDateKey", "creationDateKey", "attributesOfItem",
            "NSFileModificationDate", "NSFileCreationDate",
        ],
        "NSPrivacyAccessedAPICategorySystemBootTime": ["systemUptime", "mach_absolute_time", "kern.boottime"],
        "NSPrivacyAccessedAPICategoryDiskSpace": [
            "volumeAvailableCapacity", "systemFreeSize", "systemSize", "volumeTotalCapacity",
        ],
        "NSPrivacyAccessedAPICategoryActiveKeyboards": ["activeInputModes"],
    ]

    @Test("the app does not track and collects no data")
    func noTrackingNoCollection() throws {
        let manifest = try manifest()
        #expect(manifest["NSPrivacyTracking"] as? Bool == false)
        #expect((manifest["NSPrivacyTrackingDomains"] as? [Any])?.isEmpty == true)
        #expect((manifest["NSPrivacyCollectedDataTypes"] as? [Any])?.isEmpty == true)
    }

    @Test("every required-reason API the code uses is declared with a reason")
    func usedAPIsAreDeclared() throws {
        var declared: [String: [String]] = [:]
        for entry in (try manifest())["NSPrivacyAccessedAPITypes"] as? [[String: Any]] ?? [] {
            guard let category = entry["NSPrivacyAccessedAPIType"] as? String else { continue }
            declared[category] = entry["NSPrivacyAccessedAPITypeReasons"] as? [String] ?? []
        }
        let code = try sources().filter { !$0.path.contains("/IBuddyTestSupport/") }

        var undeclared: [String] = []
        for (category, symbols) in Self.usages {
            let used = code.contains { source in symbols.contains { source.text.contains($0) } }
            if used, declared[category]?.isEmpty != false { undeclared.append(category) }
        }
        #expect(undeclared.isEmpty, "Declare a reason for: \(undeclared.sorted().joined(separator: ", "))")
        #expect(declared["NSPrivacyAccessedAPICategoryUserDefaults"]?.contains("1C8F.1") == true, "App Group defaults")
    }
}
