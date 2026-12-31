//// What an application tells its operator: values in the text format of
//// Prometheus and the counters behind them, on a port of their own. A label
//// takes one of a few fixed words, never anything about a person.

import gleam/bytes_tree
import gleam/dict.{type Dict}
import gleam/erlang/process.{type Name, type Subject}
import gleam/http/request.{type Request}
import gleam/http/response
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import gleam/string
import mist

pub type Kind {
  Counter
  Gauge
}

/// One value, with the pairs of label and word that tell it from the others.
pub type Sample {
  Sample(labels: List(#(String, String)), value: Int)
}

pub type Family {
  Family(name: String, help: String, kind: Kind, samples: List(Sample))
}

/// A family with one value and no label.
pub fn single(name: String, help: String, kind: Kind, value: Int) -> Family {
  Family(name, help, kind, [Sample([], value)])
}

pub fn render(families: List(Family)) -> String {
  list.map(families, family) |> string.concat
}

fn family(family: Family) -> String {
  let Family(name:, help:, kind:, samples:) = family
  let kind = case kind {
    Counter -> "counter"
    Gauge -> "gauge"
  }
  let header =
    "# HELP " <> name <> " " <> help <> "\n# TYPE " <> name <> " " <> kind
  let lines =
    list.map(samples, fn(sample) {
      let pairs =
        list.map(sample.labels, fn(label) {
          label.0 <> "=\"" <> label.1 <> "\""
        })
      let labels = case pairs {
        [] -> ""
        _ -> "{" <> string.join(pairs, ",") <> "}"
      }
      name <> labels <> " " <> int.to_string(sample.value) <> "\n"
    })
  header <> "\n" <> string.concat(lines)
}

/// Numbers by name that any process may change. They start at zero with the
/// process that keeps them.
pub opaque type Tally {
  Tally(name: Name(Message))
}

pub opaque type Message {
  Add(key: String, amount: Int)
  Set(key: String, value: Int)
  Read(reply: Subject(Dict(String, Int)))
}

const answer_ms = 5000

pub fn tally() -> Tally {
  Tally(process.new_name("metrics_tally"))
}

/// Start it before whoever counts.
pub fn supervised(tally: Tally) -> ChildSpecification(Nil) {
  use <- supervision.worker
  actor.new(dict.new())
  |> actor.named(tally.name)
  |> actor.on_message(fn(values, message) {
    actor.continue(case message {
      Add(key, amount) -> dict.insert(values, key, value(values, key) + amount)
      Set(key, value) -> dict.insert(values, key, value)
      Read(reply) -> {
        process.send(reply, values)
        values
      }
    })
  })
  |> actor.start
  |> result.map(fn(started) { actor.Started(started.pid, Nil) })
}

pub fn add(tally: Tally, key: String, amount: Int) -> Nil {
  process.send(process.named_subject(tally.name), Add(key, amount))
}

pub fn set(tally: Tally, key: String, to value: Int) -> Nil {
  process.send(process.named_subject(tally.name), Set(key, value))
}

pub fn read(tally: Tally) -> Dict(String, Int) {
  process.call(process.named_subject(tally.name), answer_ms, Read)
}

const look_ms = 200

/// Waits until the number under a name is zero, about `within_ms` at most.
pub fn until_zero(tally: Tally, key: String, within_ms within_ms: Int) -> Nil {
  case value(read(tally), key) > 0 && within_ms > 0 {
    True -> {
      process.sleep(look_ms)
      until_zero(tally, key, within_ms: within_ms - look_ms)
    }
    False -> Nil
  }
}

/// The number under a name, zero before the first change.
pub fn value(values: Dict(String, Int), key: String) -> Int {
  dict.get(values, key) |> result.unwrap(0)
}

/// The variable of the port holds no port number.
pub type PortError {
  InvalidPort
}

/// The port of the variable that turns the listener on: none without it.
pub fn port(setting: Option(String)) -> Result(Option(Int), PortError) {
  case setting {
    None | Some("") -> Ok(None)
    Some(text) ->
      case int.parse(text) {
        Ok(port) if port > 0 && port < 65_536 -> Ok(Some(port))
        _ -> Error(InvalidPort)
      }
  }
}

/// Serves `/metrics`, `/healthz` and `/readyz`. Nobody signs in here: keep the
/// port inside the cluster. `/healthz` only says that the process answers, so
/// a restart never follows from something that is down elsewhere.
pub fn listener(
  bind bind: String,
  port port: Int,
  collect collect: fn() -> List(Family),
  ready ready: fn() -> Bool,
) -> ChildSpecification(supervisor.Supervisor) {
  fn(request: Request(mist.Connection)) {
    let #(status, body) = answer(request.path, collect, ready)
    response.new(status)
    |> response.set_header(
      "content-type",
      "text/plain; version=0.0.4; charset=utf-8",
    )
    |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
  }
  |> mist.new
  |> mist.bind(bind)
  |> mist.port(port)
  |> mist.supervised
}

/// What the listener says to a request for this path.
pub fn answer(
  path: String,
  collect: fn() -> List(Family),
  ready: fn() -> Bool,
) -> #(Int, String) {
  case path {
    "/metrics" -> #(200, render(collect()))
    "/healthz" -> #(200, "ok\n")
    "/readyz" ->
      case ready() {
        True -> #(200, "ok\n")
        False -> #(503, "not ready\n")
      }
    _ -> #(404, "")
  }
}
