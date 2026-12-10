# Evals

Evals measure **real-model behavior**: did the assistant pick the right tool, ask for confirmation, and answer correctly? Model output varies between runs, so evals are **not a CI gate**. Run them manually before a TestFlight release, or nightly.

- `scenarios/*.yaml`: one file per demo phrase. It contains the input, the expected tool calls, required confirmations, and assertions on the answer.
- The runner (a macOS command-line tool, added with `add-project-foundation`) runs each scenario against the providers you choose and writes a report to `Evals/runs/`, which is gitignored.

Every roadmap milestone adds the eval scenario for its demo phrase. See [docs/ROADMAP.md](../docs/ROADMAP.md).
