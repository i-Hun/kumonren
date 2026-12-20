# ADR-0018: Gleam hub, Wisp/Mist, Oban OSS and one PostgreSQL bridge

Status: accepted for the backend (20 December 2026). Implements
[ADR-0002](0002-language-gleam-on-beam.md). The earlier UI proposals, including
[ADR-0010](0010-frontend-lustre.md), are superseded by
[ADR-0036](0036-web-ui-vue-nuxt-pinia.md). Historical comparison:
[references.md, section 3](../references.md#3-hub-and-ui-stack-candidates).

## Context

A committed job with no dispatch can strand a checkpoint. Dispatch before commit
can start work that has no owner. Sharing a database is necessary but not
sufficient: both writes must use the same checked-out connection and transaction.

## Decision

- Hub, installer and v1 executor modules ship in one BEAM release. Gleam owns
  policy, transitions and the APIs. Wisp on Mist serves HTTP and read-only SSE;
  writes use authenticated HTTP. `gleam_otp` supervises actors and streams.
  Wrap Kubernetes watch, OIDC (`oidcc`) and OpenTelemetry clients at typed
  boundaries. The UI consumes the versioned OpenAPI contract.
- Use **Oban OSS** for durable jobs, scheduling and bounded retries. A thin
  Elixir FFI hosts `Oban.Worker` callbacks. Pass job data as `Dynamic` to a
  Gleam decoder returning `Result`; validate version, identifiers and shape
  before domain code runs. Map success to completion, permanent decode or
  validation errors to a recorded terminal rejection, and transient failures
  to bounded backoff with a finite attempt limit and deadline. Surface exhaustion
  for reconciliation. Never treat a worker crash as proof of non-delivery.
- **Ecto SQL/Postgrex is the only hub PostgreSQL bridge.** Use schema `hub`
  and configure Oban with prefix `oban` in the same database and Repo.
  Hindsight has its own database and role. Dedicated lock and notification
  sessions use the same driver, outside transaction pooling (ADR-0026).
- Gleam decides the transition. The Elixir bridge owns `Ecto.Multi` under §11.7,
  in one `Repo.transaction`, **same BEAM process** and checked-out connection:
  run parameterized SQL for epoch checks, domain writes and the checkpoint join,
  persist the durable outbox, then `Oban.insert` for the required work. Roll back explicitly on any error
  including an unsuccessful insert result. No actor hop, second pool or detached
  task inside the transaction. Acknowledge only after commit.
  External I/O belongs to fenced outbox consumers. Keep dispatch queues stopped on
  standby; test failover without consuming retry budgets on inactive replicas.
- Oban delivery can repeat. Check leadership and session epochs, operation keys,
  domain uniqueness and current permissions at execution. Fence dispatch and
  reconcile unknown outcomes under ADR-0026. Queue uniqueness, pausing queues and
  OTP restarts are not substitutes for these checks.

## Rejected alternatives

A separate SQL client cannot join the Repo transaction by sharing a DSN. A custom
queue would duplicate scheduling, pruning and retry handling. A full Elixir shell
would move the API and domain out of Gleam; the smaller FFI still requires pinned
builds, decoder tests and explicit exception handling.

## Verification and cost

The [Gleam probe](../spec/gleam-probe.md) and [Oban probe](../spec/oban-probe.md)
cover the HTTP/actor and queue boundaries respectively. Inject failures on both sides of enqueue:
neither half may survive rollback. Test malformed arguments, duplicate delivery,
leader loss and retry exhaustion against real PostgreSQL.

The three-day slice is for **measurement only**: memory, throughput and recovery
under OIDC login, pod watch, SSE token streaming, reconnect with a pending approval
without resubmission, and streaming 5,000 log lines. A missed target changes the
implementation, not the stack. Follow [chapter 3](../spec/03-components.md#37-backend-measurements-adr-0018);
diff rendering and the 500-row table belong to the SPA suite in
[chapter 17](../spec/17-web-ui.md#1711-testing).
