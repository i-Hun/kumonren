# handoff — synthetic application slice

This directory is a synthetic application slice, not production code. It
demonstrates a real Gleam/OTP delegation boundary with PostgreSQL as the
durable state machine:

- A personal agent delegates through a trusted Exchange to a team agent B.
- The caller/target principals come from runtime sessions, never from
  request fields.
- B creates private, persisted Planner steps, executes deterministic
  computation, and submits a result. A receives only the result.
- Private Planner steps are denied to A and to foreign sessions.
- One shared B slot serialises work (WIP=1); admission, run, reservation and
  queue claim atomically produce one winner, and the slot is released on
  completion or rollback.
- Remaining blockers deny admission; a blocker that is already done does not.
- A reviewer change supersedes the old review and revokes old access.
- Resubmitting the same immutable evidence at the new revision creates a new
  review without rerunning work or charging again.
- A lost acknowledgement is recovered after an actual process restart without
  duplicate results, inbox entries, or charges.
- The public Exchange API admits through a short transaction and runs
  execution in a worker. `info(B)` and a competing public `ask` therefore do
  not queue behind an executing B; the shared slot still rejects the loser as
  `Busy`.

## Usage

```sh
./handoff/run.sh test    # format check + integration tests in Alpine/PG
./handoff/run.sh demo    # format check + end-to-end demo
```

The runner uses a pinned Alpine image, an isolated Unix socket, and a
temporary real PostgreSQL cluster inside the container. Docker is required.
`run.sh` never starts PostgreSQL on the host.

For a local checkout with Gleam, Erlang and PostgreSQL installed, point
`PGHOST` at your cluster's Unix socket and run:

```sh
cd handoff
createdb handoff_test
PGDATABASE=handoff_test psql -Xq -v ON_ERROR_STOP=1 -f schema.sql
PGHOST=/path/to/socket PGDATABASE=handoff_test HANDOFF_ALLOW_RESET=1 gleam test
```

`reset()` refuses to run unless `HANDOFF_ALLOW_RESET=1` and `PGDATABASE`
is exactly `handoff_test`; it is test scaffolding only.

## Trust and limits

- The runtime `bind/2` bootstrap is synthetic and trusted. There is no
  production authentication, RLS, sandbox, or policy service.
- Planner output is deterministic toy computation (`extract`, `sum`,
  `render`); there is no real model, external side effect, or provider call.
- Money is a synthetic single-unit charge row; there is no ledger.
- The application slice has no HA, failover, or disaster recovery. Recovery is a
  single-process restart over one local PostgreSQL database.
