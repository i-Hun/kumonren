# ADR-0019: External review of the December design: v1 scope cuts, guards, and the rejected stateless chat agent

Status: accepted 2026-12-23, proposed 2026-12-20. Reasons restored 2026-12-23 from commit `5d6d9df`. Replaced since: the archives of item 7 and the pod of item 9 by [ADR-0041](0041-launcher-and-volumes.md), the approval for external writes of item 8 by [ADR-0079](0079-autonomy.md).

## Context
An external review of commit `24e71e2` made four groups of proposals; the numbers are its own. The owner asked for a verdict and a reason for each, and decided item 9 himself.

## Decision

### 6. Hub and UI stack: amended
Backend: [ADR-0018](0018-hub-gleam-otp.md); UI: [ADR-0036](0036-web-ui-vue-nuxt-pinia.md).

### 7. Smaller v1

| Proposal | Verdict | Reason |
|---|---|---|
| One archive of the workspace with a size limit, not deduplicated snapshots restored on demand | Accepted, as two archives | The private data of the engine is small and consistent, so it is saved after every turn, the rest on sleep or on request. Deduplication waits until wake-up measurements show the need |
| Only Kubernetes Jobs, no Podman and no runner protocol | Partly | Executors are modules of the hub, so v1 needs no protocol. `local` stays, because one computer is a goal. Runners in other networks come later |
| A personal access token or a static client of the company's identity provider for MCP, not dynamic registration | Accepted | The client is registered once or the hub issues the token, and agentgateway checks it. Dynamic registration comes later |
| Plain rolling Helm upgrades, not canary groups | Partly | Helm upgrades the services. It does not create agent pods, so their image is a setting of the hub: one for all, and a team may pin its own. That is the canary group, without more machinery |
| Interactive compute sessions after v1 | Already so | They were on the "later" list |

### 8. Missing guards: accepted
- Workspace size limit; "reset workspace, keep memory"; bounded model preview, the full result stays readable in parts ([§9](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/09-registry-skills-mcp.md)); sublimits per turn inside the root reservation, besides daily quotas ([§10](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/10-models-and-compute.md)).
- 429: bounded wait, then terminal `model_busy`; no resend.
- Turn timeout 15 minutes (jobs excluded); reaper; force reset. Secret scan; approval for external writes in tainted turns.

### 9. Stateless chat, pod only for code: rejected
Chat also needs working memory, skills and a private workspace. The same engine serves every turn ([ADR-0014](0014-kumonren-engine.md)). A checkpoint is a clean end of one run, not a suspended process, so it does not bring stateless chat back.

Pilot: ≥ 100 personal turns before expansion; reopen if protected context restricts ≥ 20 % of them.

## Consequences
- No runner protocol, dynamic client registration, snapshot deduplication or canary analysis in v1.
