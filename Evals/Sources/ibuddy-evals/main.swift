import Foundation
import IBuddyCore
import IBuddyEvalsCore
import IBuddyProviders

/// `ibuddy-evals [--provider apple|mock|chatgpt] [--model <slug>] [--scenarios <dir>] [--out <dir>] [--only <name>]`
/// `ibuddy-evals --sign-out` ends the evals' ChatGPT session.
/// `ibuddy-evals --retrieval` prints recall@5 of search over the fixture vault, with the real search model.
///
/// Runs the scenario files against a provider and writes a report. Exits with 1 if any scenario fails and
/// 2 if the provider can't run at all. Model output varies between runs, so this is not a CI gate.

func option(_ name: String) -> String? {
    let arguments = CommandLine.arguments
    guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
    return arguments[index + 1]
}

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

if CommandLine.arguments.contains("--sign-out") {
    await signOutOfChatGPT()
    exit(0)
}

if CommandLine.arguments.contains("--retrieval") {
    // `--retrieval [--vault <dir>] [--model <dir>] [--queries <file>]`: recall@5 of search over the fixture vault.
    let eval = RetrievalEval(
        vault: URL(fileURLWithPath: option("--vault") ?? "Evals/fixtures/vault"),
        model: URL(fileURLWithPath: option("--model") ?? "Config/SearchModel"),
        queries: URL(fileURLWithPath: option("--queries") ?? "Evals/retrieval/queries.json"))
    do {
        let rows = try await eval.run { print($0) }
        print(RetrievalEval.report(rows))
        exit(0)
    } catch {
        fail("\(error)", code: 2)
    }
}

let providerName = option("--provider") ?? "apple"
let scenariosURL = URL(fileURLWithPath: option("--scenarios") ?? "Evals/scenarios")
let outputURL = URL(fileURLWithPath: option("--out") ?? "Evals/runs")

let provider: any LLMProvider
let choices = ChoiceRecorder()
switch providerName {
case "apple":
    #if canImport(FoundationModels)
        // The evals use the app's real routing. They also watch which plugins the model opens, which the app
        // never records.
        let factory = SystemLanguageModelFactory(observer: { choice in
            switch choice {
            case .opened(let id): choices.opened(id)
            case .replied: choices.replied()
            }
        })
        provider = AppleFoundationModelProvider(factory: factory, availabilitySource: SystemLanguageModelAvailability())
    #else
        fail("The on-device model needs macOS 27.", code: 2)
    #endif
case "mock":
    provider = MockProvider()
case "chatgpt":
    provider = await makeChatGPTProvider(model: option("--model"))
default:
    fail("Unknown provider “\(providerName)”. Use apple, mock or chatgpt.", code: 2)
}

if case .unavailable(let reason) = await provider.availability() {
    fail("The \(providerName) provider can't run: \(reason.userMessage)", code: 2)
}

var scenarios: [Scenario]
do {
    scenarios = try Scenario.load(from: scenariosURL)
} catch {
    fail("Could not read the scenarios in \(scenariosURL.path): \(error)", code: 2)
}
let skipped = scenarios.filter { $0.skipOn.contains(providerName) }
scenarios.removeAll { $0.skipOn.contains(providerName) }
if !skipped.isEmpty {
    print(
        "Skipping \(skipped.count) scenario(s) that don't run on \(providerName): \(skipped.map(\.name).joined(separator: ", "))"
    )
}
if let only = option("--only") { scenarios = scenarios.filter { $0.name == only } }
guard !scenarios.isEmpty else { fail("No scenarios to run.", code: 2) }

let runner = EvalRunner(provider: provider, choices: providerName == "apple" ? choices : nil)
var outcomes: [EvalOutcome] = []
for scenario in scenarios {
    print("▶︎ \(scenario.name): \(scenario.prompt)")
    let outcome = await runner.run(scenario)
    print(outcome.passed ? "  ✅ passed" : "  ❌ \(outcome.error ?? outcome.failures.joined(separator: "; "))")
    outcomes.append(outcome)
}

let report = EvalReport(provider: providerName, date: Date(), outcomes: outcomes)
do {
    let file = try report.write(to: outputURL)
    print("\n\(report.passedCount) of \(outcomes.count) scenarios passed. Report: \(file.path)")
} catch {
    fail("Could not write the report: \(error)", code: 2)
}
exit(report.passedCount == outcomes.count ? 0 : 1)
