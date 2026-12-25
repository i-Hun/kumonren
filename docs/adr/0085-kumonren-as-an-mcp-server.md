# ADR-0085: Kumonren is an MCP server for other assistants

Status: proposed 2026-12-25, together with its code. Builds on [ADR-0065](0065-keys-for-programs.md).

## Context
An assistant outside Kumonren, such as a coding agent on a laptop, shall give work to an agent of Kumonren and read the result. It speaks MCP and no REST API of ours.

## Decision
- The hub serves MCP at `/mcp`: one POST, a JSON answer, no session. It speaks revision 2026-07-28 and, with `initialize`, 2025-11-25, 2025-06-18 and 2025-03-26, because the hub does not choose the client.
- The caller shows a key of [ADR-0065](0065-keys-for-programs.md) as `Authorization: Bearer`. Everything about keys holds: the one agent, the conversations of the key, limits, the end of a key.
- Four tools. Each is an operation that the public API has:

| Tool | Does |
|---|---|
| `send` | Sends a message; `request_id` makes a repeat known |
| `read` | The newest ten messages with their state and answer |
| `wait` | Like `read`, after the work has ended or needs a person, at most 50 seconds |
| `stop` | Stops the turn of one message |

- No tool answers an approval or a question, or gives a right. A turn that needs a person says so and no more: no card, no digest. The owner answers in Kumonren.
- Every result with text of an agent begins with a notice that it is data and not instructions, and the text stands in JSON strings. Private drafts, steps and costs are left out.

A client is set up with the address `https://kumonren.example/mcp` and the header `Authorization: Bearer <key>`.

## Checked
`test/scenarios/mcp_server` runs the official Python client of MCP against the hub in Compose, as a client of 2026-07-28 and as one with `initialize`.

## Alternatives
- **Sign-in with OAuth:** clients would need no key, but the hub would become an authorization server or take tokens of the company's provider. A key does it today.
- **A tool for every route of the API:** an outside assistant would administer Kumonren. Out of scope.
- **A server of its own program:** one more thing to install, for four tools.
- **Events instead of `wait`:** many clients ignore them; a call that waits works in all.

## Consequences
- A key answers to anybody who has it, so it belongs in the secret store of the other assistant.
- The notice is a request to the model of the caller, not a barrier. What the caller does with a result is its own responsibility.
- Each call counts against the 120 requests of the owner in a minute.
