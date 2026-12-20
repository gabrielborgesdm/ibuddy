public import Foundation
public import IBuddyPluginSDK
public import SwiftUI

/// Draws the calendar card, from the shared card and row components.
struct CalendarRenderer: ResultRenderer {
    var kinds: Set<String> { [CalendarCardKind.name] }

    @MainActor
    func card(for attachment: Attachment) -> AnyView {
        AnyView(EventCard(attachment: attachment))
    }
}

/// A list of events: title, calendar, location and time for each, grouped by day when the card covers several.
///
/// What each row says, its order and its URL come from ``layout(of:locale:timeZone:)``, a pure function, so they
/// are unit-tested without snapshots.
struct EventCard: View {
    /// How many rows show before "Show all".
    static let firstRows = 10

    struct Row: Identifiable, Hashable {
        let id: Int
        let title: String
        let subtitle: String
        /// "3:00 – 4:00 PM", "All day", "Until 5:00 PM".
        let time: String
        let repeats: Bool
        /// "1 day before", for an added or changed event.
        let alerts: String?
        /// Calendar, on the event's day.
        let url: URL?
        /// What VoiceOver reads.
        let spokenLabel: String
        /// What a Voice Control user says to tap the row: the event's title.
        var inputLabels: [String] { [title] }
        /// What VoiceOver says the row does.
        var hint: String { EventCard.hint }
    }

    struct Section: Identifiable, Hashable {
        let id: Int
        /// The day, or `nil` when the card shows one day.
        let header: String?
        let rows: [Row]
    }

    struct Layout: Hashable {
        let sections: [Section]
        let rowCount: Int
        /// How many events the listing left out.
        let leftOut: Int
        /// Calendar, on the first day not shown.
        let moreURL: URL?
    }

    /// Calendar's own address for a day: `calshow:` and the seconds since the reference date.
    nonisolated static func calendarURL(on date: Date) -> URL? {
        URL(string: "calshow:\(Int(date.timeIntervalSinceReferenceDate))")
    }

    /// "Show all 23".
    nonisolated static func showAllTitle(_ count: Int) -> String {
        String(localized: "calendar.card.showAll \(count)", bundle: .module)
    }

    /// "12 more in Calendar".
    nonisolated static func moreTitle(_ count: Int) -> String {
        String(localized: "calendar.card.more \(count)", bundle: .module)
    }

    /// The hint every row has.
    nonisolated static var hint: String { String(localized: "calendar.card.hint", bundle: .module) }

    let attachment: Attachment
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
    @Environment(\.openURL) private var openURL
    @State private var showsAll = false

    var body: some View {
        let layout = Self.layout(of: attachment.payload, locale: locale, timeZone: timeZone)
        IBCard(title: attachment.title, systemImage: "calendar") {
            ForEach(Self.visibleSections(of: layout, showingAll: showsAll)) { section in
                if let header = section.header { IBCardSectionHeader(header) }
                ForEach(section.rows) { row in rowView(row) }
            }
            if layout.rowCount > Self.firstRows && !showsAll {
                Button {
                    showsAll = true
                } label: {
                    Text(verbatim: Self.showAllTitle(layout.rowCount)).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(IBColor.brandTint)
            }
            if layout.leftOut > 0, let url = layout.moreURL {
                Button {
                    openURL(url)
                } label: {
                    Text(verbatim: Self.moreTitle(layout.leftOut)).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(IBColor.brandTint)
            }
        }
        .ibAnimation(.standard, value: showsAll)
    }

    /// The sections to draw: all of them, or only the first ``firstRows`` rows until "Show all" is tapped.
    nonisolated static func visibleSections(of layout: Layout, showingAll showsAll: Bool) -> [Section] {
        guard !showsAll else { return layout.sections }
        var remaining = firstRows
        var shown: [Section] = []
        for section in layout.sections where remaining > 0 {
            let rows = Array(section.rows.prefix(remaining))
            remaining -= rows.count
            shown.append(Section(id: section.id, header: section.header, rows: rows))
        }
        return shown
    }

    @ViewBuilder
    private func rowView(_ row: Row) -> some View {
        Button {
            if let url = row.url { openURL(url) }
        } label: {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                IBListRow(
                    title: row.title, subtitle: row.subtitle, trailing: row.time,
                    systemImage: row.repeats ? "repeat" : nil)
                if let alerts = row.alerts {
                    Label(alerts, systemImage: "bell").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: row.spokenLabel))
        .accessibilityHint(Text(verbatim: row.hint))
        .accessibilityInputLabels(row.inputLabels.map { Text(verbatim: $0) })
    }
}
