# Engineering canon

Status: built and machine-checked facts, 21 December 2026. It never overrides
[`spec/`](spec/README.md), [`adr/`](adr/README.md) or [`STACK.md`](STACK.md): on disagreement fix
the code or the card, not the spec.

## 1. What exists in the repository

Only `prototypes/delegation-handoff/` holds code, a synthetic slice
([README](../prototypes/delegation-handoff/README.md)): agent A calls team agent B via the
Exchange; B plans privately; one WIP slot serialises B; review changes and crashes recover from
PostgreSQL.

Absent: hub, Engine runtime, `kumoren-ui`, Oban jobs, Helm charts ([chapters 3–14](spec/README.md)).

## 2. Module boundaries

| Module | Role | Evidence |
|---|---|---|
| `prototypes/delegation-handoff/src/exchange.gleam` | Public Exchange boundary; bodies are `@external` to `exchange_ffi` | `ask` :17, `receive_delivery` :42, `private_steps` :49, views :111–149, review calls :168–194 |
| `prototypes/delegation-handoff/src/exchange_ffi.erl` | Exchange process: caller and target from verified sessions (`authorize/2` :146), admission in a short transaction, execution in a worker | `exchange_ffi.erl:11`, `:134` |
| `prototypes/delegation-handoff/src/planner.gleam` | Pure Planner: deterministic `plan/1` (`[Extract, Sum, Render]` :16), `execute/2` :36, errors `NoNumbers` / `InvalidNumber` :11 | delegation contract [§7.4](spec/07-team-agents-and-tasks.md); Planner privacy ADR-0024 |
| `prototypes/delegation-handoff/src/runtime.gleam` + `runtime_ffi.erl` | Identity and lifecycle: `start/0` creates the secret, recovers orphans (`runtime_ffi.erl:7`); `bind/2` :14 signs a session only for a registered `(user, agent, family)`; `resolve/1` :57 checks expiry, revocation, HMAC; `start_agent/6` :50; `stop_session/1` :98 | [§5](spec/05-identity-and-security.md), §7.4.3 |
| `prototypes/delegation-handoff/src/agent_ffi.erl` | One `gen_server` per agent: `start/6`, `execute/2`, `info/1`, `stop/1` | `agent_ffi.erl:2` |
| `prototypes/delegation-handoff/src/db_ffi.erl` | Every durable transition, each one PostgreSQL transaction | `SCHEMA.md` |
| `prototypes/delegation-handoff/src/worker.gleam`, `probe.gleam`, `demo.gleam` | Test drivers, demo entry points (crash, recover, race probes); not product | `worker.gleam:12–20` reads `HANDOFF_WORKER_MODE` |

Principals come from verified sessions only. `AskRequest` carries
`claimed_caller` and `claimed_target` as an adversarial check (`exchange.gleam:7–15`); a mismatch
is denied before any write. Ownership: [ADR-0038](adr/0038-module-contracts.md) (one release,
named modules, public contracts, no foreign SQL). Runtime boundary:
[ADR-0001](adr/0001-control-plane-and-runtime-boundary.md); delegation:
[§7.4](spec/07-team-agents-and-tasks.md#74-synchronous-delegation-closes-b02).

## 3. Commands and what they check

Both run in a pinned Alpine image via Docker (`run.sh:11–12`):

```sh
./prototypes/delegation-handoff/run.sh test   # gate
./prototypes/delegation-handoff/run.sh demo   # illustrative run, prints PASS/FAIL lines
```

`test` copies `src`, `test`, `*.toml`, `schema.sql` in and runs (`run.sh:14–29`):

1. `gleam format --check src test` — formatting is a gate.
2. `gleam deps download`, `gleam build` (target `erlang`).
3. Temporary PostgreSQL cluster in the container (`initdb -A trust`, Unix socket only,
   `listen_addresses=""`), `createdb handoff_test`, `schema.sql` with `ON_ERROR_STOP=1`.
4. `gleam test` — `prototypes/delegation-handoff/test/handoff_test.gleam` (37 `_test()` functions
   at writing; the count is suite output, not a contract).

`demo` runs steps 1–3, then `gleam run -m demo`; never acceptance evidence
([§16.3](spec/16-acceptance-and-release.md)). No host PostgreSQL; schema reset only with
`HANDOFF_ALLOW_RESET=1`.

A change is done only when `test` is green.

## 4. Errors and assertions

- Public failure type `runtime.Failure`: `Denied`, `Busy`, `Blocked`, `Stale`, `Conflict`,
  `Unavailable`, `Cancelled` (`runtime.gleam:7–15`). SQL errors map to these in
  `exchange_ffi.erl` (`normalize_error`), never strings.
- Planner errors are a domain type (`planner.gleam:11`); `Result(String, Error)`.
- No error is swallowed into a default.
- `let assert`: 0 in `exchange.gleam`, `planner.gleam`, `runtime.gleam`, `probe.gleam`; only in
  entry points `demo.gleam`, `worker.gleam`, as AGENTS.md allows. Re-check:
  `grep -c 'let assert' prototypes/delegation-handoff/src/*.gleam`.

## 5. State, consistency and recovery

PostgreSQL is the durable state machine (`schema.sql`, documented in `SCHEMA.md`); each
transition is one transaction with row locks:

- Admission inserts call, run, reservation, queue entry and claims the slot with a version check
  (`admit_inserts`, `db_ffi.erl:441`); the loser gets `Busy`.
- Commit inserts result, inbox entry, charge, releases the slot, moves the card
  (`insert_outcome`, `:759`); same-digest retry is idempotent (`commit_call`, `:726`).
- Exactly-once delivery: `receive_delivery` sets `inbox.delivered_at` only while null (`:1174`).
- On start, `recover_orphans` rolls back an uncommitted run and cancels an orphan whose caller
  session was revoked (`:1350`).

Slice forms of the hub contract — run, turn, queue entry in one transaction
([§7.6.4](spec/07-team-agents-and-tasks.md#764-runs), [§11.7](spec/11-company-infrastructure.md#117-postgresql),
[§13.6.2](spec/13-operations-and-recovery.md#1362-hub-and-oban-in-one-database),
[ADR-0004](adr/0004-state-in-postgres.md), [ADR-0027](adr/0027-job-checkpoint-join-one-database.md)),
not the hub layout (`SCHEMA.md`, "Slice versus hub").

## 6. What is NOT checked by a machine

- No CI configuration (no `.github/`, no `.gitlab-ci.yml`).
- No UI code, so no `vue-tsc`, Vitest, Playwright, axe-core ([§17.11](spec/17-web-ui.md#1711-testing)).
- No guard scripts, no design-guard; [ADR-0019](adr/0019-review-items-and-v1-guards.md) v1 guards
  are not implemented.
- No Oban, Helm, install, backup or capacity checks ([chapters 11–14](spec/README.md)).
- No CVE or transitive advisory scan ([VERSIONS.md](../prototypes/delegation-handoff/VERSIONS.md)).
- Only automated checks: `gleam format --check`, the compiler, the 37 integration tests of
  `run.sh test`. `demo` is not a gate.

## 7. Rules for changes

Per [AGENTS.md](../AGENTS.md): canon first; domain errors; append-only SQL (no in-place rewrite
of `schema.sql` statements or constraints without a card); public-surface assertion per new
behaviour, refusal/race guards proven by a mutation run; target `erlang`; only card files;
author Oleg Nagornyy, never an agent.
