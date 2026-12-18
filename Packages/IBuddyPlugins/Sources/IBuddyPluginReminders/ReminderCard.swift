public import Foundation
public import IBuddyPluginSDK
public import SwiftUI

/// Draws the reminders card, from the shared card and row components.
struct RemindersRenderer: ResultRenderer {
    var kinds: Set<String> { [ReminderCardKind.name] }

    @MainActor
    func card(for attachment: Attachment) -> AnyView {
        AnyView(ReminderCard(attachment: attachment))
    }
}

/// A list of reminders: title, list and due date for each.
struct ReminderCard: View {
    struct Row: Identifiable, Hashable {
        let id: Int
        let title: String
        let list: String
        let due: String?
    }

    /// Where a tap on the card goes: the Reminders app.
    static let remindersAppURL = URL(string: "x-apple-reminderkit://")

    /// What a tap on the card does: opens the Reminders app.
    static func open(using openURL: OpenURLAction) {
        if let url = remindersAppURL { openURL(url) }
    }

    let attachment: Attachment
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            Self.open(using: openURL)
        } label: {
            IBCard(title: attachment.title, systemImage: "checklist") {
                ForEach(rows) { row in
                    IBListRow(title: row.title, subtitle: row.list, trailing: row.due, systemImage: "circle")
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(attachment.title))
        .accessibilityHint(Text("reminders.card.opensApp", bundle: .module))
    }

    private var rows: [Row] {
        let items = attachment.payload["reminders"]?.arrayValue ?? []
        return items.enumerated().map { index, item in
            Row(
                id: index, title: item["title"]?.stringValue ?? "", list: item["list"]?.stringValue ?? "",
                due: item["due"]?.stringValue.flatMap {
                    Self.spoken($0, allDay: item["all_day"]?.boolValue == true, locale: locale, timeZone: timeZone)
                })
        }
    }

    /// An ISO 8601 date from the payload, as the user's device would show it.
    static func spoken(_ iso: String, allDay: Bool, locale: Locale, timeZone: TimeZone) -> String? {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = allDay ? [.withFullDate] : [.withInternetDateTime]
        parser.timeZone = allDay ? timeZone : .gmt
        guard let date = parser.date(from: iso) else { return nil }
        return date.formatted(
            Date.FormatStyle(
                date: .abbreviated, time: allDay ? .omitted : .shortened, locale: locale, timeZone: timeZone))
    }
}
