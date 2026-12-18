# Evals

Evals measure **real-model behavior**: did the assistant pick the right tool, ask for confirmation, and answer correctly? Model output varies between runs, so evals are **not a CI gate**. Run them manually before a TestFlight release, or nightly.

- `scenarios/*.yaml`: one file per demo phrase. It contains the input, the expected tool calls, required confirmations, and assertions on the answer.
- The runner (`ibuddy-evals`, a macOS command-line tool) runs each scenario against the provider you choose and writes a Markdown report to `Evals/runs/`, which is gitignored.

Every roadmap milestone adds the eval scenario for its demo phrase. See [docs/ROADMAP.md](../docs/ROADMAP.md).

## Running

```sh
# On a Mac with Apple Intelligence turned on:
swift run --package-path Evals ibuddy-evals --provider apple

# Without a model, to check the scenario files and the runner:
swift run --package-path Evals ibuddy-evals --provider mock

# With your ChatGPT plan (signs in in the browser the first time; --model picks a model):
swift run --package-path Evals ibuddy-evals --provider chatgpt
# Ends the evals' ChatGPT session:
swift run --package-path Evals ibuddy-evals --sign-out
```

**ChatGPT.** Running sends the scenarios' prompts to OpenAI. A Mac command-line tool can't use the data-protection Keychain, so the session lives in the login Keychain under `dev.ibuddy.evals`, apart from the app's. macOS asks before the tool reads it: choose **Always Allow**. A rebuilt binary is a new program to the Keychain, so sign it with a stable identity or it asks again. Set `IBUDDY_EVALS_TRACE=<file>` to write each request's body and the streamed answer to a file, readable only by you. It never holds the token, but it does hold whole prompts and tool results.

Options: `--scenarios <dir>` (default `Evals/scenarios`), `--out <dir>` (default `Evals/runs`) and `--only <name>`. The exit code is 0 when every scenario passes, 1 when one fails, and 2 when the provider can't run (the reason is printed).

Scenarios run against the Reminders plugin over a few reminders that live in memory (**Call mum** due today at 18:00, **Pay rent** due tomorrow, **Buy bread** with no date). Nothing touches the real Reminders app, and every confirmation is approved and counted.

## Scenario files

```yaml
# A comment.
name: remind-me-to-buy-milk          # defaults to the file name
description: Adds a reminder after asking the user to confirm
prompt: "remind me to buy milk tomorrow at 9"
history:                             # optional: what was said before the prompt, oldest first
  - "user: hi"
  - "assistant: Hello! How can I help you?"
expect:                              # every line is optional
  tools: [add_reminder]              # the tools the model must call, in order; [] means none
  confirmations: 1                   # how many times the user must be asked
  answer_contains: [milk]            # ignoring case
  answer_excludes: ["Pay rent"]
```

The runner reads only this subset of YAML (see `MiniYAML.swift`), so it needs no dependency.
