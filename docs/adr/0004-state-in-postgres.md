# ADR-0004: Platform state in PostgreSQL and versioned object storage

Status: proposed (December 2026); amended 20 December 2026 for agent workspaces
Amended 20 December 2026: there is no enterprise edition ([ADR-0021](0021-fully-open-source.md)); memory is a separate layer ([ADR-0020](0020-memory-layer.md)).

## Context
Per-user files and volumes made backups, migrations and node scheduling fragile;
a memory service that trusted client-supplied ids could not isolate users.

## Decision
One PostgreSQL database (external HA recommended; CloudNativePG when bundled)
holds registry, sessions, governed memory, skills metadata, schedules, jobs,
usage, audit and encrypted credentials in `hub`, and Oban OSS in `oban`.
Use Ecto SQL/Postgrex and the Elixir-owned §11.7 transaction for coupled writes (ADR-0027).
Hindsight uses a separate database and role. The hub alone accesses S3; engine
pods have no platform database access. Apply row-level security by owner,
full-text search first and pgvector where needed. Verify backups by restore.

## Rejected
- Database per user: thousands of databases, slow migrations.
- SQLite file per user on volumes: volume attach and backup consistency problems.
- Separate vector database and message broker: more stateful systems on-prem.

## Consequences
PostgreSQL carries the queue load as well as domain traffic. Scale and back up
both schemas together. Do not split transactional enqueue across databases.

## Amendment (20 December 2026)
With one sleeping pod per agent (ADR-0001), working memory files, skill data and
working files survive through two archives under one manifest (ADR-0028).
SQLite `state.db` is a disposable local cache, not backed up or restored.
The hub owns the conversation record. Export and deletion are tracked workflows, not
cross-store transactions. Fence disclosure by §13.6.6 before acknowledging deletion;
commit local progress and durable outbox together. Verify Hindsight and snapshot receipts
before reporting completion. Lose one receipt: keep the request pending and reconcile;
never publish a partial export or reopen a denied view.
