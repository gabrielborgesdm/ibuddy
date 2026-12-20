import IBuddyPluginSDK
import SwiftUI

#if DEBUG

    /// Sample events for the previews, relative to a fixed Monday so they look the same every time.
    enum EventCardSample {
        static let zone = TimeZone(identifier: "America/Sao_Paulo") ?? .gmt
        static let monday = Date(timeIntervalSince1970: 1_797_217_200)  // Mon, 14 Dec 2026, 00:00 in São Paulo
        static func hours(_ day: Int, _ hour: Int, _ length: Double = 1) -> (Date, Date) {
            let start = monday.addingTimeInterval(Double(day) * 86_400 + Double(hour) * 3_600)
            return (start, start.addingTimeInterval(length * 3_600))
        }

        static func event(
            _ title: String, day: Int, hour: Int, length: Double = 1, calendar: String = "Home",
            location: String? = nil,
            repeats: Bool = false, allDay: Bool = false, alerts: [Int] = [], unanswered: Bool = false
        ) -> EventItem {
            let (start, end) = hours(day, hour, length)
            return EventItem(
                id: "\(title)\(day)", title: title,
                start: allDay ? monday.addingTimeInterval(Double(day) * 86_400) : start,
                end: allDay ? monday.addingTimeInterval(Double(day + 1) * 86_400) : end, allDay: allDay,
                calendar: calendar,
                location: location, repeats: repeats, isUnansweredInvitation: unanswered, alertsMinutesBefore: alerts)
        }

        static var week: [EventItem] {
            [
                event("Standup", day: 0, hour: 9, length: 0.25, calendar: "Work", repeats: true),
                event("Dentist", day: 0, hour: 15, location: "12 Main St"),
                event("Team lunch", day: 2, hour: 12, calendar: "Work", location: "Online meeting"),
                event("Invitation (not answered)", day: 2, hour: 16, unanswered: true),
                event("Offsite", day: 3, hour: 0, calendar: "Work (Google)", allDay: true),
            ]
        }

        /// A card as a tool would build it: for `days` days from Monday, or with no range, as for an added event.
        static func card(
            _ kind: String, _ heading: String, _ events: [EventItem], leftOut: Int = 0, days: Int? = 7
        ) -> Attachment {
            EventOutput.card(
                kind: kind, heading: heading, events: events,
                range: days.map { (monday, monday.addingTimeInterval(Double($0) * 86_400)) }, leftOut: leftOut,
                moreStart: leftOut > 0 ? monday.addingTimeInterval(6 * 86_400) : nil, now: monday, in: zone)
        }
    }

    private struct PreviewCard: View {
        let attachment: Attachment
        var body: some View {
            EventCard(attachment: attachment).padding().environment(\.timeZone, EventCardSample.zone)
        }
    }

    #Preview("One day") {
        PreviewCard(attachment: EventCardSample.card("list", "Today", Array(EventCardSample.week.prefix(2)), days: 1))
    }

    #Preview("A week") {
        PreviewCard(attachment: EventCardSample.card("list", "Dec 14 – 20", EventCardSample.week))
    }

    #Preview("A week, dark, largest text") {
        PreviewCard(attachment: EventCardSample.card("list", "Dec 14 – 20", EventCardSample.week))
            .preferredColorScheme(.dark).dynamicTypeSize(.accessibility3)
    }

    #Preview("More than ten") {
        ScrollView {
            PreviewCard(
                attachment: EventCardSample.card(
                    "list", "Dec 14 – 20",
                    (0..<14).map { EventCardSample.event("Event \($0)", day: $0 % 5, hour: 8 + $0) })
            )
        }
    }

    #Preview("Capped at fifty") {
        PreviewCard(attachment: EventCardSample.card("list", "Dec 14 – 20", EventCardSample.week, leftOut: 12))
    }

    #Preview("An event that spans days") {
        PreviewCard(
            attachment: EventCardSample.card(
                "list", "Dec 14 – 20",
                [
                    EventCardSample.event("Night shift", day: 0, hour: 22, length: 10),
                    EventCardSample.event("Conference", day: 0, hour: 0, allDay: true),
                ]
            ))
    }

    #Preview("Added, with an alert") {
        PreviewCard(
            attachment: EventCardSample.card(
                "added", "Added to Calendar", [EventCardSample.event("Dentist", day: 4, hour: 15, alerts: [1440])],
                days: nil))
    }

    #Preview("Changed, repeating") {
        PreviewCard(
            attachment: EventCardSample.card(
                "changed", "Event changed",
                [
                    EventCardSample.event(
                        "Standup", day: 1, hour: 10, length: 0.25, calendar: "Work", repeats: true, alerts: [10])
                ],
                days: nil))
    }

    #Preview("Long title and location") {
        PreviewCard(
            attachment: EventCardSample.card(
                "list", "Today",
                [
                    EventCardSample.event(
                        "A very long title that goes on and on and on so the row has to wrap onto more lines", day: 0,
                        hour: 9,
                        calendar: "Work (Google)",
                        location: "Building 4, Floor 12, Conference Room with a Very Long Name, Somewhere Far Away")
                ],
                days: 1))
    }

    #Preview("24-hour, another zone") {
        PreviewCard(attachment: EventCardSample.card("list", "Today", Array(EventCardSample.week.prefix(2)), days: 1))
            .environment(\.locale, Locale(identifier: "en_GB"))
            .environment(\.timeZone, TimeZone(identifier: "Europe/London") ?? .gmt)
    }

#endif
