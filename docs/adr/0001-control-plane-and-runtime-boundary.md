# ADR-0001: Control plane and agent runtime boundary

Status: proposed (December 2026); revised 20 December 2026 (sleeping pod per agent replaces the worker pool; re-confirmed by [ADR-0019](0019-review-items-and-v1-guards.md)).

## Context
A personal agent needs a working directory, packages and files that survive between messages; a throw-away sandbox per turn loses them. The hub owns schedules, durable session state and recovery.

## Decision
- A stateful **hub** holds one actor per active agent; its mailbox serializes turns. Registry, access, schedules, quotas, audit and conversations live in PostgreSQL.
- One **agent pod** per agent runs Kumoren Engine with private `KUMOREN_HOME=/home/agent/.kumoren` and a short-lived turn token. Only personal pods have a `terminal` (no token, egress proxy); team and service pods have no terminal or writable shared state ([§6](../spec/06-hermes-lifecycle.md)).
- Pods scale to zero under §6 sleep guards; snapshots per [ADR-0028](0028-workspace-snapshots-two-archives.md); wake restores only a signed, ACL-filtered view.
- Heavy work runs as compute jobs ([ADR-0013](0013-control-and-compute-planes.md)).
- MVP: one active hub plus standby; leadership by PostgreSQL advisory lock; leader epoch in turn tokens, checked on writes.
- Rejected: always-on pods, stateless pool, per-user PVCs, multi-active hubs.

## Consequences
- Pods follow awake agents (about 100–170 at peak for 1,000 users).
- Wake target ≤ 10 s p95 under 2 GB; the UI pre-wakes on chat open.
- Unsaved files can be lost; recovery resumes from hub records, never blind replay ([ADR-0026](0026-hub-leadership-sessions-epoch.md)).
