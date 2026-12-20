import Foundation
public import IBuddyPluginSDK

/// Lists the reminders that aren't completed.
struct ListRemindersTool: AssistantTool {
    let name = "list_reminders"
    let description =
        "Lists the user's incomplete reminders, optionally for one list or a due date range. "
        + "Dates are ISO 8601, for example 2026-12-11 or 2026-12-11T09:00."
    let parameters: JSONSchema = .object(
        properties: [
            "list": .string(
                description:
                    "Only reminders in the list with this name. Leave it out to search every list. "
                    + "Never invent a list name: pass one only when the user named it."),
            "due_on": .string(
                description:
                    "Only reminders due on this one day, for example 2026-12-20. Use it for what is due today, tomorrow "
                    + "or on a given day, instead of due_after and due_before."),
            "due_after": .string(description: "Only reminders due on or after this date or time."),
            "due_before": .string(
                description: "Only reminders due before this time, or on or before this day when it has no time."),
        ])
    let effect = ToolEffect.read
    // Reminder titles and notes can be written by other people, for example in a shared list.
    let trust = OutputTrust.untrusted
    var progressTitle: String? { String(localized: "reminders.progress.list", bundle: .module) }

    let store: any ReminderStore
    let permissions: any PermissionsBroker

    func run(_ arguments: JSONValue, _ context: ToolContext) async throws -> ToolOutput {
        if let denied = await permissions.requireAccess(to: .reminders) { return denied }
        let zone = context.timeZone
        let from: Date?
        let to: Date?
        do {
            // One day is both bounds, unless the model gave a bound of its own.
            let day = arguments["due_on"]?.stringValue
            from = try ReminderFormatting.lowerBound(arguments["due_after"]?.stringValue ?? day, in: zone)
            to = try ReminderFormatting.upperBound(arguments["due_before"]?.stringValue ?? day, in: zone)
        } catch let error as ReminderFormatting.UnreadableDate {
            return .error("Couldn't read the date '\(error.text)'. \(ReminderFormatting.dateHelp)")
        }
        var list: String?
        if let requested = arguments["list"]?.stringValue {
            let names = try await store.listNames()
            guard let match = ReminderFormatting.list(named: requested, among: names) else {
                return ReminderFormatting.unknownList(requested, available: names)
            }
            list = match
        }
        let reminders = ReminderFormatting.sorted(
            try await store.incompleteReminders(inList: list, dueFrom: from, dueTo: to))
        var answer: [String: JSONValue] = [
            "count": .number(Double(reminders.count)),
            "reminders": .array(reminders.map { ReminderFormatting.json($0, in: zone) }),
        ]
        guard !reminders.isEmpty else {
            answer["note"] = .string("There are no incomplete reminders matching the request.")
            return ToolOutput(forModel: .object(answer))
        }
        let heading = list ?? String(localized: "reminders.card.title", bundle: .module)
        return ToolOutput(
            forModel: .object(answer), attachments: [ReminderFormatting.card(heading, reminders, in: zone)])
    }
}
