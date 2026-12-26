# ADR-0014: Kumonren Engine — one native Gleam agent loop from v1

Status: accepted 2026-12-20; amended 2026-12-22, 2026-12-23 ([ADR-0051](0051-held-call-continues-once.md), [ADR-0056](0056-images-of-a-turn-in-postgres.md)) and 2026-12-24.

## Context
The model picks each step but must not rewrite evidence; waits may outlive the pod. Hermes is only a historical reference.

## Decision
- **Kumonren Engine** (Gleam, `apps/engine`) is the only engine: no Python adapter, fork, plugins or self-update.
- Full results stay at the hub under ACLs; summaries inherit restrictions and taint.
- Platform owns audit, budgets, ACLs, checkpoints; effectful calls run one at a time, each persisted **before dispatch**, executed only by the gateway. The model cannot grant rights or raise limits.
- Explicit model, no default; switch next turn ([ADR-0030](0030-model-endpoints-gateway-no-default.md)).
- At a wait: commit and yield; resume fresh after rechecking authority and budget ([ADR-0026](0026-hub-leadership-sessions-epoch.md)).
- The engine keeps no state ([ADR-0041](0041-launcher-and-volumes.md)); config read-only, skills are data.

## Alternatives
- Embedding another agent couples recovery to it. Two engines double replay tests.

## Consequences
- We own tool dispatch, context management and conformance to providers. See the [agent loop](../ARCHITECTURE.md#agent-loop).
- Release check: pod replaced mid-approval or mid-job resumes once, no replayed effect.

## Workers

Static `OneForOne` runs fixed claim loops. Workers restart with fresh keys, never turns. One idle worker polls. Empty polls rotate keys. After an unknown outcome, keep the key across all 204s until a grant or definitive refusal: retries can overtake the original. The hub serializes shared sandboxes because Stop affects every session. [Shutdown](../ARCHITECTURE.md#shutdown) hands off between steps.

## Loop (amended 2026-12-22)
We ported the [oh-my-pi](https://github.com/can1357/oh-my-pi) loop ([NOTICE](../../NOTICE)). Precedence: Kumonren ADRs, Omnara's executor architecture, oh-my-pi behaviour.

**Taken:** the turn loop, parallel batches of reads, live steering, pause and stop, one result per call, continuation from the journal, the output budget, context compaction (the hub plans it, the engine requests a paid summary).

**Left out:** telemetry, speculation, provider branches, CLI features, TUI and extensions.

**Differences:**
- An answer may hold several calls. Adjacent reads run in parallel; each effectful call runs alone, in answer order.
- A failed or timed-out `write`, `edit` or `tasks`, a timed-out or unrun `bash` and any unknown outcome stop the queue; a `bash` exit code does not. Skipped calls say so, committed with the failure.
- Journal dispatches before execution, including reads. Never retry an unknown outcome. For hub calls, check the send record ([ADR-0051](0051-held-call-continues-once.md)). Unstarted calls run after a restart unless an outcome is unknown.
- A truncated answer and its call refusals commit together.
- A turn ends with a typed reason; an empty budget and a wait for a person are distinct. A call held for a person has done nothing and runs when the turn continues.

## Conversation
[Steering](../ARCHITECTURE.md#agent-loop) belongs to the current turn, not a second queue. A batch boundary keeps running tools intact. Skipped results and corrections commit atomically. A paid reply missing from the journal replays before its input can change.

One planner budgets the [conversation](../ARCHITECTURE.md#agent-loop) and current turn together. A session summary can replace only whole earlier exchanges, never the current task. Its writer can resume from it; once it succeeds, later turns reuse it and read only later exchanges. A failed or stopped writer publishes nothing.

Amended 2026-12-25: the person's newest messages, within a quarter of the input after the opening, stay verbatim beside a summary. Others survive only retold; instructions keep restrictions verbatim. [Trigger](0094-work-that-starts-at-a-time.md) event data is not their words.

Turn summaries stay local: unfinished work would bypass the checked answer. No summary replaces evidence or changes the recovery journal.

The hub builds a session summary's paid request without tools and rechecks claim and plan before saving it. The engine can repeat the receipt, not publish its own text. That key cannot also write a journal batch or edit a result.

## Base tools (amended 2026-12-22)
`read`, `search`, `write`, `edit` and `bash` are ports of the oh-my-pi tools. Each call is one sandbox command through one port.

**Taken:** numbered lines with offset and limit, search by regular expression with a limit, replacement of an exact and unique text, a time limit and an exit code for bash, reports bounded in bytes.

**Left out:** hashline and patch edits, fuzzy matching and `replace_all` (one exact way to edit); LSP, archives, databases and internal URLs (bash has programs for files); terminals (background processes: [ADR-0102](0102-background-processes.md)); `.gitignore` in search.

**Differences:** arguments of the model reach a constant script as quoted positional arguments. `write`, `edit` and `bash` count as effects and run one at a time.