# 0020: The model that answers chooses the plugins it needs

- Status: Accepted
- Date: 2026-12-20
- Change: `add-calendar-plugin`

## Context
Choosing tools by keywords failed on the first real request that wasn't in English ([0019](0019-ios-27-minimum.md)). The first replacement was a separate picker: a short on-device model call that read only the latest message and each plugin's summary, and returned the plugins to offer and whether the answer needed the user's data. When it did, the answering model had to call one of those tools first.

On the iPhone, in a long conversation with a poem and a photo, "Okay, I needed this to be 4 times longer" and "OK, I need you to remember his name" each made the model call `add_reminder`. The picker couldn't see what "this" or "his" referred to, so "I need…" looked like a task, and the required call left the model, which could see the poem, no way to answer without a tool. Rewording the picker's instructions or giving it the previous reply didn't fix it.

Apple's guidance is to let the model that answers decide (`.allowed` is for when you don't know whether tools are needed; `.required` needs an exit condition, WWDC26 session 242). Apple's `Skills`, Anthropic's tool search and OpenAI's `tool_search` load a group of tools when the answering model asks for it. Retrieval systems that route first rewrite a follow-up into a standalone question using the history. Nobody keeps keyword lists.

## Decision
- **A cloud model gets every enabled plugin's tools** while they fit its `maxTools`, and chooses.
- **The on-device model opens the plugins it needs, in the session that answers.** Each plugin is a tool group offered as an opener (`open_<plugin>`, described by the manifest `summary`), next to a `reply` tool for answering without an app. While nothing has been called, the model must call one of them (`.chooseFirst`), so it can't be forced into a plugin. After an opener the plugin's tools join, after a tool the model answers or calls again, and after `reply` it writes its answer. A Dynamic Profile that reads the session's history carries the steps out inside one response.
- Every plugin starts the turn closed, except one whose tool was called after the latest user message.
- The names `reply` and `open_…` are reserved; the manifest's summary (200 characters) and name (40) are one line without control or format characters; routing hints are removed from the SDK (0.5.0).
- The Siri create-event turn stays forced to its tool, with no openers and no `reply`.
- The picker, `ModelToolRouter`, the keyword router and the picker's recorder are deleted.

## Consequences
- **Measured on the Mac** (spike, 2026-12-20, macOS 27.3, 35 scenarios, 2 or 3 runs each): the picker passed 60 of 70 runs, with 8 unwanted `add_reminder` writes; plugins as skills passed 99 of 105, with 3 unwanted writes, all "remember his name". The full evals of task 1.22 pass all 24 scenarios the on-device model is graded on in both runs (Portuguese isn't supported by Apple Intelligence, so those are skipped), and every new poem, photo and reminder scenario passes. They also found a hang, fixed before this ADR: a reply after an opener left a required step that offered `reply` again. A turn with no plugin takes about 1.8 s, and one that opens a plugin about 4.5 s, since opening is one more step.
- "OK, I need it you to remember his name" still becomes a reminder in every design tried, and isn't an eval scenario.
- One extra step per plugin turn on the device, and the tool changes inside a response can invalidate the model's cache.
- Injected text can get the on-device model to open a plugin and read it without asking. Accepted, with writes after untrusted content still confirming ([0016](0016-chatgpt-sign-in-on-ios.md) addendum, [SECURITY_MODEL.md](../SECURITY_MODEL.md)).
- A summary now steers a model, so summaries that don't come from a plugin compiled into the app count as untrusted for `remote-plugins`.
- Whether the real model opens the right plugin is measured by the evals, not by tests; tests cover the step function, the call-by-name path and the router.

## Alternatives
- *The separate picker*: blind to the conversation, and its required call had no way out.
- *The picker plus `reply` in its required call*: fixed the poem, but the choice stays blind and every on-device turn pays for a second call.
- *Rewriting the message into a standalone one first*: one more model call per message.
- *Every tool with `.allowed`*: the model opened a plugin and answered without reading it, or repeated an earlier refusal (60 of 70).
- *More keywords per language*, *embeddings*: the same failure in more places; short follow-ups match poorly.
- *Apple's `Skills`*: loads instructions, not tools, and adds a dependency.
