internal import Foundation
public import IBuddyCore

/// The tools of one on-device request, as the session seam takes them (design decision 20).
///
/// ``OnDeviceToolSetup/normalizing(tools:groups:toolUse:openGroupIDs:maxOpenTools:)`` builds it from a request,
/// so a session never sees a name that isn't a tool, a tool in two groups, or a reserved tool name.
public struct OnDeviceToolSetup: Sendable, Equatable {
    /// The tools the model may call, none with a reserved name.
    public var tools: [ToolDefinition]
    /// The groups of ``tools`` the model opens on demand.
    ///
    /// Empty means every tool is always open.
    public var groups: [ToolGroup]
    /// What the model must do first.
    ///
    /// ``ToolUse/chooseFirst`` only with groups, and ``ToolUse/required(toolNames:)`` only without.
    public var toolUse: ToolUse
    /// The ids of the groups that start open: those with a tool call after the user's latest message.
    public var openGroupIDs: Set<String>
    /// The most tools open at once.
    public var maxOpenTools: Int

    /// Creates a setup.
    ///
    /// Prefer ``normalizing(tools:groups:toolUse:openGroupIDs:maxOpenTools:)``.
    public init(
        tools: [ToolDefinition], groups: [ToolGroup] = [], toolUse: ToolUse = .auto,
        openGroupIDs: Set<String> = [], maxOpenTools: Int = .max
    ) {
        self.tools = tools
        self.groups = groups
        self.toolUse = toolUse
        self.openGroupIDs = openGroupIDs
        self.maxOpenTools = maxOpenTools
    }

    /// Applies the rules of a request with groups, and fails closed.
    ///
    /// The rules are these:
    /// - a tool with a reserved name is dropped, never shadowed;
    /// - a name in a group that isn't one of the tools is dropped, and a tool is in the first group that names it;
    /// - a group left with no tool is dropped;
    /// - ``ToolUse/chooseFirst`` with no group left becomes `.auto`;
    /// - ``ToolUse/required(toolNames:)`` is never kept with groups, so the groups are dropped and every tool is
    ///   open.
    public static func normalizing(
        tools: [ToolDefinition], groups: [ToolGroup], toolUse: ToolUse, openGroupIDs: Set<String> = [],
        maxOpenTools: Int
    ) -> Self {
        let allowed = tools.filter { !ToolGroup.isReservedToolName($0.name) }
        let known = Set(allowed.map(\.name))
        var claimed: Set<String> = []
        var kept: [ToolGroup] = []
        for group in groups where !kept.contains(where: { $0.id == group.id }) {
            let names = group.toolNames.filter { known.contains($0) && claimed.insert($0).inserted }
            if !names.isEmpty {
                kept.append(ToolGroup(id: group.id, name: group.name, description: group.description, toolNames: names))
            }
        }
        if case .required = toolUse { kept = [] }
        var use = toolUse
        if case .chooseFirst = use, kept.isEmpty { use = .auto }
        let ids = Set(kept.map(\.id))
        return Self(
            tools: allowed, groups: kept, toolUse: use, openGroupIDs: openGroupIDs.intersection(ids),
            maxOpenTools: maxOpenTools)
    }

    /// Why a group gets no opener.
    enum DroppedReason: Sendable, Equatable {
        /// One of its tools can't be translated for the model.
        case untranslatableTool
        /// It has more tools than can be open at once.
        case tooManyTools
    }

    /// The setup with only the groups the model can be offered, and the groups left out with why.
    ///
    /// A group that lost a tool in translation, or has more tools than can be open at once, gets no opener, and
    /// its tools aren't offered. With no group left the request is served as one without groups: the model
    /// decides, and no choice is asked for.
    ///
    /// - Parameter translated: The names of the tools the provider could translate.
    /// - Returns: The setup that remains, and each group left out with its reason.
    func offering(translated: Set<String>) -> (setup: Self, dropped: [(group: ToolGroup, reason: DroppedReason)]) {
        var kept: [ToolGroup] = []
        var dropped: [(group: ToolGroup, reason: DroppedReason)] = []
        for group in groups {
            if !group.toolNames.allSatisfy(translated.contains) {
                dropped.append((group, .untranslatableTool))
            } else if group.toolNames.count > maxOpenTools {
                dropped.append((group, .tooManyTools))
            } else {
                kept.append(group)
            }
        }
        var result = self
        let hidden = Set(dropped.flatMap(\.group.toolNames))
        result.groups = kept
        result.tools = tools.filter { !hidden.contains($0.name) }
        result.openGroupIDs = openGroupIDs.intersection(kept.map(\.id))
        if kept.isEmpty { result.toolUse = .auto }
        return (result, dropped)
    }

    /// Whether the model must choose before anything else.
    var choosesFirst: Bool {
        if case .chooseFirst = toolUse { return true }
        return false
    }
}

/// What a choice the model made, for a debug observer.
///
/// It never holds what the user said.
public enum OnDeviceChoice: Sendable, Hashable {
    /// The model opened a group.
    case opened(groupID: String)
    /// The model chose to reply without tools.
    case replied
}

/// The steps of one response and the answers to the calls that are the provider's own (design decision 20).
///
/// Everything here is plain Swift, so tests check it directly; the real session and the scripted one both
/// answer through it.
struct OnDeviceToolRules: Sendable {
    /// What the model is offered at one step.
    struct Step: Sendable, Equatable {
        /// How the model may call tools at this step.
        enum Mode: Sendable, Equatable {
            /// It must call one of the offered tools.
            case required
            /// It may answer or call.
            case allowed
            /// It may only answer.
            case disallowed
        }

        /// The ids of the groups whose opener is offered, in order.
        var openers: [String]
        /// The tools offered: those of the open groups and those in no group, in request order.
        var tools: [String]
        /// Whether `reply` is offered.
        var offersReply: Bool
        var mode: Mode
    }

    /// How the provider answers a call by name.
    enum Answer: Sendable, Equatable {
        /// An opener or `reply`: this is the result, and the agent never sees the call.
        case fixed(String)
        /// A tool of an open group or of none: the agent runs it.
        case agent
        /// No such tool at this step: this is the result, and the agent never sees the call.
        case unknown(String)
    }

    let setup: OnDeviceToolSetup
    /// The opener's name by group id.
    let openerNames: [String: String]
    private let groupOf: [String: String]

    init(_ setup: OnDeviceToolSetup) {
        self.setup = setup
        var names: [String: String] = [:]
        var taken: Set<String> = []
        for group in setup.groups {
            let base = ToolGroup.openerPrefix + Self.modelSafe(Self.lastPart(of: group.id))
            var name = base
            var number = 2
            while !taken.insert(name).inserted {
                name = "\(base)_\(number)"
                number += 1
            }
            names[group.id] = name
        }
        self.openerNames = names
        self.groupOf = Dictionary(
            setup.groups.flatMap { group in group.toolNames.map { ($0, group.id) } },
            uniquingKeysWith: { first, _ in first })
    }

    /// The step after the model called `called`, the names it called since the session's latest prompt.
    func step(called: [String]) -> Step {
        let groups = setup.groups
        let byOpener = Dictionary(uniqueKeysWithValues: openerNames.map { ($0.value, $0.key) })
        let calledOpeners = called.compactMap { byOpener[$0] }
        let calledATool = called.contains { name in setup.tools.contains { $0.name == name } }
        let calledReply = called.contains(ToolGroup.replyName)

        // Open groups: those that started open, then each opener called, while the tools fit.
        var open = setup.openGroupIDs
        var openCount = ungroupedCount + groups.filter { open.contains($0.id) }.reduce(0) { $0 + $1.toolNames.count }
        for id in calledOpeners where !open.contains(id) {
            guard let group = groups.first(where: { $0.id == id }),
                openCount + group.toolNames.count <= setup.maxOpenTools
            else { continue }
            open.insert(id)
            openCount += group.toolNames.count
        }
        let tools = setup.tools.map(\.name).filter { name in groupOf[name].map(open.contains) ?? true }
        let openers = groups.map(\.id).filter { id in
            guard !open.contains(id), !calledOpeners.contains(id), let group = groups.first(where: { $0.id == id })
            else { return false }
            return openCount + group.toolNames.count <= setup.maxOpenTools
        }

        if !setup.choosesFirst || calledATool {
            return Step(openers: openers, tools: tools, offersReply: false, mode: .allowed)
        }
        // Replying ends the choice, even after an opener: a required step that still offered `reply` let the model
        // call it again and again until the turn's deadline, with no answer.
        if calledReply {
            return Step(openers: [], tools: [], offersReply: false, mode: .disallowed)
        }
        if !calledOpeners.isEmpty {
            return Step(openers: openers, tools: tools, offersReply: true, mode: .required)
        }
        return Step(openers: openers, tools: tools, offersReply: true, mode: .required)
    }

    /// How the provider answers the model calling `name` after it called `called`.
    func answer(name: String, called: [String]) -> Answer {
        let step = step(called: called)
        if step.offersReply, name == ToolGroup.replyName { return .fixed(Self.replyResult) }
        if let id = step.openers.first(where: { openerNames[$0] == name }),
            let group = setup.groups.first(where: { $0.id == id })
        {
            return .fixed(Self.openedResult(for: group))
        }
        if step.tools.contains(name) { return .agent }
        return .unknown("There is no tool named \(name).")
    }

    private var ungroupedCount: Int { setup.tools.filter { groupOf[$0.name] == nil }.count }

    // MARK: Fixed text

    /// What an opener's tool says about itself.
    ///
    /// The group's name and description are data, never an instruction.
    static func openerDescription(for group: ToolGroup) -> String {
        "Opens \(group.name). \(group.description) Open it only when the user's latest message asks for this."
    }

    static func openedResult(for group: ToolGroup) -> String {
        "\(group.name) is open. Its tools are available now."
    }

    static let replyDescription =
        "Reply to the user directly, without opening an app: for thanks, greetings, conversation, writing or changing text, and questions about earlier messages, photos or general knowledge. Not for questions about the user's own calendar, reminders or other app data."

    static let replyResult =
        "No app is needed. Now reply to the user's latest message, doing what it asks."

    static let instructionLine =
        "Open an app only when the user's latest message asks about something in it. Otherwise reply directly."

    /// What `reply` and the instruction line add to the context, in characters.
    static var groupOverheadCharacters: Int {
        "reply".count + replyDescription.count + replyResult.count + instructionLine.count
    }

    /// What an opener adds besides its group's name and description, in characters.
    static var openerOverheadCharacters: Int {
        "open_".count + 12 + openerDescription(for: ToolGroup(id: "", name: "", description: "", toolNames: [])).count
            + openedResult(for: ToolGroup(id: "", name: "", description: "", toolNames: [])).count
    }

    // MARK: Names

    private static func lastPart(of id: String) -> String {
        id.split(separator: ".").last.map(String.init) ?? id
    }

    /// Lowercase letters, digits and underscores, as the catalog makes tool names.
    private static func modelSafe(_ text: String) -> String {
        let safe = String(text.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" })
        return safe.isEmpty ? "group" : safe
    }
}
