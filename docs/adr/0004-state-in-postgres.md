# ADR-0004: Platform state in PostgreSQL

Status: accepted 2026-12-23, proposed 2026-12; amended 2026-12-20 and 2026-12-21 (no longer tied to Oban and Ecto, [ADR-0044](0044-gleam-core-elixir-packages.md)). [ADR-0041](0041-launcher-and-volumes.md) replaces the workspace archives, [ADR-0052](0052-no-object-storage-yet.md) dropped object storage, [ADR-0071](0071-large-bytes-in-s3.md) brings it back for files. Not built yet: row-level security, Hindsight, export and deletion.

## Context
Per-user files made backups and migrations fragile; a memory service trusting client ids could not isolate users.

## Decision
- One PostgreSQL database (external HA recommended; CloudNativePG when bundled): one schema per module (registry, sessions, governed memory, skills metadata, schedules, jobs, usage, audit, encrypted credentials).
- Coupled writes: one transaction through `pog` ([ADR-0027](0027-job-checkpoint-join-one-database.md)). Hindsight: own database and role.
- Engine pods have no platform database access. Row-level security by owner; full-text search first, pgvector where needed.
- Workspaces: a disk per personal agent ([ADR-0041](0041-launcher-and-volumes.md)); the engine keeps no state.
- Export and deletion are tracked workflows, not cross-store transactions: fence per [§13](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/13-operations-and-recovery.md) before acknowledging deletion; verify all receipts before completion; never publish a partial export or reopen a denied view.
- No database or SQLite file per user; no separate vector database or broker.

## Consequences
- All schemas scale and back up together; transactional enqueue never spans databases; backups verified by restore.
