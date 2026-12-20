# Hub probe: Oban OSS, Gleam and notification loss

**Validated on PostgreSQL 17:** a single Ecto transaction committed or rolled back both
hub state and an Oban job. A real queue called Gleam twice for the same valid job, but
only the first attempt changed the database. A malformed job was cancelled on its first
attempt. The guarantee comes from the effect key, not from exactly-once execution.

## What the checks establish

| Given | When | Observed |
| --- | --- | --- |
| One `Repo`, one database, queue not yet started | Write `hub.state`, then `Oban.insert` in the same process and `Repo.transaction` | Both rows visible inside; forced rollback leaves `(0, 0)`, commit leaves `(1, 1)` in state and `oban.oban_jobs` respectively. |
| Persisted JSON arguments with binary keys | Elixir passes `job.args` directly to `:bridge.job/1` as `Dynamic` | Gleam `Result` arrives as `{:ok, key}` or `{:error, errors}`. An integer instead of a string points to `key`; the worker returns `{:cancel, :bad_payload}`. |
| A committed effect, but no success acknowledgement | Return `{:error, :after_commit}` after the first insert | Oban retries the same ID. The primary key and `ON CONFLICT DO NOTHING` change the affected row count from 1 to 0. The second attempt completes. |

The migration and Oban instance both use `prefix: "oban"`. The worker never writes
queue tables directly. Match the insert result or call `Repo.rollback/1` on failure:
returning an error tuple normally from a `Repo.transaction` callback is not a rollback.
An independent pool, task or service would not share the transaction. The effect is a
separate autocommitted write **after** enqueue. For an external API, pass a stable
business key to an idempotent receiver and reconcile uncertain outcomes; a local marker
alone cannot close the gap between the remote call and its acknowledgement.

## Which PubSub for v1?

**Recommend glubsub alone for local Gleam fan-out**, replacing Phoenix.PubSub for this
role if the hub owns subscriptions in Gleam. This is a proposal, not a change to the
[current projection contract](04-planes-and-contracts.md). The [v1 topology](12-installation.md)
has one pilot replica or a production leader and standby. PostgreSQL already connects
them. No distributed Erlang between isolated agent environments is required.

- **Live hints:** each serving replica listens for PostgreSQL `NOTIFY` and wakes local
  subscribers with [glubsub](https://hexdocs.pm/glubsub/). The local smoke test received
  `7` from a topic actor. Supervise the topic and re-subscribe after replacement. If the
  existing [Phoenix.PubSub](https://hexdocs.pm/phoenix_pubsub/Phoenix.PubSub.html) layer
  retains ownership, keep it instead of bridging two local buses. Phoenix was not benchmarked.
- **Recovery:** re-establish `LISTEN` first, then read the authorized journal projection
  after the last applied cursor; deduplicate overlap and periodically check for gaps.
  In a separate PostgreSQL test, the listener saw 10, stopped for 11 and 12, then a new
  listener caught up by SQL **before** the next live hint, 13. The toy journal uses one
  ordered writer; it does not establish safe cursor allocation under concurrent commits.
- **Durable work:** enqueue Oban jobs in the state transaction. Neither a broadcast nor
  a journal read is a work claim, completion acknowledgement or retry policy.

[glyn](https://hexdocs.pm/glyn/) over syn is an alternative for a deliberately clustered
hub, not a second dependency for v1. We connected two BEAM nodes inside one isolated
container. The peer control channel used standard I/O so it could publish while the
Erlang distribution link was down. The explicit decoder reads tuple positions 0 and 1:
`{1, 10}` and `{1, 11, "extra"}` worked; `{2, 11}` and `{1, "wrong"}` both yielded
**a successful receive of the configured fallback** `{0, 0}`. Never advance the cursor
on that value. Use a distinct invalid variant in production, count it and resync. Install
readers for both versions before switching writers. This tested wire shapes, not two
library releases. After disconnect, the sender saw zero subscribers. On reconnect,
membership returned without a new subscription, no 12 arrived within one second, and
13 arrived live. Membership recovery did not replay the gap.

## Recorded run

Linux amd64, Docker 29.1.3, `postgres:17` (17.12), `elixir:1.18.4-otp-27` (ERTS
15.2.7.14), Gleam 1.16.0, Hex 2.8.0, rebar3 3.28.0. Image digests respectively:
`sha256:97fb53376be3e4fb1a8a61421daa69dcc3bf2fa39bda3259f5245f9a455af1a9` and
`sha256:a89eddfaaca9abc52bbc9025fc5220e23b082e7e2cacc8baaf5f39afb9b36941`.
The manifests below pin the resolved packages, including Oban OSS 2.24.3, Ecto and
Ecto SQL 3.15.0, Postgrex 0.23.1, gleam_stdlib 1.0.0, glubsub 1.2.0, glyn 2.0.3 and
syn 3.7.0. Image tags and the Hex/rebar bootstrap can move.

Selected output (syn notices omitted). Job columns are ID, state, attempts and error
count. IDs may skip after rollback; the checks use the returned IDs, not constants.

```text
postgres: [["17.12 (Debian 17.12-1.pgdg13+1)"]]
inside rollback: [[1, 1]]
after rollback: [[0, 0]]
inside commit: [[1, 1]]
after commit: [[1, 1]]
job 2/1: {:ok, "kept"}
effect rows: 1
job 3/1: {:error, [{:decode_error, "String", "Int", ["key"]}]}
job 2/2: {:ok, "kept"}
effect rows: 0
jobs: [[2, "completed", 2, 1], [3, "cancelled", 1, 1]]
effects: [["kept"]]
catch-up: [[11], [12]]
live again: "13"
glubsub: {:ok, 7}
glyn: {:ok, {1, 10}}
glyn: {:ok, {1, 11}}
glyn: {:ok, {0, 0}}
glyn: {:ok, {0, 0}}
disconnected: {:ok, 0}
glyn: {:error, nil}
glyn: {:ok, {1, 13}}
```

**Scope:** one disposable database, one worker at a time, real retry scheduling, no
inline test mode. The first failure is injected, not a process kill. This does not test
failover, throughput, concurrent duplicate workers, real rolling deployments or a
production release. The local topic, PostgreSQL listener and clustered bus are separate
checks, not an end-to-end browser delivery test. Both libraries appear only to compare
them. The build exposes Gleam BEAMs via `ERL_LIBS` and disables Mix code-path pruning;
a release must explicitly package its runtime applications. Gleam 1.12 failed the
stdlib compiler requirement. Configure the Repo in application env so Oban’s notifier
also gets its database settings. With `plugins: false` in an earlier run the job was
still retryable after 30 seconds; the passing run keeps defaults and starts only the
probe queue after the transaction checks.

### Source references

- Oban [insert](https://github.com/oban-bg/oban/blob/v2.24.3/lib/oban.ex),
  [worker](https://github.com/oban-bg/oban/blob/v2.24.3/lib/oban/worker.ex),
  [migration](https://github.com/oban-bg/oban/blob/v2.24.3/lib/oban/migration.ex)
  and [configuration](https://github.com/oban-bg/oban/blob/v2.24.3/lib/oban/config.ex).
- [Ecto transactions](https://github.com/elixir-ecto/ecto/blob/v3.15.0/lib/ecto/repo/transaction.ex),
  [PostgreSQL LISTEN startup race](https://www.postgresql.org/docs/17/sql-listen.html).
- [Gleam decoder](https://github.com/gleam-lang/stdlib/blob/v1.0.0/src/gleam/dynamic/decode.gleam),
  [glyn selector and fallback](https://github.com/mbuhot/glyn/blob/v2.0.3/src/glyn/pubsub.gleam),
  [glubsub topic](https://github.com/okkdev/glubsub/blob/v1.2.0/src/glubsub.gleam).

## Reproduce from the repository root

Use Bash, Python 3, a writable `TMPDIR` and local Docker on Linux amd64. The command
extracts the seven files below into a fresh directory. Only dependency setup needs
outbound access. No ports are published; the app shares PostgreSQL’s loopback. Docker
removes the containers and database on exit; the directory retains `build.log`, `db.log`,
`bus.log`, sources and build caches. A failed assertion exits nonzero.

```bash
set -eu
out=$(mktemp -d "${TMPDIR:?}/oban.XXXXXXXX")
python3 -c '
import pathlib, re, sys
text = pathlib.Path(sys.argv[1]).read_text()
files = re.findall(r"^### `([\w./]+)`\n\n```\w+\n(.*?)^```$", text, re.M | re.S)
assert [n for n, _ in files] == "gleam.toml mix.exs src/bridge.gleam lib/probe.ex probe.exs bus.exs run.sh".split()
for name, body in files:
    path = pathlib.Path(sys.argv[2], name)
    path.parent.mkdir(exist_ok=True)
    path.write_text(body)
' docs/spec/oban-probe.md "$out"
printf 'Logs: %s\n' "$out"
(cd "$out" && bash run.sh)
```

### `gleam.toml`

```toml
name = "bridge"
version = "0.1.0"
[dependencies]
gleam_erlang = "1.3.0"
gleam_otp = "1.3.0"
syn = "3.7.0"
gleam_stdlib = "1.0.0"
glyn = "2.0.3"
glubsub = "1.2.0"
```

### `mix.exs`

```elixir
defmodule Probe.MixProject do
  use Mix.Project

  def project do
    [
      prune_code_paths: false,
      app: :probe,
      version: "0.1.0",
      deps: [
        {:ecto, "3.15.0"},
        {:decimal, "3.2.1"},
        {:db_connection, "2.10.3"},
        {:telemetry, "1.4.3"},
        {:oban, "2.24.3"},
        {:ecto_sql, "3.15.0"},
        {:postgrex, "0.23.1"},
        {:jason, "1.4.5"}
      ]
    ]
  end
end
```

### `src/bridge.gleam`

```gleam
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/erlang/process
import glubsub
import glyn/pubsub

pub fn job(args: Dynamic) -> Result(String, List(decode.DecodeError)) {
  let decoder = {
    use key <- decode.field("key", decode.string)
    decode.success(key)
  }
  decode.run(args, decoder)
}

pub fn local() {
  let assert Ok(topic) = glubsub.new_topic()
  let client = process.new_subject()
  let assert Ok(_) = glubsub.subscribe(topic, client)
  let assert Ok(_) = glubsub.broadcast(topic, 7)
  process.receive(client, 1000)
}

pub fn bus() {
  let decoder = {
    use version <- decode.field(0, decode.int)
    use cursor <- decode.field(1, decode.int)
    case version {
      1 -> decode.success(#(1, cursor))
      _ -> decode.failure(#(0, 0), "v1")
    }
  }
  pubsub.new("probe", decoder, #(0, 0))
}

pub fn listen() {
  pubsub.subscribe(bus(), "events")
}

pub fn next(selector) {
  process.selector_receive(selector, 1000)
}
```

### `lib/probe.ex`

```elixir
defmodule Repo do
  use Ecto.Repo, otp_app: :probe, adapter: Ecto.Adapters.Postgres
end

defmodule Setup do
  use Ecto.Migration

  def up do
    execute("CREATE SCHEMA hub")
    execute("CREATE TABLE hub.state (id text PRIMARY KEY)")
    execute("CREATE TABLE hub.effects (id text PRIMARY KEY REFERENCES hub.state)")
    Oban.Migration.up(prefix: "oban")
  end
end

defmodule Worker do
  use Oban.Worker, queue: :probe, max_attempts: 3
  @impl true
  def backoff(_), do: 1

  @impl true
  def perform(%Oban.Job{id: id, args: args, attempt: n}) do
    case IO.inspect(:bridge.job(args), label: "job #{id}/#{n}") do
      {:error, _} ->
        {:cancel, :bad_payload}

      {:ok, key} ->
        sql = "INSERT INTO hub.effects VALUES ($1) ON CONFLICT (id) DO NOTHING"
        rows = Repo.query!(sql, [key]).num_rows
        IO.inspect(rows, label: "effect rows")
        true = {n, rows} in [{1, 1}, {2, 0}]
        if n == 1, do: {:error, :after_commit}, else: :ok
    end
  end
end
```

### `probe.exs`

```elixir
Logger.configure(level: :warning)

Application.put_env(:probe, Repo,
  hostname: "127.0.0.1",
  username: "postgres",
  password: "probe",
  database: "postgres",
  log: false
)

{:ok, _} = Repo.start_link()
:ok = Ecto.Migrator.up(Repo, 1, Setup, log: false)
{:ok, _} = Oban.start_link(repo: Repo, prefix: "oban", queues: false)
rows = fn sql -> Repo.query!(sql).rows end
IO.inspect(rows.("SHOW server_version"), label: "postgres")

counts = fn ->
  rows.("SELECT (SELECT count(*) FROM hub.state), (SELECT count(*) FROM oban.oban_jobs)")
end

write = fn key, mode ->
  Repo.transaction(fn ->
    Repo.query!("INSERT INTO hub.state VALUES ($1)", [key])
    {:ok, job} = Oban.insert(Worker.new(%{"key" => key}))
    [[1, 1]] = IO.inspect(counts.(), label: "inside #{mode}")
    if mode == :rollback, do: Repo.rollback(:forced), else: job.id
  end)
end

{:error, :forced} = write.("gone", :rollback)
[[0, 0]] = IO.inspect(counts.(), label: "after rollback")
{:ok, id} = write.("kept", :commit)
[[1, 1]] = IO.inspect(counts.(), label: "after commit")
{:ok, %{id: bad}} = Oban.insert(Worker.new(%{"key" => 42}))
:ok = Oban.start_queue(queue: :probe, limit: 1, local_only: true)

status = fn ->
  rows.("SELECT id, state::text, attempt, cardinality(errors) FROM oban.oban_jobs ORDER BY id")
end

expected = [[id, "completed", 2, 1], [bad, "cancelled", 1, 1]]

done =
  Enum.any?(1..300, fn _ ->
    Process.sleep(100)
    status.() == expected
  end)

IO.inspect(status.(), label: "jobs")
true = done
[["kept"]] = IO.inspect(rows.("SELECT * FROM hub.effects"), label: "effects")
Repo.query!("CREATE TABLE hub.journal (seq bigint PRIMARY KEY)")

listen = fn ->
  {:ok, pid} =
    Postgrex.Notifications.start_link(
      Repo.config()
      |> Keyword.take([:hostname, :username, :password, :database])
    )

  {:ok, ref} = Postgrex.Notifications.listen(pid, "events")
  {pid, ref}
end

append = fn seq ->
  {:ok, _} =
    Repo.transaction(fn ->
      Repo.query!("INSERT INTO hub.journal VALUES ($1)", [seq])
      Repo.query!("SELECT pg_notify('events', $1)", [to_string(seq)])
    end)
end

{first, ref1} = listen.()
append.(10)

receive do
  {:notification, ^first, ^ref1, "events", "10"} -> :ok
after
  2000 -> raise "missing first hint"
end

GenServer.stop(first)
append.(11)
append.(12)
{second, ref2} = listen.()

[[11], [12]] =
  IO.inspect(rows.("SELECT seq FROM hub.journal WHERE seq > 10 ORDER BY seq"),
    label: "catch-up",
    charlists: :as_lists
  )

append.(13)

receive do
  {:notification, ^second, ^ref2, "events", seq} -> "13" = IO.inspect(seq, label: "live again")
after
  2000 -> raise "missing live hint"
end
```

### `bus.exs`

```elixir
{:ok, 7} = IO.inspect(:bridge.local(), label: "glubsub")
{:ok, _} = Application.ensure_all_started(:syn)
selector = :bridge.listen()

{:ok, peer, remote} =
  :peer.start_link(%{
    name: :sender,
    connection: :standard_io,
    args: [~c"-setcookie", Atom.to_charlist(Node.get_cookie())]
  })

call = fn m, f, a -> :peer.call(peer, m, f, a) end
{:ok, _} = call.(:application, :ensure_all_started, [:syn])
bus = call.(:bridge, :bus, [])

wait = fn n ->
  true =
    Enum.any?(1..100, fn _ ->
      Process.sleep(50)
      call.(:glyn@pubsub, :subscriber_count, [bus, "events"]) == n
    end)
end

send_hint = fn msg -> call.(:glyn@pubsub, :publish, [bus, "events", msg]) end
next = fn -> IO.inspect(:bridge.next(selector), label: "glyn") end
true = Node.connect(remote)
wait.(1)
{:ok, 1} = send_hint.({1, 10})
{:ok, {1, 10}} = next.()
{:ok, 1} = send_hint.({1, 11, "extra"})
{:ok, {1, 11}} = next.()
{:ok, 1} = send_hint.({2, 11})
{:ok, {0, 0}} = next.()
{:ok, 1} = send_hint.({1, "wrong"})
{:ok, {0, 0}} = next.()
true = Node.disconnect(remote)
wait.(0)
{:ok, 0} = IO.inspect(send_hint.({1, 12}), label: "disconnected")
true = Node.connect(remote)
wait.(1)
{:error, _} = next.()
{:ok, 1} = send_hint.({1, 13})
{:ok, {1, 13}} = next.()
:peer.stop(peer)
```

### `run.sh`

```bash
set -euo pipefail
beam() {
  docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:/work" -w /work \
    -e HOME=/work -e ERL_FLAGS="+S 4" "$@"
}
image=elixir:1.18.4-otp-27
beam "$image" bash -ec '
elixir -v
curl -fsSL https://github.com/gleam-lang/gleam/releases/download/v1.16.0/gleam-v1.16.0-x86_64-unknown-linux-musl.tar.gz -o gleam.tar.gz
printf "%s  gleam.tar.gz\n" 1ca1183719a32c2cfb15a845ff6192bd2cb4eaf4d8913bfad9662349f8d9a7ff | sha256sum -c -
tar xzf gleam.tar.gz
./gleam --version
mix local.hex --force
mix local.rebar --force
mix deps.get
export PATH="/work/.mix/elixir/1-18-otp-27:$PATH"
./gleam build
export ERL_LIBS=/work/build/dev/erlang
mix compile
' >build.log 2>&1
pg=$(docker run -d --rm --network none --tmpfs /var/lib/postgresql/data -e POSTGRES_PASSWORD=probe postgres:17)
trap 'docker rm -f "$pg" >/dev/null' EXIT
for i in {1..60}; do
  if docker exec "$pg" pg_isready -h 127.0.0.1 -U postgres; then break; fi
  sleep 1
done
beam --network container:"$pg" "$image" bash -ec 'export ERL_LIBS=/work/build/dev/erlang; mix run probe.exs' 2>&1 | tee db.log
beam --network none "$image" bash -ec 'export ERL_LIBS=/work/build/dev/erlang; elixir --sname receiver --cookie isolated bus.exs' 2>&1 | tee bus.log
```