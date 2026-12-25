# ADR-0018: Gleam hub, Wisp/Mist, Oban OSS and one PostgreSQL bridge

Status: accepted for the backend 2026-12-20. Ecto as the only way to the database is superseded by [ADR-0040](0040-one-repository-gleam-only.md), Oban is confirmed, with jobs added through `pog` and its tables in the schema `jobs`, by [ADR-0043](0043-job-queue-in-postgres.md). UI part superseded by [ADR-0036](0036-web-ui-vue-nuxt-pinia.md).

## Context
A committed job without dispatch strands a checkpoint; dispatch before commit starts ownerless work.

## Decision
- One BEAM release for hub, installer and executors. Gleam owns policy and APIs; Wisp/Mist serve HTTP and SSE.
- **Oban OSS** via thin Elixir FFI; Gleam decodes job data into `Result`. Permanent errors: terminal rejection; transient: back off to a finite limit; exhaustion: reconciliation. A worker crash never proves non-delivery.
- **Ecto SQL/Postgrex is the only hub PostgreSQL bridge**: schemas `hub` and `oban`, one Repo.
- One `Repo.transaction` per state change: epoch checks, domain writes, checkpoint join, outbox, `Oban.insert`; any error rolls back; acknowledge after commit. External I/O via fenced outbox consumers; dispatch queues stopped on standby.
- Delivery can repeat: recheck epochs, keys, permissions ([ADR-0026](0026-hub-leadership-sessions-epoch.md)).

## Consequences
- Tests cover enqueue failure, duplicates, leader loss. Measurements: [§3](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/03-components.md).