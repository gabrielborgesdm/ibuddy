import Foundation
import IBuddyPluginSDK
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginReminders

/// Noon on 10 December 2026 in UTC, so "today" is easy to read.
let testNow = Date(timeIntervalSince1970: 1_796_904_000)
let utc = TimeZone(identifier: "UTC") ?? .gmt

func date(_ iso: String) -> Date {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: iso) ?? .distantPast
}

func toolContext() -> ToolContext {
    ToolContext(date: testNow, timeZone: utc, locale: Locale(identifier: "en_US"))
}

func reminder(_ title: String, in list: String = "Reminders", due: String? = nil) -> ReminderItem {
    ReminderItem(
        title: title, due: due.map { ReminderDue(date: date($0), hasTime: true) }, listName: list)
}

/// The tools of a plugin over `store`, with permissions as given.
func tools(
    store: any ReminderStore, permissions: any PermissionsBroker = FakePermissions(whenAsked: .grant)
) async -> [any AssistantTool] {
    let context = TestPluginContext(pluginID: RemindersPlugin.manifest.id, permissions: permissions)
    return await RemindersPlugin(context: context, store: store).tools()
}

func tool(
    _ name: String, store: any ReminderStore, permissions: any PermissionsBroker = FakePermissions(whenAsked: .grant)
) async throws -> any AssistantTool {
    try #require(await tools(store: store, permissions: permissions).first { $0.name == name })
}

extension ToolOutput {
    /// The titles in the model's answer, in order.
    var titles: [String] {
        forModel["reminders"]?.arrayValue?.compactMap { $0["title"]?.stringValue } ?? []
    }
}

@Suite("Reminders: list")
struct ListRemindersTests {
    private let store = FakeReminderStore(
        lists: ["Reminders", "Groceries"],
        reminders: [
            reminder("Call mum", due: "2026-12-10T18:00:00Z"),
            reminder("Buy milk", in: "Groceries", due: "2026-12-11T09:00:00Z"),
            reminder("Buy eggs", in: "Groceries"),
        ])

    private func list(
        _ arguments: [String: JSONValue] = [:], store: (any ReminderStore)? = nil
    ) async throws
        -> ToolOutput
    {
        let tool = try await tool("list_reminders", store: store ?? self.store)
        return try await tool.run(.object(arguments), toolContext())
    }

    @Test(.spec("reminders/list-incomplete-reminders"))
    func listIncompleteReminders() async throws {
        let output = try await list()

        #expect(!output.isError)
        #expect(output.forModel["count"]?.numberValue == 3)
        #expect(Set(output.titles) == ["Call mum", "Buy milk", "Buy eggs"])
        let card = try #require(output.attachments.first, "A card lists them")
        #expect(card.kind == "reminders.card")
        #expect(output.attachments.count == 1)
        #expect(card.payload["reminders"]?.arrayValue?.count == 3)
    }

    @Test("the list tool reads, and its output is untrusted because other people can write reminders")
    func isAReadTool() async throws {
        let tool = try await tool("list_reminders", store: store)
        #expect(tool.effect == .read)
        #expect(tool.trust == .untrusted)
    }

    @Test("reminders come back with title, due date, list and priority")
    func remindersCarryTheirDetails() async throws {
        let output = try await list(["list": .string("Groceries"), "due_after": .string("2026-12-11")])
        let first = try #require(output.forModel["reminders"]?.arrayValue?.first)

        #expect(first["title"]?.stringValue == "Buy milk")
        #expect(first["due"]?.stringValue == "2026-12-11T09:00:00Z")
        #expect(first["list"]?.stringValue == "Groceries")
        #expect(first["priority"]?.stringValue == "none")
    }

    @Test(.spec("reminders/filter-by-list"))
    func filterByList() async throws {
        let output = try await list(["list": .string("Groceries")])

        #expect(Set(output.titles) == ["Buy milk", "Buy eggs"])
    }

    @Test("the list name matches whatever the case")
    func listNameIgnoresCase() async throws {
        let output = try await list(["list": .string("groceries")])

        #expect(Set(output.titles) == ["Buy milk", "Buy eggs"])
    }

    @Test(.spec("reminders/filter-by-due-date"))
    func filterByDueDate() async throws {
        // "What's due today?" The model sends today's date as both ends of the range.
        let output = try await list(["due_after": .string("2026-12-10"), "due_before": .string("2026-12-10")])

        #expect(output.titles == ["Call mum"])
    }

    @Test("a due date range that has a time is exact")
    func exactDueRange() async throws {
        let output = try await list([
            "due_after": .string("2026-12-10T19:00"), "due_before": .string("2026-12-11T10:00"),
        ])

        #expect(output.titles == ["Buy milk"])
    }

    @Test(.spec("reminders/no-reminders"))
    func noReminders() async throws {
        let output = try await list(store: FakeReminderStore())

        #expect(!output.isError)
        #expect(output.forModel["count"]?.numberValue == 0)
        #expect(output.titles.isEmpty)
        #expect(output.forModel["note"]?.stringValue?.contains("no incomplete reminders") == true)
        #expect(output.attachments.isEmpty, "No card is shown")
    }

    @Test(.spec("reminders/unknown-list-name"))
    func unknownListName() async throws {
        let output = try await list(["list": .string("Holidays")])

        #expect(output.isError)
        let message = try #require(output.forModel["error"]?.stringValue)
        #expect(message.contains("Holidays"))
        #expect(message.contains("Reminders") && message.contains("Groceries"), "It names the lists there are")
        #expect(output.attachments.isEmpty)
    }

    @Test("a date the tool can't read is reported to the model")
    func unreadableDate() async throws {
        let output = try await list(["due_after": .string("next tuesday-ish")])

        #expect(output.isError)
        #expect(output.forModel["error"]?.stringValue?.contains("next tuesday-ish") == true)
    }

    @Test("the dates the model sees are in the user's time zone")
    func datesUseTheUsersTimeZone() async throws {
        let lisbon = FakeReminderStore(reminders: [reminder("Call mum", due: "2026-12-10T18:00:00Z")])
        let tool = try await tool("list_reminders", store: lisbon)
        let context = ToolContext(
            date: testNow, timeZone: TimeZone(identifier: "Asia/Tokyo") ?? .gmt, locale: Locale(identifier: "en_US"))

        let output = try await tool.run(.object([:]), context)

        #expect(output.forModel["reminders"]?.arrayValue?.first?["due"]?.stringValue == "2026-12-11T03:00:00+09:00")
    }

    @Test("the plugin follows the plugin contract")
    func followsTheContract() async {
        await PluginContract.verify(RemindersPlugin.registration(store: FakeReminderStore()))
    }

    @Test("the manifest asks for Reminders access, and allows the cloud")
    func manifest() {
        #expect(RemindersPlugin.manifest.permissions == [.reminders])
        #expect(RemindersPlugin.manifest.dataPolicy.cloudAllowed)
        #expect(RemindersPlugin.manifest.category == .productivity)
        #expect(!RemindersPlugin.manifest.summary.isEmpty)
        #expect((try? RemindersPlugin.manifest.validate()) != nil)
    }
}
