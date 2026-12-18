import Foundation
import IBuddyCore
import IBuddyTestSupport
import SwiftUI
import Testing

@testable import IBuddyUI

private func language(_ identifier: String) -> DictationLanguage { DictationLanguage(identifier: identifier) }

/// The language list and the quick menu on the mic.
@Suite("Dictation: language list")
@MainActor
struct DictationPickerTests {
    @Test(.spec("dictation/quick-menu-on-long-press"))
    func quickMenuOnLongPress() async {
        let rig = DictationRig(remembered: ["en-US", "pt-BR", "es-MX", "fr-FR", "ja-JP"])
        await rig.model.load()

        let rows = rig.model.quickMenuRows

        #expect(rows.map(\.language.id) == ["en-US", "pt-BR", "es-MX", "fr-FR"], "Up to four recent languages")
        #expect(rows.filter(\.isCurrent).map(\.language.id) == ["en-US"], "The current one is checked")
        #expect(DictationQuickMenu.moreLanguagesTitle == "More Languages…")
        #expect(!rig.model.isPickerPresented)
        rig.model.showAllLanguages()
        #expect(rig.model.isPickerPresented, "More Languages… opens the full list")
    }

    @Test("with no recent language the quick menu offers the current one")
    func quickMenuWithoutRecentLanguages() async {
        let rig = DictationRig(remembered: [], preferredLanguages: ["pt-BR"])
        await rig.model.load()

        #expect(rig.model.quickMenuRows.map(\.language.id) == ["pt-BR"])
    }

    @Test(.spec("dictation/search-the-language-list"))
    func searchTheLanguageList() async throws {
        let rig = DictationRig(remembered: ["en-US", "fr-FR"])
        await rig.model.load()
        #expect(rig.model.languageSections(matching: "").map(\.kind) == [.recent, .all])

        for query in ["pt-BR", "Portuguese", "Português", "portugues"] {
            let sections = rig.model.languageSections(matching: query)
            #expect(sections.map(\.kind) == [.results], "One flat list, with Recent hidden, for \(query)")
            let ids = try #require(sections.first).rows.map(\.language.id)
            #expect(ids.contains("pt-BR"), "\(query) finds Portuguese (Brazil)")
            #expect(ids.allSatisfy { $0.hasPrefix("pt") }, "\(query) finds only Portuguese")
        }
        #expect(try #require(rig.model.languageSections(matching: "pt-BR").first).rows.map(\.language.id) == ["pt-BR"])
    }

    @Test(.spec("dictation/languages-needing-a-download-are-marked"))
    func languagesNeedingADownloadAreMarked() async throws {
        let rig = DictationRig(service: FakeDictationService(installStates: ["ar-SA": .notInstalled]))
        await rig.model.load()

        await rig.model.refreshInstallStates()

        let all = try #require(rig.model.languageSections(matching: "").first { $0.kind == .all })
        #expect(all.rows.filter(\.needsDownload).map(\.language.id) == ["ar-SA"], "Only Arabic is marked")
        #expect(all.rows.count == FakeDictationService.sampleLanguages.count)
    }

    #if os(iOS)
        // Lists only lay out inside a real iOS scene, so these snapshots are iOS-only.

        @Test("the language list and the chat screen while listening, in light and dark at both text sizes")
        func snapshots() async {
            let rig = DictationRig(
                service: FakeDictationService(installStates: ["ar-SA": .notInstalled]),
                remembered: ["en-GB", "pt-BR"])
            await rig.model.load()
            await rig.model.refreshInstallStates()
            snapshot(DictationLanguagePicker(model: rig.model), named: "dictation-picker")

            await rig.startListening()
            await rig.hear(.settled("Call Ana"))
            await rig.hear(.provisional("and tell her I'm late"))
            snapshot(
                ChatView(model: rig.chat, dictation: rig.model).environment(\._accessibilityReduceMotion, true)
                    .environment(\.ibForceOpaqueSurfaces, true),
                named: "chat-dictating")
        }

        private func snapshot(_ screen: some View, named name: String) {
            for (variant, scheme, size) in [
                ("light", ColorScheme.light, DynamicTypeSize.large), ("dark", .dark, .large),
                ("light-ax3", .light, .accessibility3), ("dark-ax3", .dark, .accessibility3),
            ] {
                let controller = UIHostingController(
                    rootView: screen.frame(width: 390, height: 760).environment(\.colorScheme, scheme)
                        .dynamicTypeSize(size))
                controller.view.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
                controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 760)
                controller.view.layoutIfNeeded()
                assertSnapshot(
                    of: controller.view, as: .image(precision: 0.98, perceptualPrecision: 0.95),
                    named: "\(name)-\(variant)-ios", testName: "screen")
            }
        }
    #endif
}

#if os(iOS)
    import SnapshotTesting
    import UIKit

    @testable import IBuddyDesignSystem
#endif
