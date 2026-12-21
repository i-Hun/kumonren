# ADR-0019: External review of the December design: v1 scope cuts, guards, and the rejected stateless chat agent

Status: proposed (20 December 2026).

## Context
An external review proposed scope cuts and guards; the owner decided item 9.

## Decision

### 6. Hub and UI stack: amended
Backend: [ADR-0018](0018-hub-and-ui-elixir-liveview.md); UI: [ADR-0036](0036-web-ui-vue-nuxt-pinia.md).

### 7. Smaller v1
- Snapshots: two size-limited archives ([ADR-0028](0028-workspace-snapshots-two-archives.md)).
- Executors are hub modules; `local` stays.
- MCP auth: PAT or static IdP client.
- Rolling Helm upgrades; runtime image global plus optional team pin.

### 8. Missing guards: accepted
- Workspace size limit; "reset workspace, keep memory".
- Bounded model preview ([§9](../spec/09-registry-skills-mcp.md)).
- Sublimits inside the root reservation ([§10](../spec/10-models-and-compute.md)).
- 429 shaping: bounded wait, then terminal `model_busy`; no resend.
- Turn timeout 15 minutes, jobs excluded; reaper; force reset.
- Secret scan; approval for external writes in tainted turns.

### 9. Stateless chat, pod only for code: rejected
One sleeping pod per agent ([ADR-0001](0001-control-plane-and-runtime-boundary.md)). Pilot: ≥ 100 personal turns before expansion; if ≥ 20 % are restricted by protected context, reopen.

## Consequences
- No runner protocol, DCR or snapshot deduplication in v1.
