# Hub probe: Oban OSS, Gleam and notification loss

**Validated on PostgreSQL 17.** The effect key, not exactly-once, is the guarantee: a real queue called Gleam twice for one job, only the first changed the database; a malformed job was cancelled at once.

- State write + `Oban.insert` in one `Repo.transaction`: rollback `(0, 0)`, commit `(1, 1)` (`hub.state`, `oban.oban_jobs`).
- `job.args` as `Dynamic` to a Gleam decoder: `{:ok, key}` or `{:error, errors}`; bad payload → `{:cancel, :bad_payload}`.
- Effect committed, ack lost: retry hits `ON CONFLICT DO NOTHING` (1 row, then 0).

Rules: `Repo.rollback/1` (not error tuples); separate pools share no transaction; external effects need a stable business key, reconciliation; Oban instance and migration use `prefix: "oban"`; the worker never writes queue tables.

PubSub: glubsub local hints (received `7`) per the [Hub contract](04-planes-and-contracts.md#411-hub-leadership-and-sessions); recovery re-`LISTEN`s, then reads the journal past the cursor (missed 11, 12 caught up before live 13); deduplicate, check gaps periodically. One ordered writer (concurrent cursor allocation unproven). glyn (out of v1): fallback `{0, 0}` on decode errors (never advance the cursor on it), no gap replay on reconnect.

Run: PostgreSQL 17.12, Elixir 1.18.4/OTP 27, Gleam 1.16.0, Oban OSS 2.24.3, Ecto SQL 3.15.0, Postgrex 0.23.1, glubsub 1.2.0, glyn 2.0.3. Gleam BEAMs load via `ERL_LIBS` (a release must package runtime applications); Gleam 1.12 failed the stdlib requirement; Oban's notifier needs the Repo in application env; keep default plugins (`plugins: false` left a job retryable after 30 seconds). Images: `postgres:17` `sha256:97fb53376be3e4fb1a8a61421daa69dcc3bf2fa39bda3259f5245f9a455af1a9`, `elixir:1.18.4-otp-27` `sha256:a89eddfaaca9abc52bbc9025fc5220e23b082e7e2cacc8baaf5f39afb9b36941`. Untested: failover, throughput, concurrent workers, rolling deploys.
