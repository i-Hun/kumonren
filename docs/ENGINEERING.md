# Engineering canon

Built, machine-checked facts (21 December 2026); never overrides [`spec/`](spec/README.md),
[`adr/`](adr/README.md), [`STACK.md`](STACK.md): on disagreement fix the code or card.

## 1. What exists in the repository

Only synthetic slice `prototypes/delegation-handoff/` ([README](../prototypes/delegation-handoff/README.md)): A calls team
agent B via the Exchange; B plans privately; one WIP slot serialises B; crashes recover from
PostgreSQL. Absent: hub, Engine, `kumoren-ui`, Oban, Helm ([chapters 3–14](spec/README.md)).

## 2. Module boundaries

- `prototypes/delegation-handoff/src/exchange.gleam`: public Exchange, bodies `@external` to `exchange_ffi`; `ask`:17, `receive_delivery`:42, `private_steps`:49, views :111–149, review :168–194.
- `prototypes/delegation-handoff/src/exchange_ffi.erl` (`exchange_ffi.erl:11`, `:134`): `authorize/2`:146; short admission transaction, worker execution.
- `prototypes/delegation-handoff/src/planner.gleam`: pure `plan/1` (`[Extract, Sum, Render]`:16), `execute/2`:36, errors `NoNumbers`/`InvalidNumber`:11 ([§7.4](spec/07-team-agents-and-tasks.md), ADR-0024).
- `prototypes/delegation-handoff/src/runtime.gleam` + `runtime_ffi.erl` ([§5](spec/05-identity-and-security.md), §7.4.3): `start/0` makes the secret, recovers orphans (`runtime_ffi.erl:7`); `bind/2`:14 signs only registered `(user, agent, family)`; `resolve/1`:57 checks expiry, revocation, HMAC; `start_agent/6`:50; `stop_session/1`:98.
- `prototypes/delegation-handoff/src/agent_ffi.erl` (`agent_ffi.erl:2`): one `gen_server` per agent, `start/6`, `execute/2`, `info/1`, `stop/1`.
- `prototypes/delegation-handoff/src/db_ffi.erl`: every durable transition (`SCHEMA.md`).
- `prototypes/delegation-handoff/src/worker.gleam`, `probe.gleam`, `demo.gleam`: test/demo drivers; `worker.gleam:12–20` reads `HANDOFF_WORKER_MODE`.

Principals only from verified sessions; `AskRequest` `claimed_caller`/`claimed_target` mismatch
is denied before writes (`exchange.gleam:7–15`). See [ADR-0038](adr/0038-module-contracts.md),
[ADR-0001](adr/0001-control-plane-and-runtime-boundary.md), [§7.4](spec/07-team-agents-and-tasks.md#74-synchronous-delegation-closes-b02).

## 3. Commands and what they check

Pinned Alpine image, Docker (`run.sh:11–12`):

```sh
./prototypes/delegation-handoff/run.sh test   # gate
./prototypes/delegation-handoff/run.sh demo   # illustrative, prints PASS/FAIL
```

`test` copies `src`, `test`, `*.toml`, `schema.sql`, runs (`run.sh:14–29`):

1. `gleam format --check src test` (gate).
2. `gleam deps download`, `gleam build` (target `erlang`).
3. In-container PostgreSQL (`initdb -A trust`, `listen_addresses=""`), `createdb handoff_test`,
   `schema.sql` with `ON_ERROR_STOP=1`.
4. `gleam test`: `prototypes/delegation-handoff/test/handoff_test.gleam` (37 `_test()`).

`demo`: 1–3 then `gleam run -m demo`; never acceptance evidence ([§16.3](spec/16-acceptance-and-release.md)).
No host PostgreSQL; reset only with `HANDOFF_ALLOW_RESET=1`. Done only when `test` is green.

## 4. Errors and assertions

- `runtime.Failure` (`runtime.gleam:7–15`): `Denied`, `Busy`, `Blocked`, `Stale`, `Conflict`,
  `Unavailable`, `Cancelled`; `exchange_ffi.erl` `normalize_error` maps SQL errors, never strings.
- Planner: domain errors (`planner.gleam:11`), `Result(String, Error)`. No error swallowed into a default.
- `let assert` only in `demo.gleam`, `worker.gleam` (0 in `exchange.gleam`, `planner.gleam`,
  `runtime.gleam`, `probe.gleam`): `grep -c 'let assert' prototypes/delegation-handoff/src/*.gleam`.

## 5. State, consistency and recovery

One PostgreSQL transaction with row locks per transition (list: `SCHEMA.md` §2):
admission by slot version check (`admit_inserts`, `db_ffi.erl:441`; loser gets `Busy`); commit
(`insert_outcome`, `:759`), same-digest retry idempotent (`commit_call`, `:726`); delivery sets
`inbox.delivered_at` only while null (`:1174`); on start `recover_orphans` (`:1350`) rolls back
uncommitted runs, cancels revoked callers' orphans.

Slice forms of the hub contract ([§7.6.4](spec/07-team-agents-and-tasks.md#764-runs),
[ADR-0004](adr/0004-state-in-postgres.md), [ADR-0027](adr/0027-job-checkpoint-join-one-database.md)), not the hub layout (`SCHEMA.md` §4).

## 6. What is NOT checked by a machine

Automated: only `gleam format --check`, compiler, `run.sh test`. Absent: CI (`.github/`,
`.gitlab-ci.yml`); UI checks ([§17.11](spec/17-web-ui.md#1711-testing)); [ADR-0019](adr/0019-review-items-and-v1-guards.md) v1 guards;
Oban, Helm, install, backup, capacity checks; CVE/advisory scan ([VERSIONS.md](../prototypes/delegation-handoff/VERSIONS.md)).

## 7. Rules for changes

All [AGENTS.md](../AGENTS.md) rules apply.
