import Foundation
public import IBuddyPluginSDK

/// Creates a reminder, after the user confirms.
struct AddReminderTool: AssistantTool {
    let name = "add_reminder"
    let description =
        "Adds a reminder. Give the due date as ISO 8601 in the user's time zone, for example 2026-12-11T09:00, "
        + "or just the day. Leave out the list to use the default one."
    let parameters: JSONSchema = .object(
        properties: [
            "title": .string(description: "What to remember, for example \"Buy milk\"."),
            "due": .string(description: "When it is due."),
            "list": .string(description: "The name of the list to add it to."),
            "priority": .string(description: "How urgent it is.", allowedValues: ["low", "medium", "high"]),
        ], required: ["title"])
    let effect = ToolEffect.write
    let trust = OutputTrust.trusted
    var progressTitle: String? { String(localized: "reminders.progress.add", bundle: .module) }

    let store: any ReminderStore
    let permissions: any PermissionsBroker

    func confirmationSummary(for arguments: JSONValue, context: ToolContext) -> String? {
        guard let title = arguments["title"]?.stringValue else { return nil }
        var summary = "Add the reminder \u{201C}\(title)\u{201D}"
        if let text = arguments["due"]?.stringValue, let due = ReminderFormatting.parse(text, in: context.timeZone) {
            summary += ", due \(ReminderFormatting.spoken(due, context: context)),"
        }
        let destination = arguments["list"]?.stringValue.map { "your \($0) list" } ?? "Reminders"
        return summary + " to \(destination)?"
    }

    func run(_ arguments: JSONValue, _ context: ToolContext) async throws -> ToolOutput {
        guard let title = arguments["title"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
            !title.isEmpty
        else { return .error("The reminder needs a title.") }
        if let denied = await permissions.requireAccess(to: .reminders) { return denied }
        var due: ReminderDue?
        if let text = arguments["due"]?.stringValue {
            guard let parsed = ReminderFormatting.parse(text, in: context.timeZone) else {
                return .error("Couldn't read the date '\(text)'. \(ReminderFormatting.dateHelp)")
            }
            due = parsed
        }
        var list: String?
        if let requested = arguments["list"]?.stringValue {
            let names = try await store.listNames()
            guard let match = ReminderFormatting.list(named: requested, among: names) else {
                return ReminderFormatting.unknownList(requested, available: names)
            }
            list = match
        }
        let priority = arguments["priority"]?.stringValue.flatMap(ReminderPriority.init(rawValue:)) ?? .none
        let created = try await store.addReminder(title: title, due: due, list: list, priority: priority)
        let zone = context.timeZone
        return ToolOutput(
            forModel: .object([
                "created": .bool(true), "reminder": ReminderFormatting.json(created, in: zone),
            ]),
            attachments: [
                ReminderFormatting.card(String(localized: "reminders.card.added", bundle: .module), [created], in: zone)
            ])
    }
}
