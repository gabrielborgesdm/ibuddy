import Foundation
import IBuddyPluginSDK
import IBuddyTestSupport
import SnapshotTesting
import SwiftUI
import Testing

@testable import IBuddyPluginCalendar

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
    private let isMacInCI = ProcessInfo.processInfo.environment["CI"] != nil
#else
    private let isMacInCI = false
#endif

/// The calendar card as the app draws it, in every state, in light and dark mode and at the largest text size.
@Suite("Calendar: card snapshots")
@MainActor
struct CardSnapshotTests {
    private struct State {
        let name: String
        let attachment: IBuddyPluginSDK.Attachment
        var locale = Locale(identifier: "en_US")
        var zone = EventCardSample.zone
    }

    private static var states: [State] {
        typealias Sample = EventCardSample
        return [
            State(name: "one-day", attachment: Sample.card("list", "Today", Array(Sample.week.prefix(2)), days: 1)),
            State(name: "a-week", attachment: Sample.card("list", "Dec 14 – 20", Sample.week)),
            State(
                name: "more-than-ten",
                attachment: Sample.card(
                    "list", "Dec 14 – 20", (0..<14).map { Sample.event("Event \($0)", day: $0 % 5, hour: 8 + $0) })),
            State(name: "capped-at-fifty", attachment: Sample.card("list", "Dec 14 – 20", Sample.week, leftOut: 12)),
            State(
                name: "spans-days",
                attachment: Sample.card(
                    "list", "Dec 14 – 20",
                    [
                        Sample.event("Night shift", day: 0, hour: 22, length: 10),
                        Sample.event("Conference", day: 0, hour: 0, allDay: true),
                    ])),
            State(
                name: "added",
                attachment: Sample.card(
                    "added", "Added to Calendar", [Sample.event("Dentist", day: 4, hour: 15, alerts: [1440])],
                    days: nil)),
            State(
                name: "changed-repeating",
                attachment: Sample.card(
                    "changed", "Event changed",
                    [
                        Sample.event(
                            "Standup", day: 1, hour: 10, length: 0.25, calendar: "Work", repeats: true, alerts: [10])
                    ],
                    days: nil)),
            State(
                name: "long-title-and-location",
                attachment: Sample.card(
                    "list", "Today",
                    [
                        Sample.event(
                            "A very long title that goes on and on and on so the row has to wrap onto more lines",
                            day: 0, hour: 9, calendar: "Work (Google)",
                            location: "Building 4, Floor 12, Conference Room with a Very Long Name, Somewhere Far Away")
                    ],
                    days: 1)),
            State(
                name: "24-hour-another-zone",
                attachment: Sample.card("list", "Today", Array(Sample.week.prefix(2)), days: 1),
                locale: Locale(identifier: "en_GB"), zone: TimeZone(identifier: "Europe/London") ?? .gmt),
        ]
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
        .spec("design-system/calendar-card-uses-shared-components"),
        .disabled(if: isMacInCI, "Mac snapshots are checked on the Mac that recorded them"))
    func calendarCardMatchesTheApp() {
        for state in Self.states {
            let card = CalendarRenderer().card(for: state.attachment)
            for variant in Self.variants {
                let styled = card.padding(Spacing.l).frame(width: 390).background(.background)
                    .environment(\.colorScheme, variant.scheme).dynamicTypeSize(variant.size)
                    .environment(\.timeZone, state.zone).environment(\.locale, state.locale)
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
                    testName: "calendar-card-\(state.name)")
            }
        }
    }

    @Test("the plugin follows the plugin contract")
    func followsTheContract() async {
        await PluginContract.verify(CalendarPlugin.registration(store: makeStore()))
    }
}
