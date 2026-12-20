public import Foundation
internal import Synchronization

/// What the on-device model chose in one scenario: the plugins it opened, and whether it replied without one.
public struct Choices: Sendable, Hashable {
    /// The ids of the plugins the model opened, in order.
    public var opened: [String] = []
    /// Whether the model chose to reply without opening a plugin.
    public var replied = false

    /// Creates the record.
    public init(opened: [String] = [], replied: Bool = false) {
        self.opened = opened
        self.replied = replied
    }
}

/// Records the model's choices to open a plugin or to reply.
///
/// The evals' command-line tool hands it to the on-device model's factory as its observer and to the runner, which
/// clears it before each scenario and reads it after. The app never has one. It keeps ids and nothing the user or
/// the model said.
public final class ChoiceRecorder: Sendable {
    private let state = Mutex(Choices())

    /// Creates an empty recorder.
    public init() {}

    /// Notes that the model opened the plugin `id`.
    public func opened(_ id: String) { state.withLock { $0.opened.append(id) } }

    /// Notes that the model chose to reply without a plugin.
    public func replied() { state.withLock { $0.replied = true } }

    /// Forgets everything recorded.
    func reset() { state.withLock { $0 = Choices() } }

    /// What was recorded since the last reset.
    var choices: Choices { state.withLock { $0 } }
}

extension EvalRunner {
    /// Whether the model chose the plugins the scenario needs, or `nil` when the scenario doesn't say.
    ///
    /// A scenario that expects tools needs their plugins opened. A scenario that expects no tool needs none
    /// opened. `owners` maps a tool name to the id of its plugin.
    static func openedRight(
        _ expectations: Expectations, choices: Choices?, owners: [String: String]
    ) -> Bool? {  // swiftlint:disable:this discouraged_optional_boolean
        guard let choices else { return nil }
        let expected = Set((expectations.tools ?? []) + expectations.toolsInclude)
        if !expected.isEmpty {
            return Set(expected.compactMap { owners[$0] }).isSubset(of: choices.opened)
        }
        return expectations.tools == [] ? choices.opened.isEmpty : nil
    }
}
