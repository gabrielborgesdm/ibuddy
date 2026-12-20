#if canImport(FoundationModels)
    public import FoundationModels
    internal import IBuddyCore

    extension SystemLanguageModelFactory {
        /// A session that opens plugins from inside its response (design decision 20).
        func skillsSession(
            transcript: OnDeviceTranscript, setup: OnDeviceToolSetup, bridged: [BridgedTool]
        ) -> any OnDeviceSession {
            let rules = OnDeviceToolRules(setup)
            let observer = self.observer
            var openers: [String: OpenerTool] = [:]
            for group in setup.groups {
                guard let name = rules.openerNames[group.id],
                    let opener = OpenerTool(
                        name: name, description: OnDeviceToolRules.openerDescription(for: group),
                        result: OnDeviceToolRules.openedResult(for: group),
                        onCall: { observer?(.opened(groupID: group.id)) })
                else { continue }
                openers[group.id] = opener
            }
            guard !openers.isEmpty, let reply = ReplyTool(onCall: { observer?(.replied) }) else {
                // Nothing can be opened, so the model decides among the tools that are always open.
                let alwaysOpen = bridged.filter { tool in !setup.groups.contains { $0.toolNames.contains(tool.name) } }
                let session = LanguageModelSession(
                    model: .default, tools: alwaysOpen,
                    transcript: TranscriptTranslator.translate(transcript, tools: alwaysOpen))
                return SystemSession(session: session)
            }
            let profile = PluginSkillsProfile(
                instructions: [transcript.instructions, OnDeviceToolRules.instructionLine]
                    .filter { !$0.isEmpty }.joined(separator: "\n\n"),
                rules: rules, tools: Dictionary(bridged.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first }),
                openers: openers, reply: reply)
            // The profile carries the instructions and tools, so the history holds only the conversation.
            let history = TranscriptTranslator.translate(transcript, tools: bridged).filter {
                if case .instructions = $0 { false } else { true }
            }
            return SystemSession(session: LanguageModelSession(profile: profile, history: history))
        }
    }

    /// Opens plugins and replies from inside one response (design decision 20).
    ///
    /// It maps the session's own history to the names called since the latest prompt, asks the pure step function
    /// what to offer next, and builds one profile from the answer. The history is what the model did in this
    /// response, so a resumed turn needs the groups that start open, which the rules hold.
    private struct PluginSkillsProfile: LanguageModelSession.DynamicProfile {
        @SessionProperty(\.history) var history: Transcript.HistoryView
        let instructions: String
        let rules: OnDeviceToolRules
        let tools: [String: BridgedTool]
        let openers: [String: OpenerTool]
        let reply: ReplyTool

        /// The names the model called since the session's latest prompt, oldest first.
        private var calledSincePrompt: [String] {
            var names: [[String]] = []
            for entry in history.reversed() {
                switch entry {
                case .prompt: return names.reversed().flatMap { $0 }
                case .toolCalls(let calls): names.append(calls.map(\.toolName))
                default: continue
                }
            }
            return names.reversed().flatMap { $0 }
        }

        var body: some LanguageModelSession.DynamicProfile {
            let step = rules.step(called: calledSincePrompt)
            let offered: [any Tool] =
                step.openers.compactMap { openers[$0] } + step.tools.compactMap { tools[$0] }
                + (step.offersReply ? [reply] : [])
            LanguageModelSession.Profile {
                Instructions(instructions)
                offered
            }
            .toolCallingMode(mode(of: step))
        }

        private func mode(of step: OnDeviceToolRules.Step) -> GenerationOptions.ToolCallingMode {
            switch step.mode {
            case .required: .required
            case .allowed: .allowed
            case .disallowed: .disallowed
            }
        }
    }

    /// The call that opens a group.
    ///
    /// It has no arguments, and the agent never sees it.
    private struct OpenerTool: Tool {
        let name: String
        let description: String
        let result: String
        let parameters: GenerationSchema
        let onCall: @Sendable () -> Void

        init?(name: String, description: String, result: String, onCall: @escaping @Sendable () -> Void) {
            guard let schema = SchemaTranslator.noArguments(named: name) else { return nil }
            self.name = name
            self.description = description
            self.result = result
            self.parameters = schema
            self.onCall = onCall
        }

        func call(arguments _: GeneratedContent) async throws -> String {
            onCall()
            return result
        }
    }

    /// The call that answers without opening a group.
    ///
    /// It has no arguments, and the agent never sees it.
    private struct ReplyTool: Tool {
        let name = ToolGroup.replyName
        let description = OnDeviceToolRules.replyDescription
        let parameters: GenerationSchema
        let onCall: @Sendable () -> Void

        init?(onCall: @escaping @Sendable () -> Void) {
            guard let schema = SchemaTranslator.noArguments(named: ToolGroup.replyName) else { return nil }
            self.parameters = schema
            self.onCall = onCall
        }

        func call(arguments _: GeneratedContent) async throws -> String {
            onCall()
            return OnDeviceToolRules.replyResult
        }
    }
#endif
