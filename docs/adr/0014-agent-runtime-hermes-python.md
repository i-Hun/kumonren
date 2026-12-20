# ADR-0014: Agent runtime: Hermes in Python now, a BEAM runtime as a possible second implementation

Status: proposed (20 December 2026)
Amended 20 December 2026: the hub is Elixir ([ADR-0018](0018-hub-and-ui-elixir-liveview.md)), so the possible second runtime is an Elixir agent loop; a stateless Hermes for chat was rejected ([ADR-0019](0019-review-items-and-v1-guards.md)).

## Context
The project owner asked whether the agent runtime should also be written in
Gleam, given that Hermes will be customized anyway. Facts checked in December
2026 on the `NousResearch/hermes-agent` main branch (release v1.0.7,
18 December 2026): about 1.33 M lines of non-test Python, of which `agent/`
≈196 k, `tools/` ≈93 k, `gateway/` ≈165 k, `terminal_backends/` ≈20 k and
`hermes_cli/` ≈394 k. A Kumoren agent needs only a fraction: the agent loop,
prompt assembly, memory and skills handling, built-in file and terminal tools,
an MCP client and one channel adapter. Independent review (Google AI Mode, two
threads) put a minimal Gleam agent loop at 5–10 k lines if provider formats and
MCP plumbing stay behind the model gateway and the MCP hub. Gleam MCP libraries
exist but are young: `mcp_server` 0.10.0, `mcp_client` 0.1.0.

With the agent pod per user (ADR-0001), Hermes runs unchanged against its own
workspace, so the earlier "Hermes as a library behind a storage adapter"
rewrite of its file model is no longer needed.

## Decision
- Use a version-pinned Python embedding, not a fork or a portable call stack.
  The [upstream experiment](../spec/hermes-probe.md) shows why: native waits are
  process-local and an unanswered call may be repaired on resume. Reject mixed or parallel effect batches. Persist the
  accepted assistant message, stable operation keys and pending state **before**
  dispatch. Only the gateway executes an approved effect. A fresh invocation
  receives completed history with matched results; unknown outcomes require
  reconciliation, not another dispatch. The hub and gateways enforce the ledger
  and model claim, not optional hooks. Re-run the probes and adapter tests on
  each release candidate; an unverified build cannot ship.
- v1 runs **upstream Hermes (Python)** in the agent pod, tracking releases.
  Our Python code is a thin package, `kumoren-runtime`: a channel adapter that
  takes turns from the hub, configuration that points models at the model
  gateway and tools at the MCP hub, a terminal backend that executes in the
  `terminal` container, and the `compute` tools of ADR-0013.
- Changes Hermes needs go upstream first; a fork carries only what upstream
  rejects, with a rebase per release gated by evals (section 9).
- The runtime contract (turn intake, events, checkpoints, job tools) is
  versioned and runtime-neutral, so a **Elixir agent loop** can be added later as
  a second runtime and compared on the same eval suites.

## Rejected
- Rewriting the runtime in Gleam now: 5–10 k lines of our own plus the skills
  ecosystem compatibility we would have to re-create (SKILL.md semantics, tool
  behaviour, memory conventions), with no eval baseline to prove parity; the
  time goes to the hub, which nobody else provides.
- Hard fork of Hermes: upstream changes daily (canary builds) and ships
  releases often; a fork diverges within months.
- Hermes as a library in a stateless pool: requires replacing its file model
  with a storage API, a larger change than a fork.

## Consequences
- Elixir for the hub, Vue/Nuxt with TypeScript for the UI, Python for the adapter.
- Hermes quality and speed of change are inherited, including its bugs.
- Would change it: upstream turning away from the features we rely on, fork
  debt larger than one person-week per release, or an Elixir loop that passes the
  same evals at lower cost.
