import Foundation
import IBuddyPluginSDK
import IBuddyTestSupport
import SnapshotTesting
import SwiftUI
import Synchronization
import Testing

@testable import IBuddyPluginReminders

#if canImport(AppKit)
    import AppKit
#elseif canImport(UIKit)
    import UIKit
#endif

/// Whether these tests run on a Mac in CI.
///
/// Mac snapshots depend on the Mac that recorded them (OS version, screen scale, colour profile), so CI skips them
/// and checks the iOS ones in the Simulator instead. GitHub sets `CI`; tests inside the Simulator don't see it.
#if os(macOS)
    let isMacInCI = ProcessInfo.processInfo.environment["CI"] != nil
#else
    let isMacInCI = false
#endif

@Suite("Reminders: card")
@MainActor
struct ReminderCardTests {
    private let attachment = Attachment(
        kind: "reminders.card", title: "Reminders", summary: "3 reminders",
        payload: .object([
            "reminders": .array([
                .object([
                    "title": .string("Buy milk"), "list": .string("Groceries"),
                    "due": .string("2026-12-11T09:00:00Z"), "priority": .string("none"),
                ]),
                .object([
                    "title": .string("Call the bank about the new account"), "list": .string("Reminders"),
                    "due": .string("2026-12-12"), "all_day": .bool(true), "priority": .string("high"),
                ]),
                .object([
                    "title": .string("Water the plants"), "list": .string("Reminders"), "priority": .string("none"),
                ]),
            ])
        ]))

    @Test(.spec("reminders/tapping-the-card-opens-reminders"))
    func tappingTheCardOpensReminders() {
        let opened = Mutex<[URL]>([])
        let openURL = OpenURLAction { url in
            opened.withLock { $0.append(url) }
            return .handled
        }

        ReminderCard.open(using: openURL)

        #expect(opened.withLock { $0 } == [URL(string: "x-apple-reminderkit://")])
    }

    @Test("the plugin draws its attachments with its own renderer")
    func pluginProvidesTheRenderer() {
        let renderer = RemindersRenderer()
        #expect(renderer.kinds == ["reminders.card"])
    }

    private struct Variant {
        let name: String
        let scheme: ColorScheme
        let size: DynamicTypeSize
    }

    /// Light and dark.
    ///
    /// On iOS the largest accessibility text size is checked too, because text on macOS doesn't follow Dynamic Type.
    private static var variants: [Variant] {
        var variants = [
            Variant(name: "light", scheme: .light, size: .large), Variant(name: "dark", scheme: .dark, size: .large),
        ]
        #if os(iOS)
            variants += [
                Variant(name: "light-ax3", scheme: .light, size: .accessibility3),
                Variant(name: "dark-ax3", scheme: .dark, size: .accessibility3),
            ]
        #endif
        return variants
    }

    @Test(
        .spec("design-system/reminders-card-uses-shared-components"),
        .disabled(if: isMacInCI, "Mac snapshots are checked on the Mac that recorded them"))
    func remindersCardMatchesTheApp() {
        let card = RemindersRenderer().card(for: attachment)
        for variant in Self.variants {
            let styled = card.padding(Spacing.l).frame(width: 390).background(.background)
                .environment(\.colorScheme, variant.scheme).dynamicTypeSize(variant.size)
                .environment(\.timeZone, utc).environment(\.locale, Locale(identifier: "en_US"))
            #if canImport(AppKit)
                let host = NSHostingView(rootView: styled)
                host.appearance = NSAppearance(named: variant.scheme == .dark ? .darkAqua : .aqua)
                host.frame = CGRect(origin: .zero, size: host.fittingSize)
                let name = variant.name
            #else
                let controller = UIHostingController(rootView: styled)
                controller.view.overrideUserInterfaceStyle = variant.scheme == .dark ? .dark : .light
                controller.view.frame = CGRect(
                    origin: .zero,
                    size: controller.sizeThatFits(in: CGSize(width: 390, height: CGFloat.greatestFiniteMagnitude)))
                let host: UIView = controller.view
                let name = variant.name + "-ios"  // Keeps the iOS references beside the macOS ones.
            #endif
            assertSnapshot(
                of: host, as: .image(precision: 0.99, perceptualPrecision: 0.97), named: name,
                testName: "reminders-card")
        }
    }
}
