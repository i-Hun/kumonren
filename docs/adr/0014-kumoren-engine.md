# ADR-0014: Kumoren Engine — one native Gleam agent loop from v1

Status: accepted 2026-12-20; amended 2026-12-22 and 2026-12-23 ([ADR-0051](0051-held-call-continues-once.md), [ADR-0056](0056-images-of-a-turn-in-postgres.md)).

## Context
The model picks the next step but must not rewrite evidence; waits may outlive the pod. Hermes is a historical reference only.

## Decision
- **Kumoren Engine** (Gleam, `apps/engine`) is the only engine: no Python adapter, fork, plugins or self-update.
- Full results stay at the hub under ACLs; summaries inherit restrictions and taint.
- Platform owns audit, budgets, ACLs, checkpoints; at most one effectful call per invocation, persisted **before dispatch**, executed only by the gateway. The model cannot grant rights or raise limits.
- Explicit model, no default; switch at next turn ([ADR-0030](0030-model-endpoints-gateway-no-default.md)).
- At a wait: commit and yield; resume fresh after rechecking authority and budget ([ADR-0026](0026-hub-leadership-sessions-epoch.md)).
- The engine keeps no state ([ADR-0041](0041-launcher-and-volumes.md)); config read-only, skills are data.

## Alternatives
- Embedding another agent couples recovery to its control flow. Two engines double replay tests.

## Consequences
- We own tool dispatch, context management and conformance to providers. The loop itself is described in [ARCHITECTURE.md](../ARCHITECTURE.md#agent-loop).
- Release check: pod replaced mid-approval or mid-job resumes once, no replayed effect.

## Workers

Static `OneForOne` runs fixed claim loops. Workers restart with fresh keys, never turns. Ordinary empty polls rotate keys. After an unknown outcome, keep the key across all 204s until a grant or definitive refusal: retries can overtake the original. The hub serializes shared sandboxes because Stop affects every session. [Shutdown](../ARCHITECTURE.md#shutdown) hands off between steps.

## Loop (amended 2026-12-22)
We ported the [oh-my-pi](https://github.com/can1357/oh-my-pi) loop ([NOTICE](../../NOTICE)). Kumoren ADRs take precedence over Omnara's executor architecture, then oh-my-pi behaviour.

**Taken:** the turn loop, parallel batches of reads, live steering, pause and stop, one result per call, continuation from the journal, the output budget, context compaction (the hub plans it, the engine requests a paid summary).

**Left out:** telemetry, speculation, provider branches, CLI features, TUI and extensions.

**Differences:**
- A model answer may hold several calls, at most one of them effectful; further effects are refused.
- Journal dispatches before execution, including reads. Never retry an unknown outcome. For hub calls, check the send record ([ADR-0051](0051-held-call-continues-once.md)). Unstarted calls may run.
- A truncated answer and its call refusals commit together.
- A turn ends with a typed reason; an empty budget and a wait for a person are their own ends. A call held for a person has done nothing and runs when the turn continues.

## Conversation
[Steering](../ARCHITECTURE.md#agent-loop) belongs to the current turn, not a second queue. A batch boundary keeps running tools intact. Skipped results and corrections commit together: after a crash the next engine sees either pending messages or their journal entries, never both. A paid reply missing from the journal replays before its input can change.

One planner budgets the [conversation](../ARCHITECTURE.md#agent-loop) and current turn together. A session summary can replace only whole earlier exchanges, never the current task. The writing turn can resume from it; once that turn succeeds, later turns reuse it and read only the exchanges after its cut. They do not pay to summarise the same prefix again. A failed or stopped writer publishes nothing.

Summaries of steps within a turn stay local. They may contain tool data and unfinished work, so promoting them to the session would bypass the checked answer. Neither kind of summary replaces the underlying evidence or changes the engine's recovery journal.

For a session summary the hub builds the paid request from the planned exchanges, without tools. It checks the claim and plan again before saving the model's text. The engine can repeat the receipt but cannot publish its own text. The same key cannot also write a journal batch or edit a result.

## Base tools (amended 2026-12-22)
`read`, `search`, `write`, `edit` and `bash` are ports of the oh-my-pi tools. Each call is one command in the sandbox, through one port.

**Taken:** numbered lines with offset and limit, search by regular expression with a limit, replacement of an exact and unique text, a time limit and an exit code for bash, reports bounded in bytes.

**Left out:** hashline and patch edits, fuzzy matching and `replace_all` (one exact way to edit); LSP, archives, databases and internal URLs (bash has programs for files); background jobs and terminals (a turn waits for its call); `.gitignore` in search.

**Differences:** arguments of the model reach a constant script as quoted positional arguments. `write`, `edit` and `bash` count as effects, so an answer holds at most one of them.