# ADR-0019: External review of the December design: v1 scope cuts, guards, and the rejected stateless chat agent

Status: proposed 2026-12-20.

## Context
An external review proposed scope cuts and guards; the owner decided item 9.

## Decision

### 6. Hub and UI stack: amended
Backend: [ADR-0018](0018-hub-gleam-otp.md); UI: [ADR-0048](0048-server-rendered-lustre.md).

### 7. Smaller v1
Snapshots: two size-limited archives ([ADR-0028](0028-workspace-snapshots-two-archives.md)); executors are hub modules, `local` stays; MCP auth: PAT or static IdP client; rolling Helm upgrades; runtime image global plus optional team pin.

### 8. Missing guards: accepted
- Workspace size limit; "reset workspace, keep memory"; bounded model preview ([§9](https://github.com/i-Hun/kumoren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/09-registry-skills-mcp.md)); sublimits inside the root reservation ([§10](https://github.com/i-Hun/kumoren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/10-models-and-compute.md)).
- 429: bounded wait, then terminal `model_busy`; no resend.
- Turn timeout 15 minutes (jobs excluded); reaper; force reset. Secret scan; approval for external writes in tainted turns.

### 9. Stateless chat, pod only for code: rejected
Reason: chat also needs working memory, skills and a private workspace. [ADR-0041](0041-launcher-and-volumes.md) proposes to reopen this item.

One sleeping pod per agent ([ADR-0001](0001-control-plane-and-runtime-boundary.md)). Pilot: ≥ 100 personal turns before expansion; reopen if ≥ 20 % are restricted by protected context.

## Consequences
- No runner protocol, DCR or snapshot deduplication in v1.