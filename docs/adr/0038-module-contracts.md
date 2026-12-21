# ADR-0038: Bounded contexts and vertical slices

Status: accepted. Owner table mirrored in [chapter 3](../spec/03-components.md) §3.2.1.

## Context
A product surface is not a deployment boundary. Control Plane policy and state stay separate from
Compute Plane execution; start with named Gleam modules per release, not a service, queue or
database per feature.

## Decision
- Each context publishes types, commands, queries and events through its `api` module. A scenario
  groups validation, orchestration, local queries and tests. Pure local calculations need no
  interface; only replaceable dependencies get ports. The composition root wires implementations
  at build time or selects a registered adapter by configuration at startup; no runtime loading
  or live replacement.

| Owner | Exclusive writes and reads of internal state | Public example |
|---|---|---|
| Identity and policy | memberships, grants, approval decisions | authorize an exact operation |
| Sessions | leases, epochs, turn history, checkpoints | claim a turn; check and lock a fence |
| Schedules | trigger definitions and occurrence records | occurrence due |
| Planner | private cards, dependency graph and admission counters | admit a due card |
| Team board | shared tasks and assignments | publish an authorized copy |
| Workspace | project links, session references and handoff receipts | accept a selected artifact |
| Memory | logical namespaces, provenance, revocation and provider bindings | recall permitted evidence |
| Models / Compute respectively | route receipts / job state and output manifests | stream a selected model / submit a job |
| Audit / work infrastructure respectively | immutable evidence / Oban rows | append a receipt / enqueue work |

- No direct reads, joins, writes, migrations or imports of another module's internals; SQL in
  contract chapters states owner obligations.
- Within one PostgreSQL transaction the orchestrating slice calls owner APIs with an opaque
  transaction handle, never foreign SQL (Sessions locks the fence, Planner updates a card, the
  queue adapter inserts work on the same Ecto connection). Across releases: transactional outbox
  and idempotent inbox, no distributed transaction.
- Composite screens use authorized projections; an event reference is not a read grant.
- Gleam decides transitions; only the Elixir bridge owns the §11.7 `Ecto.Multi` and checked-out
  connection. The handle cannot escape its process or commit scope. Reject a detached owner call;
  an injected enqueue failure commits no domain or outbox row. External effects consume durable
  outbox records only after commit.
- Dependencies point from slices to public contracts and from implementations to local ports. The
  import graph is acyclic: publish facts instead of importing a caller; no synchronous event loop.
  Shared code is mechanical (IDs, codecs), never business rules or a common domain model.
- Planner `admit_due(Occurrence, Fence) -> Result(Admission, AdmissionError)` checks dependencies,
  priority, capacity and the unique occurrence under lock: duplicate returns the original
  admission, stale authority denies, a full slot defers. The worker rechecks authority; UI and
  scheduler never mutate cards.
- Memory `recall` resolves the authorized logical scope and rechecks sources after decoding hits.
  [MemoryPort](0020-memory-layer.md) binds to Hindsight or another conforming adapter; native
  banks and reflection optional; missing isolation fails closed; rebinding migrates no data.
- Models `stream(SelectedRoute, Request)` normalizes typed deltas, tool proposals, usage and
  terminal errors; swap the wire adapter, not the caller; require the requested model, approved
  destination and actual route receipt; no default or silent fallback.
- Compute `submit`, `status`, `cancel` take the same versioned job and operation identity for a
  Kubernetes runner or a replacement sandbox; check isolation, budgets and fencing before
  dispatch; reconcile unknown submission by key, never blindly resubmit.
- Vendor SDKs and raw FFI values end inside adapters. Public functions return domain values or
  explicit `Result` errors (denied, invalid, unsupported, stale, transient, unknown outcome); only
  safe transient operations retry.
- Process boundaries carry versioned commands and events with identity, correlation and schema
  version; decode before use, tolerate additive optional fields, reject unsupported majors and
  unknown mandatory variants without effects. Keep N and N−1 fixtures through rollout
  ([ADR-0037](0037-repository-boundaries.md)). OpenAPI stays the single HTTP authority; no parallel IDL.
- CI builds slices against public signatures and fakes, checks import cycles and export
  allowlists, enforces table ownership on SQL and migrations, rejects ownership-evading dynamic
  SQL and tests denied cross-owner access. Negative fixtures fail for a private import, foreign
  table read, cycle or shared business dependency. Identical consumer tests run against fake and
  production adapters (missing capabilities, malformed events, replay, revocation, timeout after
  commit, N/N−1); a replacement passes without editing consumers; real wiring is tested separately.

## Consequences
- Explicit contracts cost more than joins but contain change without network hops.
- Ideas only: [vertical slices](https://www.jimmybogard.com/vertical-slice-architecture/), [ports and adapters](https://alistair.cockburn.us/hexagonal-architecture/).
