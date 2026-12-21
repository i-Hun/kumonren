# Engineering canon

Status: describes what is built and machine-checked as of 21 December 2026.
Owner: this file per engineering area. The product contract lives in
[`spec/`](spec/README.md), decisions in [`adr/`](adr/README.md), and the stack in
[`STACK.md`](STACK.md). This file never overrides them: if code and spec disagree, the
code or the card is fixed, not the spec ([AGENTS.md](../AGENTS.md), "Canon first").

## 1. What exists in the repository

Only `prototypes/delegation-handoff/` contains executable code. It is a synthetic slice, not production code
([prototypes/delegation-handoff/README.md](../prototypes/delegation-handoff/README.md), [AGENTS.md](../AGENTS.md)): one synchronous
delegation scenario — personal agent A calls team agent B through the Exchange, B works
in a private Planner, one WIP slot serialises B's work, and review changes and crashes
are recovered from PostgreSQL.

Not in the repository today: hub, Engine runtime, `kumoren-ui`, Oban jobs, Helm charts.
Those are specification obligations owned by [chapters 3–14](spec/README.md), not built
artifacts.

## 2. Module boundaries

| Module | Role | Evidence |
|---|---|---|
| `prototypes/delegation-handoff/src/exchange.gleam` | Public Exchange boundary: types and functions, bodies are `@external` to `exchange_ffi` | `ask` :17, `receive_delivery` :42, `private_steps` :49, views :111–149, review calls :168–194 |
| `prototypes/delegation-handoff/src/exchange_ffi.erl` | Exchange process: takes caller and target from verified sessions (`authorize/2` :146), admits in a short transaction, runs execution in a worker | `prototypes/delegation-handoff/README.md`; `exchange_ffi.erl:11`, `:134` |
| `prototypes/delegation-handoff/src/planner.gleam` | Pure Planner: deterministic `plan/1` (`[Extract, Sum, Render]` :16) and `execute/2` :36, errors `NoNumbers` / `InvalidNumber` :11 | [spec §7.4](spec/07-team-agents-and-tasks.md) delegation is the hub contract; Planner privacy is ADR-0024 |
| `prototypes/delegation-handoff/src/runtime.gleam` + `runtime_ffi.erl` | Identity and lifecycle: `start/0` creates the secret and recovers orphans (`runtime_ffi.erl:7`), `bind/2` :14 issues a signed session only for a registered `(user, agent, family)` triple, `resolve/1` :57 checks expiry, revocation and HMAC, `start_agent/6` :50, `stop_session/1` :98 | [spec §5](spec/05-identity-and-security.md), §7.4.3 |
| `prototypes/delegation-handoff/src/agent_ffi.erl` | One `gen_server` per agent: `start/6`, `execute/2`, `info/1`, `stop/1` | `agent_ffi.erl:2` |
| `prototypes/delegation-handoff/src/db_ffi.erl` | Every durable transition, each in one PostgreSQL transaction | `SCHEMA.md`; `db_ffi.erl` |
| `prototypes/delegation-handoff/src/worker.gleam`, `probe.gleam`, `demo.gleam` | Test drivers and demo entry points (crash, recover, race probes) — not product surfaces | `worker.gleam:12–20` reads `HANDOFF_WORKER_MODE` |

Rule: principals come from verified sessions, never from request fields. `AskRequest`
carries `claimed_caller` and `claimed_target` as an adversarial check
(`exchange.gleam:7–15`); a mismatch is denied before any write ([prototypes/delegation-handoff/README.md](../prototypes/delegation-handoff/README.md)).
Module ownership follows [ADR-0038](adr/0038-module-contracts.md): one release, named modules
with explicit public contracts, no foreign SQL; the runtime boundary is [ADR-0001](adr/0001-control-plane-and-runtime-boundary.md)
and the delegation contract is [§7.4](spec/07-team-agents-and-tasks.md#74-synchronous-delegation-closes-b02).

## 3. Commands and what they check

Both commands run in a pinned Alpine image via Docker (`prototypes/delegation-handoff/run.sh:11–12`):

```sh
./prototypes/delegation-handoff/run.sh test   # gate
./prototypes/delegation-handoff/run.sh demo   # illustrative run, prints PASS/FAIL lines
```

`test` copies `src`, `test`, `*.toml`, `schema.sql` into the container and runs, in order
(`prototypes/delegation-handoff/run.sh:14–29`):

1. `gleam format --check src test` — formatting is a gate.
2. `gleam deps download`, `gleam build` — type check and compile for target `erlang`.
3. Starts a temporary PostgreSQL cluster inside the container (`initdb -A trust`, Unix
   socket only, `listen_addresses=""`), `createdb handoff_test`, then applies
   `schema.sql` with `ON_ERROR_STOP=1`.
4. `gleam test` — the suite `prototypes/delegation-handoff/test/handoff_test.gleam` (37 `_test()` functions at
   the time of writing; the count is the suite output, not a contract).

`demo` performs the same steps 1–3 and then `gleam run -m demo`. It is an illustration,
never acceptance evidence ([spec §16.3](spec/16-acceptance-and-release.md)). The runner
never starts PostgreSQL on the host and resets the schema only with `HANDOFF_ALLOW_RESET=1`
([prototypes/delegation-handoff/README.md](../prototypes/delegation-handoff/README.md)).

A change is done only when `./prototypes/delegation-handoff/run.sh test` is green ([AGENTS.md](../AGENTS.md)).

## 4. Errors and assertions

- The public failure type is `runtime.Failure`: `Denied`, `Busy`, `Blocked`, `Stale`,
  `Conflict`, `Unavailable`, `Cancelled` (`runtime.gleam:7–15`). SQL errors are mapped to
  these variants in `exchange_ffi.erl` (`normalize_error`), never returned as strings.
- Planner errors are a domain type with explicit variants (`planner.gleam:11`); execution
  returns `Result(String, Error)`.
- No error is swallowed into a default value ([AGENTS.md](../AGENTS.md), "Errors are domain
  types").
- `let assert`: 0 in `exchange.gleam`, `planner.gleam`, `runtime.gleam`, `probe.gleam`;
  present only in the entry points `demo.gleam` and `worker.gleam`, which
  [AGENTS.md](../AGENTS.md) allows ("acceptable only in tests and demo entry points").
  Re-check with `grep -c 'let assert' prototypes/delegation-handoff/src/*.gleam`.

## 5. State, consistency and recovery

PostgreSQL is the durable state machine; `prototypes/delegation-handoff/schema.sql` is its canon and
`SCHEMA.md` documents it. Every transition runs in one transaction with row locks
(`db_ffi.erl`):

- Admission inserts one call, run, reservation, queue entry and claims the agent's slot
  with a version check (`admit_inserts`, `db_ffi.erl:441`); the loser gets `Busy`.
- Commit inserts result, inbox entry and charge, releases the slot and moves the card
  (`insert_outcome`, `db_ffi.erl:759`); a retry with the same digest is idempotent
  (`commit_call`, `db_ffi.erl:726`).
- Delivery is exactly once: `receive_delivery` sets `inbox.delivered_at` only while it is
  null (`db_ffi.erl:1174`).
- On start, `recover_orphans` rolls back a run that never committed and cancels an orphan
  whose caller session was revoked (`db_ffi.erl:1350`).

These are the slice's forms of the hub contracts: commit run, turn and queue entry in one
database transaction ([§7.6.4](spec/07-team-agents-and-tasks.md#764-runs),
[§11.7](spec/11-company-infrastructure.md#117-postgresql), [§13.6.2](spec/13-operations-and-recovery.md#1362-hub-and-oban-in-one-database),
[ADR-0004](adr/0004-state-in-postgres.md), [ADR-0027](adr/0027-job-checkpoint-join-one-database.md)).
The slice is not the hub database layout: see `SCHEMA.md`, "Slice versus hub".

## 6. What is NOT checked by a machine

- No CI configuration exists in the repository (no `.github/`, no `.gitlab-ci.yml`).
- There is no UI code, so `vue-tsc`, Vitest, Playwright and axe-core
  ([§17.11](spec/17-web-ui.md#1711-testing)) are obligations, not exercised checks.
- There are no guard scripts and no design-guard; the v1 guards of
  [ADR-0019](adr/0019-review-items-and-v1-guards.md) are not implemented.
- No Oban, Helm, install, backup or capacity checks ([chapters 11–14](spec/README.md)).
- No CVE or transitive advisory scan ([prototypes/delegation-handoff/VERSIONS.md](../prototypes/delegation-handoff/VERSIONS.md)).
- The only automated checks are `gleam format --check`, the Gleam compiler and the 37
  integration tests in `./prototypes/delegation-handoff/run.sh test`. `demo` output is not a gate.

## 7. Rules for changes

From [AGENTS.md](../AGENTS.md): spec and accepted ADRs first; domain errors; SQL is
append-only (`schema.sql` statements and constraints are never rewritten in place without a
card that says so); every new behaviour gets a public-surface assertion, and a refusal or
race guard must be proven to fail by a mutation run; target stays `erlang`; touch only
files named in the card; commit author is Oleg Nagornyy, never an agent identity.
