# Gleam probe: HTTP to a typed OTP actor

**Validated on 2026-12-20, Erlang target.** Wisp on Mist handled real loopback
requests. One `gleam_otp` actor retained a counter across connections. The
compiler rejected both a missing actor branch and a string sent to the typed
subject. Bad JSON reached a runtime `Error` branch instead. This path required
no application FFI. The language decision predates this measurement.

## Reproduce in scratch

Docker Engine 29.1.3, Linux amd64, Alpine 3.25.0, Gleam 1.19.2, Erlang/OTP
28.5.0.10 (ERTS 16.4.0.9), rebar3 3.28.1, curl 8.24.0. The image was local.
Only scratch was mounted; no host ports, repository mount or host installs.
Run the shell blocks in order in one shell. Save the Gleam block as indicated.

```sh
d=$(mktemp -d "${TMPDIR:?}/gleam.XXXXXXXX")
c=$(docker run --rm -d --pull=never -v "$d:/work" -w /work \
  alpine@sha256:69447917796609cfd4bc55d0e4989e311549510ca3c5ee4eb768e25dce5f78bc sleep 1800)
docker exec "$c" apk add --no-cache -q gleam erlang erlang-dev rebar3 curl
probe() { docker exec -u "$(id -u):$(id -g)" -e HOME=/work -w /work/probe "$c" "$@"; }
docker exec -u "$(id -u):$(id -g)" -e HOME=/work "$c" gleam new probe --skip-git
probe gleam add wisp mist gleam_otp gleam_erlang gleam_json
probe gleam add gleam_http
probe gleam deps list
probe gleam build
docker network disconnect bridge "$c"
```

Resolved Hex packages (`gleam deps list`); APK repositories and `gleam add`
float, so compare versions before interpreting a rerun. No lockfile is shipped.
The dependency build emitted deprecation warnings in gramps, Mist and Wisp.

```text
Package       Version
-------       -------
directories   1.2.0
envoy         1.2.0
exception     2.1.1
filepath      1.1.2
gleam_crypto  1.6.0
gleam_erlang  1.3.0
gleam_http    4.5.0
gleam_json    3.1.0
gleam_otp     1.3.0
gleam_stdlib  1.3.2
gleeunit      1.11.0
glisten       9.0.1
gramps        6.0.1
houdini       1.2.1
hpack_erl     0.3.0
logging       1.5.0
marceau       1.3.0
mist          6.0.3
platform      1.0.0
simplifile    2.7.0
splitter      1.3.0
wisp          2.2.2
```

Replace `$d/probe/src/probe.gleam` with this complete module. The `let assert`
lines deliberately fail fast on startup; they do not handle request data.

```gleam
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/http
import gleam/int
import gleam/io
import gleam/json
import gleam/otp/actor
import gleam/string
import mist
import wisp
import wisp/wisp_mist

type Message {
  Add(Int, Subject(Int))
  Read(Subject(Int))
}

fn step(total: Int, msg: Message) -> actor.Next(Int, Message) {
  case msg {
    Add(n, reply) -> {
      process.send(reply, total + n)
      actor.continue(total + n)
    }
    Read(reply) -> {
      process.send(reply, total)
      actor.continue(total)
    }
  }
}

fn serve(req: wisp.Request, counter: Subject(Message)) -> wisp.Response {
  case req.method, req.path {
    http.Get, "/total" -> {
      let n = actor.call(counter, 1000, Read)
      wisp.ok() |> wisp.string_body(int.to_string(n))
    }
    http.Post, "/add" -> {
      use body <- wisp.require_string_body(req)
      let decoder = {
        use n <- decode.field("delta", decode.int)
        decode.success(n)
      }
      let result = json.parse(body, decoder)
      io.println(string.inspect(result))
      case result {
        Ok(n) -> {
          let total = actor.call(counter, 1000, Add(n, _))
          wisp.ok() |> wisp.string_body(int.to_string(total))
        }
        Error(_) -> wisp.bad_request("invalid delta")
      }
    }
    _, _ -> wisp.not_found()
  }
}

pub fn main() {
  let assert Ok(counter) = actor.new(0) |> actor.on_message(step) |> actor.start
  let assert Ok(_) =
    wisp_mist.handler(serve(_, counter.data), wisp.random_string(64))
    |> mist.new
    |> mist.bind("127.0.0.1")
    |> mist.port(8080)
    |> mist.start
  process.sleep_forever()
}
```

```sh
probe gleam format --check src
probe gleam build
docker exec -d -u "$(id -u):$(id -g)" -e HOME=/work -w /work/probe "$c" \
  sh -c 'gleam run > /work/server.log 2>&1'
probe curl --retry 15 --retry-connrefused --retry-delay 1 -fsS -o /dev/null http://127.0.0.1:8080/total
base=http://127.0.0.1:8080
get() { probe curl -sS --max-time 3 -w ' [%{http_code}]\n' "$base/$1"; }
add() { probe curl -sS --max-time 3 -w ' [%{http_code}]\n' --json "$1" "$base/add"; }
get total
add '{"delta":3}'
add '{"delta":"3"}'
add '{}'
add '{'
get total
add '{"delta":-1,"extra":true}'
get total
get missing
```

The first immediate connection attempt returned curl exit 7 before the listener
was ready. The read-only readiness check above retries that case. Run once
against a fresh actor; each line below is the body followed by the status.

```text
0 [200]
3 [200]
Bad request: invalid delta [400]
Bad request: invalid delta [400]
Bad request: invalid delta [400]
3 [200]
2 [200]
2 [200]
Not found [404]
```

`$d/server.log` (one `Result(Int, json.DecodeError)` per POST):

```text
Listening on http://127.0.0.1:8080
Ok(3)
Error(UnableToDecode([DecodeError("Int", "String", ["delta"])]))
Error(UnableToDecode([DecodeError("Field", "Nothing", ["delta"])]))
Error(UnexpectedEndOfInput)
Ok(-1)
```

The total stayed at 3 after all three errors. Only `Ok` sends `Add`. A negative
integer with an extra field passed: checking field type does not enforce a
business range or reject unknown keys. Logging decoded values is test-only.

## Compile failures

Run `probe gleam build` after **each independent edit** to the module above.
The running VM is not the compiler test. Both builds exited 1; the restored
module built with exit 0 and passed `gleam format --check src`.

1. Remove the entire `Read(reply) -> { … }` arm from `step`, keeping the
   constructor. Diagnostic excerpts:

   ```text
   error: Inexhaustive patterns
   The missing patterns are:

       Read(_)
   ```

2. Restore the arm and append:

   ```gleam
   fn wrong(counter: Subject(Message)) {
     process.send(counter, "read")
   }
   ```

   The unused-function warning was separate from the hard error:

   ```text
   error: Type mismatch
   Expected type:

       Message

   Found type:

       String
   ```

Restore the original module, rebuild, then stop the disposable container:

```sh
probe gleam build
docker stop -t 1 "$c"
```

## Where the guarantees stop

Source paths below are relative to `build/packages/` in the resolved project.
They identify library boundaries, not an exhaustive FFI inventory.

- [Wisp](https://hex.pm/packages/wisp/2.2.2) `wisp/src/wisp/wisp_mist.gleam`
  adapts the handler to [Mist](https://hex.pm/packages/mist/6.0.3). The TCP
  layer in `glisten/src/glisten/tcp.gleam` declares an Erlang external for
  `gen_tcp:listen`. No socket shim was needed in `probe`.
- [JSON](https://hex.pm/packages/gleam_json/3.1.0) `gleam_json/src/gleam/json.gleam`
  delegates parsing to `gleam_json/src/gleam_json_ffi.erl` (`json:decode`),
  then runs the decoder on dynamic data. Syntax and shape errors differ even
  though the HTTP response deliberately hides that distinction.
- [Actor](https://hex.pm/packages/gleam_otp/1.3.0) `gleam_otp/src/gleam/otp/actor.gleam`
  delegates `call` to [process](https://hex.pm/packages/gleam_erlang/1.3.0)
  (`gleam_erlang/src/gleam/erlang/process.gleam`). `send` wraps the message
  with a tag and calls `erlang:send`. `Subject(Message)` checks Gleam callers,
  not arbitrary BEAM senders or foreign declarations. `call` can panic on
  timeout or callee exit; its 1,000 ms limit is not a decode `Result`.

This was a sequential, single-VM check, not a load, supervision, restart,
security or durability test. No database or queue was touched. Oban OSS with
Ecto is a separate probe; no interoperability claim follows from this one.

## Integration candidates (documentation review only)

- Start with [llm_wire 0.6.1](https://hexdocs.pm/llm_wire/) for bounded HTTP/SSE
  streaming, OpenAI Responses, Anthropic Messages, Google GenerateContent and
  custom adapters. A typed tool call is a proposal: the Hub must authorize it
  and control execution. [dream_http_client 6.0.1](https://hexdocs.pm/dream_http_client/)
  is a lower-level streaming alternative if an adapter cannot cover the wire format.
- Evaluate [Relay 0.5.1](https://hexdocs.pm/relay/) as an MCP **client**, not just
  a server. It targets frozen revision `2026-07-28`. Before adoption, verify each
  target's protocol revision, authentication, capability discovery and tool calls
  over its actual transport (stdio or Streamable HTTP). Do not infer compatibility
  with older SSE endpoints. [mcp_client 0.1.0](https://hexdocs.pm/mcp_client/)
  advertises stdio, not a replacement for the HTTP path.
- [opengleametry 2.0.0](https://hexdocs.pm/opengleametry/) binds to BEAM
  OpenTelemetry. [Hellhound 0.5.2](https://hexdocs.pm/hellhound/) describes its
  OIDC/OAuth support as pre-production; do not treat it as production assurance.
- [pog 4.1.0](https://hexdocs.pm/pog/) and [Squirrel 4.7.0](https://hexdocs.pm/squirrel/)
  are a PostgreSQL client and typed SQL generator, not a shared transaction with
  Ecto. Keep any atomic state change and Oban OSS enqueue under one Ecto
  transaction owner. Neither alternative was installed in this probe.

### Journal handoff: ordering check, not a database test

Use a durable per-stream cursor ordered by commit visibility, not merely sequence
allocation. On initial connection and reconnect, commit the [LISTEN subscription](https://www.postgresql.org/docs/current/sql-listen.html)
**before** reading a fresh snapshot after the last acknowledged cursor. Buffer
wakeups during replay, drain and reread on hints, and poll periodically even
without hints. Deduplicate by event identity; advance only over a contiguous
processed prefix. A cursor older than retention needs explicit resynchronization.
Notifications alone do not warrant distributed Erlang.

A one-commit model checked all four positions of commit `C` around subscription
`S`, snapshot `R` and drain `D`. With reliable buffered hints, a commit is covered
if visible at `R` or notified after `S`. `SRD` missed none; `RSD` missed `RCSD`.
This tests the handoff order only, not actual delivery, crashes or concurrent writers.

```python
from itertools import permutations

for order in ("SRD", "RSD"):
    traces = ["".join(t) for t in permutations(order + "C")
              if "".join(t).replace("C", "") == order]
    print(order, [t for t in traces if t.index("R") < t.index("C") < t.index("S")])
```
