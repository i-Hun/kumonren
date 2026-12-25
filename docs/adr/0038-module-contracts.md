# ADR-0038: Bounded contexts and vertical slices

Status: accepted; amended 2026-12-21 (no longer tied to Oban and Ecto, [ADR-0044](0044-gleam-core-elixir-packages.md)), 2026-12-22 (History). Owner table mirrored in [chapter 3](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/03-components.md) §3.2.1.

## Context
Product surfaces are not deployment boundaries: Control Plane policy and state stay apart from Compute Plane execution; contexts are Gleam modules per release, not a service, queue or database per feature.

## Decision
- Each context publishes types, commands, queries and events in its public file ([CODE.md](../CODE.md)); a scenario groups validation, orchestration, local queries and tests. Only replaceable dependencies get ports. The composition root wires implementations at build time or selects a registered adapter by configuration at startup; no runtime loading or live replacement.

| Owner | Exclusive internal state | Public example |
|---|---|---|
| Identity and policy | memberships, grants, approval decisions | authorize an exact operation |
| Sessions | leases, epochs | claim a turn; check and lock a fence |
| History | events and checkpoints of a turn | record an event |
| Schedules | triggers, occurrence records | occurrence due |
| Planner | private cards, dependency graph, admission counters | admit a due card |
| Team board | shared tasks, assignments | publish an authorized copy |
| Workspace | project links, session references, handoff receipts | accept a selected artifact |
| Memory | logical namespaces, provenance, revocation, provider bindings | recall permitted evidence |
| Models / Compute | route receipts / job state, output manifests | stream a selected model / submit a job |
| Audit / work infrastructure | immutable evidence / job rows | append a receipt / enqueue work |

- No direct reads, joins, writes, migrations or imports of another module's internals; SQL in contract chapters states owner obligations.
- In one PostgreSQL transaction the orchestrating slice calls owner APIs with an opaque transaction handle, never foreign SQL (Sessions locks the fence, Planner updates a card, the queue inserts a job on the same connection). Across releases: transactional outbox and idempotent inbox, no distributed transaction.
- Composite screens use authorized projections; an event reference is not a read grant.
- `storage.transaction` alone owns the connection of a transaction; the handle cannot escape its process or commit scope. A detached owner call is rejected; an injected enqueue failure commits no domain or outbox row; external effects consume outbox records only after commit.
- Dependencies point to public contracts and local ports; acyclic import graph (publish facts, never import a caller; no synchronous event loop). Shared code is mechanical (IDs, codecs), never business rules or a common domain model.
- Planner `admit_due(Occurrence, Fence) -> Result(Admission, AdmissionError)` checks dependencies, priority, capacity and the unique occurrence under lock: duplicate → original admission; stale authority → deny; full slot → defer. The worker rechecks authority; UI and scheduler never mutate cards.
- Memory `recall` resolves the authorized logical scope and rechecks sources after decoding hits. [MemoryPort](0020-memory-layer.md) binds Hindsight or another conforming adapter; native banks and reflection optional; missing isolation fails closed; rebinding migrates no data.
- Models `stream(SelectedRoute, Request)` normalizes typed deltas, tool proposals, usage and terminal errors; swap the wire adapter, not the caller; require the requested model, approved destination and actual route receipt; no default or silent fallback.
- Compute `submit`, `status`, `cancel` take one versioned job and operation identity for a Kubernetes runner or replacement sandbox; check isolation, budgets, fencing before dispatch; reconcile unknown submission by key, never blind resubmit.
- Vendor SDKs and raw FFI values stay inside adapters. Public functions return domain values or explicit `Result` errors (denied, invalid, unsupported, stale, transient, unknown outcome); only safe transient operations retry.
- Process boundaries carry versioned commands and events with identity, correlation, schema version: decode before use; tolerate additive optional fields; reject unsupported majors and unknown mandatory variants without effects; keep N and N−1 fixtures through rollout ([ADR-0037](0037-repository-boundaries.md)). OpenAPI is the single HTTP authority; no parallel IDL.
- CI builds slices against public signatures and fakes; checks import cycles and export allowlists; enforces table ownership on SQL and migrations; rejects ownership-evading dynamic SQL; tests denied cross-owner access. Negative fixtures fail for a private import, foreign table read, cycle or shared business dependency. Identical consumer tests run on fake and production adapters (missing capabilities, malformed events, replay, revocation, timeout after commit, N/N−1); a replacement passes without editing consumers; real wiring tested separately.

## Consequences
- Explicit contracts cost more than joins but contain change without network hops.
- Ideas only: [vertical slices](https://www.jimmybogard.com/vertical-slice-architecture/), [ports and adapters](https://alistair.cockburn.us/hexagonal-architecture/).
