# ADR-0004: All platform state in one PostgreSQL

Status: proposed (December 2026)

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
