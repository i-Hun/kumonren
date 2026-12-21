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
- `KUMOREN_HOME` private, config read-only, skills are data, `state.db` disposable ([§6](../spec/06-hermes-lifecycle.md)).

## Consequences
- Release check: pod replaced mid-approval or mid-job resumes once, no replayed effect.
