# Durable turns — coordination probe, not a service

From repository root: `sh spikes/durable_turns/run.sh`. Requires Docker and
network for Alpine packages and Hex. Tested Gleam 1.19.2, PostgreSQL 19.0.
One disposable container, read-only sources, private Unix socket, no TCP
listener or host database. The script runs a denial test and five fresh DBs
and BEAMs. Expect five PASS lines and five intentional division-by-zero errors.

## Verdict: VALIDATED for synthetic, transactional turns

- The OTP gen_server checks a trusted principal against the requested owner
  and enqueues work in a linked BEAM worker per (owner, agent). A1 holds a
  barrier after reading context. A2 queues; Alice's B and Bob's A finish
  before release. A2 then extends A1. Equal local keys replay distinct answers.
- In READ COMMITTED, lock the pre-seeded agent row **before** a separate
  lookup statement. Two Hubs cannot rely on mailbox order across processes:
  `pg_blocking_pids` must witness a waiter before release. One fresh result,
  one replay, then conflict for a changed payload. The key includes owner,
  agent and request ID. Latest committed answer by sequence is the context.
- The fault after both inserts aborts the transaction. The retry commits,
  then pauses before replying. The harness kills the Hub and verifies DOWN
  for it and all its workers before restarting with an empty registry.
  Replay and subsequent turns read PostgreSQL lazily. Independent connections
  compare exact answers and matching effect counts (seven keys, one each).
  Effects deliberately have no uniqueness constraint to expose duplicates.

## Limits

The controlled model appends a marker. No inference benchmark, authentication,
RLS, sandbox, automatic restart, queue recovery, failover or external tool
exactly-once guarantee. The client must retry lost requests. Only short,
synthetic UTF-8 fixtures and known agents; psql lines limited to 8192 bytes.
The linked workers share Hub failure fate; unexpected worker errors can kill
this Hub too. Keep the scoped ledger and transactional checks for development,
not the test ports or fault switches. For slow inference avoid holding a DB
lock across generation: validate context revision at commit. External effects
need their own deduplication or reconciliation contract.
