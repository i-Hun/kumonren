# ADR-0038: Bounded contexts and vertical slices

Accepted. A product surface is not a deployment boundary. Keep Control Plane policy and
state separate from Compute Plane execution. Start with named Gleam modules within each
release, not a service, queue or database per feature.

## Ownership and dependency direction

Each context publishes types, commands, queries and events through its `api` module.
A scenario groups validation, orchestration, local queries and tests together rather than
splitting every change across global controller, service and repository layers. A pure
local calculation needs no interface. Only replaceable dependencies get ports. The
composition root wires implementations at build time or selects a registered adapter by
configuration at startup. No arbitrary runtime loading or live replacement is required.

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

No direct reads, joins, writes, migrations or imports of another module's internals.
SQL in the contract chapters describes obligations of the owning modules. Even within one
PostgreSQL transaction the orchestrating slice calls owner APIs with an opaque transaction
handle, never foreign SQL. For example Sessions locks the fence, Planner updates a card,
and the queue adapter inserts work on the same Ecto connection. Across releases use a
transactional outbox and idempotent inbox, not a distributed transaction. Queries for
composite screens use authorized projections; an event reference is not a read grant.
Gleam decides transitions; only the Elixir bridge owns the §11.7 `Ecto.Multi` and
checked-out connection. The opaque handle cannot escape its process or commit scope.
Reject a detached owner call, inject an enqueue failure and require no domain or outbox
commit. External effects consume durable outbox records only after commit.

Dependencies point from slices to public contracts, implementations to their local ports.
Keep the import graph acyclic: publish facts for downstream reactions instead of importing
a caller back; no synchronous event feedback loop. Shared code is limited to mechanical
primitives such as IDs and codecs, never business rules or a common domain model.

## Examples and compatibility

- Planner `admit_due(Occurrence, Fence) -> Result(Admission, AdmissionError)` checks
  dependencies, priority, capacity and the unique occurrence under lock. Duplicate input
  returns the original admission, stale authority denies it, a full slot defers it. The
  worker rechecks authority at execution. The UI and scheduler never mutate cards directly.
- Memory `recall` resolves the authorized logical scope and checks sources again after
  decoding candidate hits. Bind [MemoryPort](0020-memory-layer.md) to Hindsight or another
  conforming adapter. Native banks and reflection are optional; missing isolation fails
  closed. Changing bindings does not migrate data.
- Models `stream(SelectedRoute, Request)` normalizes typed deltas, tool proposals, usage
  and terminal errors. Swap the wire adapter, not the caller; require the requested model,
  approved destination and actual route receipt. No default or silent provider fallback.
- Compute `submit`, `status`, `cancel` accept the same versioned job and operation identity
  for a Kubernetes runner or a replacement sandbox. Check isolation, budgets and fencing
  before dispatch. Reconcile unknown submission by key, never blindly resubmit.

Vendor SDKs and raw FFI values end inside adapters. Public Gleam functions return domain
values or explicit `Result` errors (denied, invalid, unsupported, stale, transient,
unknown outcome). Only safe transient operations may retry. At process boundaries encode
versioned commands and events with identity, correlation and schema version; decode before
use, tolerate additive optional fields, reject unsupported majors and unknown mandatory
variants without effects. Keep N and N−1 fixtures through rollout per [ADR-0037](0037-repository-boundaries.md).
The public HTTP schema remains the single OpenAPI authority; do not create a parallel IDL.

CI builds each slice against public signatures and fakes, checks import cycles and export
allowlists, enforces table ownership on SQL and migrations and tests denied cross-owner
access. Reject dynamic SQL that evades ownership checks. Negative fixtures must fail for a
private import, foreign table read, cycle or shared business dependency. Run identical
consumer tests against fake and production adapters, including missing capabilities,
malformed events, replay, revocation, timeout after commit and N/N−1 interoperability.
A replacement must pass without editing consumers. Test the real wiring separately.

Trade-off: explicit contracts cost more than direct joins, but contain changes without
network hops for every slice. Ideas only: [vertical slices](https://www.jimmybogard.com/vertical-slice-architecture/)
and [ports and adapters](https://alistair.cockburn.us/hexagonal-architecture/).
