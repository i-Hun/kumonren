# ADR-0023: Synchronous delegation to team and service agents in v1

Status: accepted 2026-12-20. Closes review B02.

## Context
Team credentials silently changed the payer; a chain could grant rights lost upstream.

## Decision
- `ask_agent` is one synchronous hub edge to a team or service agent, never a personal agent; at most two edges; cycle check.
- Rights per hop = user rights ∩ narrowed parent rights ∩ target rights; new turn token per hop.
- Taint, deadline, cancellation and budget inherit; the original caller pays; chain audited.
- No asynchronous work left behind.
- Rules: [§7](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/07-team-agents-and-tasks.md) §7.4–7.5.

## Consequences
- Team-credential MCP servers need a narrowable resource selector. `target_busy` is a metered outcome.
