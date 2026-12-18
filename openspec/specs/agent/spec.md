# agent Specification

## Purpose

The agent loop turns a user request into an answer by calling the model and tools in turns. It is the same loop whether the request comes from the app, Siri, the Action Button or Shortcuts.

## Requirements

### Requirement: The agent runs tools the model requests and feeds results back
When the model requests a tool, the agent SHALL run that tool with the given arguments, add the result to the conversation, and continue the model's response. This repeats until the model produces a final answer. When one model response requests several tools, the agent SHALL run them one at a time in the order requested, confirming each side-effecting one separately, and SHALL return all their results to the model before it continues.

#### Scenario: Single tool call then answer
- **WHEN** the model requests one tool and then answers using its result
- **THEN** the tool runs exactly once with the requested arguments
- **AND** the final answer is returned to the caller

#### Scenario: Multiple steps in one turn
- **WHEN** the model requests a tool, then another tool after seeing the first result, then answers
- **THEN** both tools run in the order requested and the final answer is returned

#### Scenario: Several tool calls in one response
- **WHEN** a single model response requests two tools, and the second has effect `write`
- **THEN** the first tool runs, then the user is asked to confirm the second, and it runs only if approved
- **AND** the model receives both results before it continues

#### Scenario: Unknown tool requested
- **WHEN** the model requests a tool that was not offered
- **THEN** no tool runs
- **AND** the model receives an error result naming the unknown tool and may continue

#### Scenario: Tool fails
- **WHEN** a tool throws an error while running
- **THEN** the model receives an error result describing the failure and the turn continues

#### Scenario: Invalid tool arguments
- **WHEN** the model calls a tool with arguments that do not match its parameter schema
- **THEN** the tool does not run and the model receives an error result describing the mismatch

### Requirement: Turns have a step limit
The agent SHALL run at most the configured number of tool calls in a turn (default 8). Every requested tool call counts as one step, including calls that fail, are declined or are invalid. When the model requests a tool call beyond the limit, the agent SHALL stop the turn without running it, and SHALL return the text produced so far plus a message that the limit was reached.

#### Scenario: Step limit reached
- **WHEN** the model keeps requesting tools beyond the step limit
- **THEN** the turn stops without running further tools
- **AND** the caller receives the partial answer and a "step limit reached" notice

### Requirement: Turns can be cancelled
The caller SHALL be able to cancel a turn at any time. Cancellation SHALL stop streaming and SHALL prevent any tool that has not started from running.

#### Scenario: Cancel while streaming text
- **WHEN** the user cancels while the answer is streaming
- **THEN** streaming stops promptly and the partial answer is kept in the conversation marked as stopped

#### Scenario: Cancel before a pending tool runs
- **WHEN** the user cancels after the model requested a tool but before it ran
- **THEN** the tool never runs

### Requirement: Turns can carry a deadline
A caller MAY give a turn a deadline. When the deadline passes before the turn finishes, the agent SHALL return the partial result marked as "needs handoff", and SHALL let the turn be resumed later without repeating tools that already completed. Time spent waiting for the user to answer a confirmation or a system permission prompt SHALL NOT count toward the deadline.

#### Scenario: Deadline passes mid-turn
- **WHEN** a turn with a deadline is still running when the deadline passes
- **THEN** the caller receives the partial answer marked "needs handoff"

#### Scenario: Resumed turn does not repeat completed tools
- **WHEN** a turn marked "needs handoff" is resumed
- **THEN** tools that already completed are not run again and the turn continues to a final answer

### Requirement: Every turn receives current context
The agent SHALL include the current date, time, time zone and locale, and any context supplied by the user's memory and enabled plugins, in every request to the model.

#### Scenario: Relative dates resolve against today
- **WHEN** the user asks about "tomorrow"
- **THEN** the request sent to the model contains the current date and time zone

### Requirement: Turns are recorded in their conversation
The agent SHALL save every turn in its conversation as it runs, whatever surface started it: the user message, the assistant's answer with its status (streaming, complete, stopped, failed or needs handoff), the tool calls and results of the turn, and the result cards. Each saved message SHALL record the data policy and trust of the content it was built from.

#### Scenario: Turn is saved to its conversation
- **WHEN** a turn that called a tool completes
- **THEN** the conversation contains the user message, the tool call and its result, the final answer marked complete, and the result cards

#### Scenario: Failed turn keeps the user message
- **WHEN** a turn fails before the model produces any output
- **THEN** the user message is kept in the conversation and the assistant message is marked failed with the error's user-presentable message

### Requirement: Only one turn runs per conversation
A conversation SHALL have at most one running turn. Turns in different conversations MAY run at the same time.

#### Scenario: Second turn in a busy conversation
- **WHEN** a turn is started in a conversation that already has a running turn
- **THEN** the new turn is refused with a "busy" message and the running turn is not affected
