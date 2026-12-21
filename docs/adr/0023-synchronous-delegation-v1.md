# ADR-0023: Synchronous delegation to team and service agents in v1

Status: accepted (20 December 2026). Closes review B02.

## Context
Team credentials silently changed the payer, and a chain could grant rights lost upstream.

## Decision
- `ask_agent` is one synchronous hub edge to a team or service agent, never a personal agent;
  at most two edges; cycle check.
- Rights per hop = user rights ∩ narrowed parent rights ∩ target rights; new turn token per hop.
- Taint, deadline, cancellation and budget inherit; the original caller pays; chain audited.
- No asynchronous work left behind.
- Rules: [chapter 7](../spec/07-team-agents-and-tasks.md) §7.4–7.5.

## Consequences
- Team-credential MCP servers need a narrowable resource selector.
- `target_busy` is a metered outcome.
