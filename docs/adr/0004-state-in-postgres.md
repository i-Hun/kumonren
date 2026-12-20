# ADR-0004: All platform state in one PostgreSQL

Status: proposed (December 2026); amended 20 December 2026 for agent workspaces
Amended 20 December 2026: there is no enterprise edition ([ADR-0021](0021-fully-open-source.md)); memory is a separate layer ([ADR-0020](0020-memory-layer.md)).

## Context
Per-user files and volumes made backups, migrations and node scheduling fragile;
a memory service that trusted client-supplied ids could not isolate users.

## Decision
One PostgreSQL (external HA recommended; CloudNativePG when bundled) holds
registry, sessions, memory, skills metadata, schedules, queue, usage, audit and
encrypted credentials; files go to an S3-compatible store. Row-level security by
owner; runtime workers have no database access. Full-text search first, pgvector
when needed. Backups are verified by automatic restore.

## Rejected
- Database per user: thousands of databases, slow migrations.
- SQLite file per user on volumes: volume attach and backup consistency problems.
- Separate vector database and message broker: more stateful systems on-prem.

## Consequences
PostgreSQL is the scaling limit; tiered isolation (DB per team, dedicated DB) is
an EE option behind the same `MemoryStore` and directory.

## Amendment (20 December 2026)
With an agent pod per user (ADR-0001), Hermes keeps its own working state
(session database, memory files, skills cache, working files) in the agent's
workspace. The workspace is not a volume but a snapshot chain in the object
store, taken at turn ends when Hermes is idle, so backups are consistent by
construction and there is no attach/detach. PostgreSQL stays the system of
record for registry, access, conversation record shown in the UI, schedules,
queue, jobs, usage, audit and credentials. Export and deletion of a user cover
both the rows and the snapshot chain in one operation. `MemoryStore` in
PostgreSQL remains the implementation for the stateless-pool alternative.
