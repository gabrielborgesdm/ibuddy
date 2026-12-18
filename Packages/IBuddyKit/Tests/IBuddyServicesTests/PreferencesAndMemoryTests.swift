import Foundation
import IBuddyCore
import IBuddyTestSupport
import Testing

@testable import IBuddyServices

/// A throwaway defaults suite, removed when the test ends.
private struct TemporaryDefaults {
    let name = "tests.\(UUID().uuidString)"
    var defaults: UserDefaults { UserDefaults(suiteName: name) ?? UserDefaults() }
    func remove() { UserDefaults().removePersistentDomain(forName: name) }
}

@Suite("User memory")
struct UserMemoryTests {
    @Test(.spec("user-memory/set-home-city"))
    func setHomeCity() {
        let suite = TemporaryDefaults()
        defer { suite.remove() }

        UserMemory(defaults: suite.defaults).setHomeCity("Lisbon")

        let relaunched = UserMemory(defaults: suite.defaults)
        #expect(relaunched.profile.homeCity == "Lisbon")
    }

    @Test(.spec("user-memory/clear-a-fact"))
    func clearAFact() {
        let suite = TemporaryDefaults()
        defer { suite.remove() }
        let memory = UserMemory(defaults: suite.defaults)
        memory.setHomeCity("Lisbon")
        memory.setName("Gabriel")

        memory.setHomeCity(nil)

        #expect(memory.profile.homeCity == nil)
        #expect(UserMemory(defaults: suite.defaults).profile.homeCity == nil)
        #expect(!suite.defaults.dictionaryRepresentation().keys.contains { $0.hasSuffix("homeCity") })
        #expect(memory.profile.name == "Gabriel", "Other facts are untouched")
    }

    @Test("blank text clears a fact and surrounding spaces are trimmed")
    func blankClears() {
        let suite = TemporaryDefaults()
        defer { suite.remove() }
        let memory = UserMemory(defaults: suite.defaults)
        memory.setName("  Gabriel  ")
        #expect(memory.profile.name == "Gabriel")
        memory.setName("   ")
        #expect(memory.profile.name == nil)
        #expect(memory.profile.isEmpty)
        #expect(!UserProfile(name: "A").isEmpty)
    }
}

@Suite("User preferences")
struct UserPreferencesTests {
    @Test("the always-allow set is keyed by tool id and survives a relaunch")
    func alwaysAllow() {
        let suite = TemporaryDefaults()
        defer { suite.remove() }
        let add = ToolID(pluginID: "ibuddy.reminders", toolName: "add_reminder")
        let other = ToolID(pluginID: "ibuddy.notes", toolName: "add_reminder")
        let preferences = UserPreferences(defaults: suite.defaults)
        #expect(preferences.alwaysAllowedTools.isEmpty)

        preferences.setAlwaysAllowed(true, for: add)
        preferences.setAlwaysAllowed(true, for: other)
        preferences.setAlwaysAllowed(false, for: other)

        #expect(UserPreferences(defaults: suite.defaults).alwaysAllowedTools == [add])
    }

    @Test("changes made at the same time are all kept")
    func concurrentChangesAreAllKept() async {
        let suite = TemporaryDefaults()
        defer { suite.remove() }
        let preferences = UserPreferences(defaults: suite.defaults)
        let count = 200

        await withTaskGroup(of: Void.self) { group in
            for index in 0..<count {
                group.addTask { preferences.setPluginEnabled(false, pluginID: "plugin.\(index)") }
                group.addTask {
                    preferences.setAlwaysAllowed(true, for: ToolID(pluginID: "plugin", toolName: "tool\(index)"))
                }
            }
        }

        #expect((0..<count).allSatisfy { !preferences.isPluginEnabled("plugin.\($0)") })
        #expect(preferences.alwaysAllowedTools.count == count)
    }

    @Test("dictation languages chosen at the same time are all kept")
    func concurrentDictationLanguagesAreAllKept() async {
        for _ in 0..<50 {
            let suite = TemporaryDefaults()
            defer { suite.remove() }
            let preferences = UserPreferences(defaults: suite.defaults)
            let identifiers = ["en-US", "pt-BR", "ja-JP", "es-MX"]

            await withTaskGroup(of: Void.self) { group in
                for identifier in identifiers {
                    group.addTask { preferences.useDictationLocale(identifier) }
                }
            }

            #expect(Set(preferences.recentDictationLocales) == Set(identifiers))
        }
    }

    @Test(.spec("dictation/recent-languages-keep-the-last-four"))
    func recentDictationLanguagesKeepTheLastFour() {
        let suite = TemporaryDefaults()
        defer { suite.remove() }
        let preferences = UserPreferences(defaults: suite.defaults)

        for identifier in ["en-US", "pt-BR", "es-MX", "fr-FR", "ja-JP"] { preferences.useDictationLocale(identifier) }

        let relaunched = UserPreferences(defaults: suite.defaults)
        #expect(relaunched.recentDictationLocales == ["ja-JP", "fr-FR", "es-MX", "pt-BR"], "Most recent first")
    }

    @Test("a dictation language used again moves to the front and is listed once")
    func repeatedDictationLanguageMovesToTheFront() {
        let suite = TemporaryDefaults()
        defer { suite.remove() }
        let preferences = UserPreferences(defaults: suite.defaults)

        for identifier in ["en-US", "pt-BR", "es-MX", "en-US"] { preferences.useDictationLocale(identifier) }

        #expect(preferences.recentDictationLocales == ["en-US", "es-MX", "pt-BR"])
    }

    @Test("a dictation language is forgotten without touching the others")
    func forgettingADictationLanguage() {
        let suite = TemporaryDefaults()
        defer { suite.remove() }
        let preferences = UserPreferences(defaults: suite.defaults)
        preferences.useDictationLocale("en-US")
        preferences.useDictationLocale("pt-BR")
        preferences.forgetDictationLocale("en-US")
        #expect(UserPreferences(defaults: suite.defaults).recentDictationLocales == ["pt-BR"])
    }

    @Test("plugins are enabled until the user turns them off")
    func pluginEnablement() {
        let suite = TemporaryDefaults()
        defer { suite.remove() }
        let preferences = UserPreferences(defaults: suite.defaults)
        #expect(preferences.isPluginEnabled("ibuddy.reminders"))

        preferences.setPluginEnabled(false, pluginID: "ibuddy.reminders")

        let relaunched = UserPreferences(defaults: suite.defaults)
        #expect(!relaunched.isPluginEnabled("ibuddy.reminders"))
        #expect(relaunched.isPluginEnabled("ibuddy.notes"))
        relaunched.setPluginEnabled(true, pluginID: "ibuddy.reminders")
        #expect(relaunched.isPluginEnabled("ibuddy.reminders"))
    }

    @Test("the routing mode defaults to the preferred model only, persists, and a stored mode is read unchanged")
    func routingMode() {
        let suite = TemporaryDefaults()
        defer { suite.remove() }
        let preferences = UserPreferences(defaults: suite.defaults)
        #expect(preferences.routingMode == .userDefault)
        #expect(RoutingMode.allCases.first == .userDefault, "The picker lists it first")
        preferences.routingMode = .fallbackChain
        #expect(UserPreferences(defaults: suite.defaults).routingMode == .fallbackChain)
        preferences.routingMode = .onDeviceOnly
        #expect(UserPreferences(defaults: suite.defaults).routingMode == .onDeviceOnly)
    }

    @Test("the default provider is unset until chosen, and can be cleared")
    func defaultProvider() {
        let suite = TemporaryDefaults()
        defer { suite.remove() }
        let preferences = UserPreferences(defaults: suite.defaults)
        #expect(preferences.defaultProviderID == nil)
        preferences.defaultProviderID = "openai.compatible"
        #expect(UserPreferences(defaults: suite.defaults).defaultProviderID == "openai.compatible")
        preferences.defaultProviderID = nil
        #expect(UserPreferences(defaults: suite.defaults).defaultProviderID == nil)
    }

    @Test("memory may go to the cloud by default, and the choice persists")
    func memoryCloudConsent() {
        let suite = TemporaryDefaults()
        defer { suite.remove() }
        let preferences = UserPreferences(defaults: suite.defaults)
        #expect(preferences.memoryCloudConsent)
        preferences.memoryCloudConsent = false
        #expect(!UserPreferences(defaults: suite.defaults).memoryCloudConsent)
    }
}
