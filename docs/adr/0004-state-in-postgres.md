# ADR-0004: Platform state in PostgreSQL and versioned object storage

Status: proposed (December 2026); amended 20 December 2026.

## Context
Per-user files and volumes made backups, migrations and scheduling fragile; a memory service trusting client-supplied ids could not isolate users.

## Decision
- One PostgreSQL database (external HA recommended; CloudNativePG when bundled): schema `hub` (registry, sessions, governed memory, skills metadata, schedules, jobs, usage, audit, encrypted credentials) and `oban`.
- Coupled writes use Ecto SQL/Postgrex in one transaction ([ADR-0027](0027-job-checkpoint-join-one-database.md)). Hindsight has its own database and role.
- Only the hub accesses S3; engine pods have no platform database access. Row-level security by owner; full-text search first, pgvector where needed.
- Workspaces survive as two archives under one manifest ([ADR-0028](0028-workspace-snapshots-two-archives.md)); SQLite `state.db` is a disposable cache.
- Export and deletion are tracked workflows, not cross-store transactions: fence per [§13](../spec/13-operations-and-recovery.md) before acknowledging deletion; verify all receipts before completion; never publish a partial export or reopen a denied view.
- Rejected: database or SQLite file per user; separate vector database or broker.

## Consequences
- PostgreSQL carries queue and domain load; scale and back up both schemas together; never split transactional enqueue across databases. Backups are verified by restore.
