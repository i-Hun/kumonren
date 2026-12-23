# ADR-0014: Kumoren Engine — one native Gleam agent loop from v1

Status: accepted 2026-12-20.

## Context
The model picks the next step but must not rewrite evidence; waits may outlive the pod. Hermes is a historical reference only.

## Decision
- **Kumoren Engine** (Gleam, `kumoren-runtime`) is the only engine: no Python adapter, fork, plugins or self-update.
- Full results stay at the hub under ACLs; summaries inherit restrictions and taint.
- Platform owns audit, budgets, ACLs, checkpoints; at most one effectful call per invocation, persisted **before dispatch**, executed only by the gateway. The model cannot grant rights or raise limits.
- Explicit model, no default; switch at next turn ([ADR-0030](0030-model-endpoints-gateway-no-default.md)).
- At a wait: commit and yield; resume fresh after rechecking authority and budget ([ADR-0026](0026-hub-leadership-sessions-epoch.md)).
- `KUMOREN_HOME` private, config read-only, skills are data, `state.db` disposable ([§6](https://github.com/i-Hun/kumoren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/06-hermes-lifecycle.md)).

## Alternatives
- **Embed an existing personal agent:** ties recovery and permissions to its internal control flow.
- **Two engines:** double the matrix of policy and replay tests.

## Consequences
- We own tool dispatch, context management and conformance to providers. The loop itself is described in [ARCHITECTURE.md](../ARCHITECTURE.md#agent-loop).
- Release check: pod replaced mid-approval or mid-job resumes once, no replayed effect.

## Loop (amended 2026-12-22)
The loop is a port of the [oh-my-pi](https://github.com/can1357/oh-my-pi) turn loop, not our own design after FreeHand: the owner chose a mature and capable one ([NOTICE](../../NOTICE)). On conflict, Kumoren ADRs come first, then the executor architecture of Omnara, then oh-my-pi behaviour.

**Taken:** the turn loop, parallel batches of reads, live steering, pause and stop, one result per call, continuation from the journal, the output budget, context compaction (the hub plans it, the engine requests a paid summary).

**Left out:** telemetry (we have OTel); speculative execution (no effect before the journal); provider branches (one OpenAI-compatible gateway); soft tool requirements, harmony and cursor (tied to single providers and CLIs); TUI and extensions.

**Differences:**
- A model answer may hold several calls, at most one of them effectful; further effects are refused.
- Every call that starts, reads included, is journaled before its batch. After a crash a started call without a result has an unknown outcome and is not run again; a call not started may run.
- The journal stores each list of entries whole or not at all, so an answer cut by the output limit is saved together with the refusals of its calls.
- A turn ends with a typed reason; an empty budget and a wait for a person are their own ends. A call held for a person has done nothing and runs when the turn continues.

## Conversation
[Steering](../ARCHITECTURE.md#agent-loop) belongs to the current turn, not a second queue. A batch boundary keeps running tools intact. Skipped results and corrections commit together: after a crash the next engine sees either pending messages or their journal entries, never both. A paid reply missing from the journal replays before its input can change.

One planner budgets the [conversation](../ARCHITECTURE.md#agent-loop) and current turn together. A session summary can replace only whole earlier exchanges, never the current task. The writing turn can resume from it; once that turn succeeds, later turns reuse it and read only the exchanges after its cut. They do not pay to summarise the same prefix again. A failed or stopped writer publishes nothing.

Summaries of steps within a turn stay local. They may contain tool data and unfinished work, so promoting them to the session would bypass the checked answer. Neither kind of summary replaces the underlying evidence or changes the engine's recovery journal.

For a session summary the hub builds the paid request from the planned exchanges, without tools. It checks the claim and plan again before saving the model's text. The engine can repeat the receipt but cannot publish its own text. The same key cannot also write a journal batch or edit a result.

## Base tools (amended 2026-12-22)
`read`, `search`, `write`, `edit` and `bash` are ports of the oh-my-pi tools. Each call is one command in the sandbox, through one port.

**Taken:** numbered lines with offset and limit, search by regular expression with a limit, replacement of an exact and unique text, a time limit and an exit code for bash, reports bounded in bytes.

**Left out:** hashline and patch edits, fuzzy matching and `replace_all` (one exact way to edit); LSP, images, archives, databases and internal URLs (bash has programs for files); background jobs and terminals (a turn waits for its call); `.gitignore` in search.

**Differences:** arguments of the model reach a constant script as quoted positional arguments. `write`, `edit` and `bash` count as effects, so an answer holds at most one of them.