# Hub probe: Oban OSS, Gleam and notification loss

**Validated on PostgreSQL 17:** a single Ecto transaction committed or rolled back both hub state and an Oban job. A real queue called Gleam twice for the same valid job; only the first attempt changed the database. A malformed job was cancelled on its first attempt. The guarantee comes from the effect key, not from exactly-once execution.

| Check | Observed |
|---|---|
| State write + `Oban.insert` in one `Repo.transaction` | rollback `(0, 0)`, commit `(1, 1)` (`hub.state`, `oban.oban_jobs`) |
| `job.args` passed as `Dynamic` to a Gleam decoder | `{:ok, key}` or `{:error, errors}`; bad payload → `{:cancel, :bad_payload}` |
| Effect committed, ack lost | retry hit `ON CONFLICT DO NOTHING`: 1 row, then 0 |

Rules: use `Repo.rollback/1` (an error tuple is not a rollback); a separate pool does not share the transaction; external effects need a stable business key and reconciliation. Oban instance and migration use `prefix: "oban"`; the worker never writes queue tables directly.

PubSub: glubsub local hints (received `7`) per the [Hub contract](04-planes-and-contracts.md#411-hub-leadership-and-sessions); recovery re-`LISTEN`s first, then reads the journal after the cursor (missed 11, 12 caught up before live 13); deduplicate overlap and periodically check for gaps. The toy journal had one ordered writer: safe cursor allocation under concurrent commits is not established. glyn decode errors returned fallback `{0, 0}` (never advance the cursor on it) and reconnect did not replay the gap; it stays out of v1.

Run: PostgreSQL 17.12, Elixir 1.18.4/OTP 27, Gleam 1.16.0, Oban OSS 2.24.3, Ecto SQL 3.15.0, Postgrex 0.23.1, glubsub 1.2.0, glyn 2.0.3. Build: Gleam BEAMs via `ERL_LIBS`, so a release must explicitly package its runtime applications; Gleam 1.12 failed the stdlib requirement; configure the Repo in application env so Oban's notifier gets its database settings; with `plugins: false` a job stayed retryable after 30 seconds, so keep default plugins. Images: `postgres:17` `sha256:97fb53376be3e4fb1a8a61421daa69dcc3bf2fa39bda3259f5245f9a455af1a9`, `elixir:1.18.4-otp-27` `sha256:a89eddfaaca9abc52bbc9025fc5220e23b082e7e2cacc8baaf5f39afb9b36941`. Not tested: failover, throughput, concurrent workers, rolling deploys.
