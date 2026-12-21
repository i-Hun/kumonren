# handoff — synthetic application slice

This directory is a synthetic application slice, not production code. It
demonstrates a real Gleam/OTP delegation boundary with PostgreSQL as the
durable state machine:

- A personal agent delegates through a trusted Exchange to a team agent B.
- `bind` issues a signed session only for a `(user, agent, family)` triple
  registered in `bindings`, with a 0..3600 second lifetime. The HMAC secret is
  generated in PostgreSQL at runtime start, not in code.
- The caller/target principals come from verified sessions, never from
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
- The Exchange boundary exposes read surfaces (`list_view`, `counts_view`,
  `events_view`, `stream_view`, `card_view`, `range_view`). Planner step events
  (`planner.step`) are served only to the card's `planner_owner`; everyone else
  sees only `shared` events.
- A lost acknowledgement is recovered after an actual process restart without
  duplicate results, inbox entries, or charges.
- On restart an orphaned slot whose run never finished is rolled back (run
  `rolled_back`, reservation `released`, queue `cancelled`, card `todo`), and
  the next ask is admitted.
- The public Exchange API admits through a short transaction and runs
  execution in a worker. `info(B)` and a competing public `ask` therefore do
  not queue behind an executing B; the shared slot still rejects the loser as
  `Busy`.
- The Exchange boundary takes caller and target from their sessions. A forged,
  expired, or foreign session, an invoker that is not A, a target that is not
  B, and a request header claiming "I am A" are all denied before any state
  write; a refusal leaves no `inbox`, `charges`, or `runs` rows.

## Usage

```sh
./prototypes/delegation-handoff/run.sh test    # format check + integration tests in Alpine/PG
./prototypes/delegation-handoff/run.sh demo    # format check + end-to-end demo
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

- `bind` issues a signed session only for a registered `(user, agent, family)`
  triple in `bindings`, with a lifetime of 0..3600 seconds. The HMAC secret is
  generated in PostgreSQL (`runtime_secret`) when the runtime starts; it is
  never stored in code or the schema.
- At the Exchange boundary the caller and target identities come from their
  sessions, not from request fields. A forged, expired, or foreign session, an
  invoker that is not A, a target that is not B, and a header claiming "I am A"
  are rejected before any state write; a refusal leaves no `inbox`, `charges`,
  or `runs` rows.
- The demo also shows a forged session being denied with unchanged side
  records, and an old reviewer losing access after `change_reviewer`.
- After `change_reviewer` the old reviewer gets `stale` for the review link,
  event cursor, card view and result range, and empty `list_view`/`counts_view`
  results, including after a process restart.
- `resubmit` of the same immutable digest at the new revision creates a new
  review without a new run or charge.
- There is still no real authentication/OIDC before `bind`, no RLS, sandbox,
  or policy service. The `bindings` table is a synthetic identity source.
- Planner output is deterministic toy computation (`extract`, `sum`,
  `render`); there is no real model, external side effect, or provider call.
- Money is a synthetic single-unit charge row; there is no ledger.
- The application slice has no HA, failover, or disaster recovery. Recovery is a
  single-process restart over one local PostgreSQL database.
