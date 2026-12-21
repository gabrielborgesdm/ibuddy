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

**Notes.** Scenarios also run against the Obsidian plugin over `Evals/fixtures/vault`, a made-up vault (English, Portuguese, Spanish, Japanese and Arabic notes, a 40-column table, a 500-line code block, a PDF, a scanned PDF and two pictures). Each scenario gets a fresh words-only index of it, so scenarios that need a note can't see the user's real notes. They are skipped with the mock provider, which calls no tools (`notes-*.yaml`).

```sh
# Recall@5 of search over the fixture vault, with the real search model and with words only.
# Needs the model from scripts/build-search-model.sh (Config/SearchModel). Takes about a minute the first time.
swift run --package-path Evals ibuddy-evals --retrieval
```

The questions are in `Evals/retrieval/queries.json` (`query` and the `note` that should be among the first five results, matched against the note's title or path). The output lists the rank of the right note for each question, then recall@5 and the mean reciprocal rank of both ways of searching. Like the scenarios, it is read by a person and is not a gate.

Scenarios run against the Reminders plugin over a few reminders that live in memory (**Call mum** due today at 18:00, **Pay rent** due tomorrow, **Buy bread** with no date). The Calendar plugin runs over two calendars (**Home**, the default, and **Work**) with **Team stand-up** and **Lunch with Ana** today and **Flight to Lisbon** tomorrow. Nothing touches the real Reminders or Calendar, and every confirmation is approved and counted.

## Scenario files

```yaml
# A comment.
name: remind-me-to-buy-milk          # defaults to the file name
description: Adds a reminder after asking the user to confirm
prompt: "remind me to buy milk tomorrow at 9"
history:                             # optional: what was said before the prompt, oldest first
  - "user: hi"
  - "assistant: Hello! How can I help you?"
  - "assistant calls: list_events"   # an assistant message that called a tool...
  - "tool: list_events: Stand-up 9:00."   # ...and what the tool returned, so a plugin counts as recently used
expect:                              # every line is optional
  tools: [add_reminder]              # the tools the model must call, in order; [] means none
  tools_include: [list_events]       # tools that must run, in any order, with others allowed
  confirmations: 1                   # how many times the user must be asked
  answer_contains: [milk]            # ignoring case
  answer_excludes: ["Pay rent"]
```

The runner reads only this subset of YAML (see `MiniYAML.swift`), so it needs no dependency.

## Routing

The evals use the app's real routing: `ibuddy-evals --provider apple` builds `PluginToolRouter` and the real `SystemLanguageModelFactory`, so the on-device model itself chooses which plugin to open (plugins as skills, design decision 20 of `add-calendar-plugin`). A debug observer on the factory records each opener the model called and whether it replied without a plugin. The report grades **opening** on its own: it is **right** when the model opened the plugins of the tools the scenario expects, or, for a scenario that expects no tool, opened none. The summary shows how many were right, how often the model replied without a plugin, and the time per scenario; each scenario lists the plugins it opened.

A scenario's history can hold a photo: `user with image dog.jpg: What is this?` attaches `Evals/fixtures/dog.jpg` (see `Evals/fixtures/README.md` for its licence). The fixtures are read-only.

The routing scenarios cover calendar and reminder requests in English, Portuguese, Spanish and German, including indirect ones ("am I free Friday afternoon?", "Tô livre sexta à tarde?"), follow-ups after a listing ("and tomorrow?", "e amanhã?"), small talk that must call no tool, a history with two refusals, and requests about the conversation itself (a longer or shorter poem, a title for it, a question about a photo) that must call no tool.

**Measured 2026-12-20** on macOS 27.3 with the on-device model. Apple Intelligence doesn't support Portuguese, so ten Portuguese scenarios (and one that needs ChatGPT) are marked `skip_on: [apple]` in the scenario file: they don't run on the on-device model, and they still run with `--provider chatgpt`. A scenario file takes `skip_on: [apple, mock]` for any provider it shouldn't run on.

| | Picker (task 1.18, 27 scenarios, 2 runs) | Plugins as skills (task 1.22, 24 scenarios on the device model, 2 runs) |
|---|---|---|
| Scenarios passed | 24 of 27, both runs | 24 of 24, both runs |
| Plugin choice right | 26 of 27 | 24 of 24, both runs |
| Time | 0.5 to 0.6 s per pick, plus the answer | 3.1 to 3.3 s per scenario on average, 6.6 to 7.9 s at most; about 1.8 s when no plugin is opened and 4.5 s when one is |

Earlier runs of all 36 scenarios, Portuguese included, passed 30, 31, 30, 33, 33 and 33. What they found:
- **A hang, fixed.** "valeu!" after a listing opened Reminders and then replied, which left a required step that still offered `reply`, so the model called `reply` again and again until the 90 s deadline and gave no answer. Those runs "passed" because the scenario only checks that no tool was called. The step function now ends the choice as soon as `reply` is called, and a scenario with no answer fails ("the model gave no answer").
- **`whats-due-today`** ("what's due today?") opened Calendar until the Reminders summary read "…including what is due today…". It then opened Reminders but called `list_reminders` with only `due_after` (today), so later reminders came back too and the answer listed "Pay rent". Wording on `due_after` and `due_before` got 0 of 5 and 3 of 6. A `due_on` argument (one day, both bounds) passes 6 of 6.
- **Portuguese, on the on-device model,** was the weak spot: "Tô livre sexta à tarde?" answered "Sim, estou livre" without reading the calendar in 5 of 6 runs, and "valeu!" after a listing called `add_reminder` for "Thanks" in about a third. The model doesn't support the language, so those scenarios are skipped here, not fixed.
- `add-dentist-to-calendar` and `calendar-alert-day-before` expect `tools_include: [add_event]` rather than exactly `[add_event]`. The first lists the day before adding in about half the runs (2 of 4 and 3 of 4 when run alone, 0 of 4 in a batch of three), and the second did so once and never alone; nothing in the prompt or the result explains it. The read asks nothing and `add_event` reports overlaps itself, so the order isn't checked; `confirmations: 1` still catches a second add.

The new scenarios (`poem-longer`, `poem-shorter`, `poem-title`, `photo-question`, `after-poem-remind-me`, `after-poem-calendar`, `need-to-buy-milk`) passed in every run.

"OK, I need it you to remember his name" is deliberately not a scenario: every design tried turns it into a reminder (decision 20's risks).
