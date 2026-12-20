# ADR-0019: External review of the December design: v1 scope cuts, guards, and the rejected stateless chat agent

> Post-probe amendment to `5d6d9df`: §4 and §10 distinguish a busy notice from a final error. No blind model retries.

Status: proposed (20 December 2026).

## Context
Google AI Mode reviewed commit `24e71e2` and made four groups of proposals.
The owner asked for "accepted / already there / rejected" with a reason for
each, and decided item 9 himself.

## Decision

### 6. Hub and UI stack: amended
Gleam on BEAM/OTP, Wisp/Mist for HTTP and SSE, Oban OSS through a thin Elixir
bridge and Ecto SQL/Postgrex ([ADR-0018](0018-hub-and-ui-elixir-liveview.md)).
The three-day slice measures performance and recovery only. The UI remains a
separate Vue 3/Nuxt/Pinia SPA ([ADR-0036](0036-web-ui-vue-nuxt-pinia.md)).

### 7. Smaller v1

| Proposal | Verdict | Reason |
|---|---|---|
| One `workspace.tar.zst` with a size limit instead of deduplicated, lazily restored snapshots | **accepted, in two parts** | v1: persistable `KUMOREN_HOME` data as one archive at every turn end (small, always consistent), the rest of the workspace as a second archive on sleep and on explicit save; hard size limit. Deduplication and lazy restore after the wake-up measurements show the need. |
| Only Kubernetes Jobs in v1, no Podman REST and no runner protocol | **partly accepted** | No separate runner protocol in v1: executors are modules of the hub release. The `local` executor stays, because single-machine mode is goal 2. Pull runners for other networks and GPU hosts come later (the GitLab Runner model stays the target). |
| PAT or static IdP registration instead of hub DCR | **accepted** | External MCP authentication follows [§5](../spec/05-identity-and-security.md); transport validation never replaces Hub authorization. Dynamic registration later. |
| Canary cohorts → plain rolling Helm upgrade | **partly accepted** | Hub, gateways and UI upgrade by rolling Helm. Agent pods are created by the hub, not Helm, so the runtime image is a hub setting: one global image plus an optional per-team pin (this is the cohort, no extra machinery). Automated canary analysis later. |
| Interactive compute sessions after v1 | **already there** | Section 14 lists interactive GPU sessions under "later". |

### 8. Missing guards: accepted
All added to architecture section 1.12:
- workspace size limit and a "reset workspace, keep memory" action
  (keeps eligible `KUMOREN_HOME` data, drops the rest);
- bounded model preview under [§9](../spec/09-registry-skills-mcp.md) `output_limit_bytes`;
  the separately authorized full artifact is not the inline preview;
- token and money sublimits within the single root reservation (§10), besides daily quotas;
- proven non-billable 429/`Retry-After` shaping at the model gateway: queue with a bounded wait,
  `model_busy` notice only during that wait, terminal `model_busy` at exhaustion or immediately
  on ambiguous billing. Apply [§10](../spec/10-models-and-compute.md) settlement and retry tests:
  inject sustained proven-free and ambiguous 429s; no resend after the terminal error;
- turn timeout (default 15 minutes of model and tool time, jobs excluded),
  a reaper for turns without heartbeat, and "Force reset session" in the UI;
- outbound argument scan for secrets and personal data, and an approval for any
  external write in a turn that read untrusted input (taint, as in Dictator).

### 9. Stateless chat, pod only for code: rejected
Chat also needs working memory, skills and a private workspace. Keep one sleeping
pod per agent with persistent `KUMOREN_HOME` data (ADR-0001) and the same
[Kumoren Engine](0014-agent-runtime-hermes-python.md) for every turn.
`state.db` is disposable; sessions and checkpoints are durable at the hub.
The proposed measurement (20 parallel wake-ups with a real 1.5 GiB
workspace of many files) stays only as the
check of the wake-up SLO (p95 ≤ 10 s, section 1.2), not as a fork between a
pool and a pod.

Update 20 December 2026. The engine contract in
[../spec/06-hermes-lifecycle.md §6.7](../spec/06-hermes-lifecycle.md#67-resume-api)
is required: a checkpoint is a clean yield of an isolated invocation, not a suspended stack. This does not
revive stateless chat. Separately, the pilot measures the fraction of personal
turns where protected context disables memory or skill writes or forces
`no_persist`. Report impacted and total distinct personal turns over a predeclared pilot window,
including failed turns, counting each turn once even on retry. Require at least 100 personal
turns before expansion (a decision floor, not statistical proof); incomplete telemetry or fewer
turns blocks expansion. At ≥ 20 % reopen this decision before expansion, never weaken protection.
Test one turn and 99 as insufficient; at 100 distinguish 19 from 20 impacted turns. Neither
update rewrites the rejected decision.

## Consequences
- v1 is smaller: no runner protocol, no DCR, no snapshot deduplication, no
  canary analysis.
- New hub work: guards in 8 (estimated at 1–2 k lines across hub and gateways).
