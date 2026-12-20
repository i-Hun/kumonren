# ADR-0019: External review of the December design: v1 scope cuts, guards, and the rejected stateless chat agent

Status: proposed (20 December 2026).

## Context
Google AI Mode reviewed commit `24e71e2` and made four groups of proposals.
The owner asked for "accepted / already there / rejected" with a reason for
each, and decided item 9 himself.

## Decision

### 6. Hub and UI stack: accepted
Elixir with Phoenix LiveView, Oban and Ecto on BEAM, architecture unchanged.
Recorded in [ADR-0018](0018-hub-and-ui-elixir-liveview.md) with the slice as
the confirmation test. Update 20 December 2026: the UI part (LiveView) is
superseded by [ADR-0036](0036-web-ui-vue-nuxt-pinia.md); the UI is a separate
Vue 3/Nuxt/Pinia SPA.

### 7. Smaller v1

| Proposal | Verdict | Reason |
|---|---|---|
| One `workspace.tar.zst` with a size limit instead of deduplicated, lazily restored snapshots | **accepted, in two parts** | v1: `HERMES_HOME` as one archive at every turn end (small, always consistent), the rest of the workspace as a second archive on sleep and on explicit save; hard size limit. Deduplication and lazy restore after the wake-up measurements show the need. |
| Only Kubernetes Jobs in v1, no Podman REST and no runner protocol | **partly accepted** | No separate runner protocol in v1: executors are modules of the hub release. The `local` executor stays, because single-machine mode is goal 2. Pull runners for other networks and GPU hosts come later (the GitLab Runner model stays the target). |
| PAT or a static IdP client with JWT checked at agentgateway instead of DCR / OAuth AS in the hub | **accepted** | v1: external MCP clients use a client registered once in the company IdP, or personal access tokens issued by the hub; agentgateway validates the JWT. Dynamic client registration later. |
| Canary cohorts → plain rolling Helm upgrade | **partly accepted** | Hub, gateways and UI upgrade by rolling Helm. Agent pods are created by the hub, not Helm, so the runtime image is a hub setting: one global image plus an optional per-team pin (this is the cohort, no extra machinery). Automated canary analysis later. |
| Interactive compute sessions after v1 | **already there** | Section 14 lists interactive GPU sessions under "later". |

### 8. Missing guards: accepted
All added to architecture section 1.12:
- workspace size limit and a "reset workspace, keep memory" action
  (keeps `HERMES_HOME`, drops the rest);
- truncation of MCP tool output in the MCP hub (default 16 KB to the model, the
  full result stored as an artifact the agent can page through);
- per-turn fuse on tokens and money at the model gateway, besides daily quotas;
- 429/`Retry-After` shaping at the model gateway: queue with a bounded wait,
  then a clear message in the UI ("model busy, retrying in N s");
- turn timeout (default 15 minutes of model and tool time, jobs excluded),
  a reaper for turns without heartbeat, and "Force reset session" in the UI;
- outbound argument scan for secrets and personal data, and an approval for any
  external write in a turn that read untrusted input (taint, as in Dictator).

### 9. Stateless Hermes for chat, pod only for code: rejected
Rejected by the project owner. The premise "80–90 % of use is chat and MCP
without files" is wrong for Kumoren: Hermes is valuable because it
accumulates — skills it evolves, `MEMORY.md`/`USER.md`, the `state.db` session
store, memory plugins — and all of that is files in `HERMES_HOME`. "Hermes
without state" means rewriting Hermes, which contradicts
[ADR-0014](0014-agent-runtime-hermes-python.md). The pod per agent with a
persistent `HERMES_HOME` stays (ADR-0001). The proposed measurement (20
parallel wake-ups with a real 1.5 GB workspace of many files) stays only as the
check of the wake-up SLO (p95 ≤ 10 s, section 1.2), not as a fork between a
pool and a pod.

Update 20 December 2026. The adapter contract in
[../spec/06-hermes-lifecycle.md §6.7](../spec/06-hermes-lifecycle.md#67-resume-api)
is required: unchanged Hermes v1.0.0 has no native pause, so a checkpoint is a
clean yield of an isolated invocation, not a suspended stack. This does not
revive stateless chat. Separately, the pilot measures the fraction of personal
turns where protected context disables memory or skill writes or forces
`no_persist`, reporting impacted turns and total personal turns over a nonzero
sample. A fraction ≥ 20 % reopens this section before expansion. Neither update
rewrites the rejected decision.

## Consequences
- v1 is smaller: no runner protocol, no DCR, no snapshot deduplication, no
  canary analysis.
- New hub work: guards in 8 (estimated at 1–2 k lines across hub and gateways).
