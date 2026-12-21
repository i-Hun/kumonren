# ADR-0018: Gleam hub, Wisp/Mist, Oban OSS and one PostgreSQL bridge

Status: accepted for the backend (20 December 2026). UI part superseded by [ADR-0036](0036-web-ui-vue-nuxt-pinia.md).

## Context
A committed job without dispatch strands a checkpoint; dispatch before commit starts ownerless work.

## Decision
- One BEAM release for hub, installer and executors. Gleam owns policy and APIs; Wisp/Mist serve HTTP and SSE.
- **Oban OSS** via a thin Elixir FFI; Gleam decodes job data into `Result`. Permanent errors are terminal rejections; transient ones back off to a finite limit; exhaustion goes to reconciliation. A worker crash never proves non-delivery.
- **Ecto SQL/Postgrex is the only hub PostgreSQL bridge**: schemas `hub` and `oban`, one Repo.
- One `Repo.transaction` per state change: epoch checks, domain writes, checkpoint join, outbox, `Oban.insert`; any error rolls back; acknowledge after commit. External I/O goes to fenced outbox consumers; dispatch queues stay stopped on standby.
- Delivery can repeat: recheck epochs, keys and permissions ([ADR-0026](0026-hub-leadership-sessions-epoch.md)).

## Consequences
- Test enqueue failures, duplicates and leader loss. Measurements: [§3](../spec/03-components.md).
