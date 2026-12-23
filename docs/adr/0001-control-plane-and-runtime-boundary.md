# ADR-0001: Control plane and agent runtime boundary

Status: proposed 2026-12; revised 2026-12-20 (sleeping pod per agent; re-confirmed by [ADR-0019](0019-review-items-and-v1-guards.md)). Replaced since: the ban on volumes and the snapshots by [ADR-0041](0041-launcher-and-volumes.md); the shared pod of engine and terminal by a sandbox of its own ([ADR-0045](0045-openshell-sandbox.md), [ADR-0046](0046-kubernetes-sandbox-pod-per-agent.md)).

## Context
Personal agents need files and packages that survive between messages; the hub owns schedules, session state and recovery.

## Decision
- Stateful **hub**: one actor per active agent; its mailbox serializes turns. Registry, access, schedules, quotas, audit, conversations in PostgreSQL.
- One **agent pod** per agent runs Kumoren Engine with private `KUMOREN_HOME=/home/agent/.kumoren` and a short-lived turn token. Only personal pods have a `terminal` (no token, egress proxy); team and service pods have no terminal or writable shared state ([§6](https://github.com/i-Hun/kumoren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/06-hermes-lifecycle.md)).
- Pods scale to zero under §6 sleep guards; snapshots per [ADR-0028](0028-workspace-snapshots-two-archives.md); wake restores only a signed, ACL-filtered view.
- Heavy work: compute jobs ([ADR-0013](0013-control-and-compute-planes.md)).
- MVP: one active hub plus standby; leadership by PostgreSQL advisory lock; leader epoch in turn tokens, checked on writes.
- No always-on pods, stateless pool, per-user PVCs or multi-active hubs.

## Consequences
- ~100–170 awake pods at peak for 1,000 users. Wake ≤ 10 s p95 under 2 GB; UI pre-wakes on chat open.
- Unsaved files can be lost; recovery resumes from hub records, never blind replay ([ADR-0026](0026-hub-leadership-sessions-epoch.md)).
