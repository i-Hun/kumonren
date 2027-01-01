//// What was decided about the connections of sandboxes, on its way to the
//// action log of the hub. A report is made again until the hub takes it.
//// Repeats of one sandbox and host within a window are one report, so that a
//// loop in a sandbox writes a bounded number of rows. All is in memory and
//// bounded: what waits for the hub, and what was told and is not told again.

import ffi
import gleam/bool
import gleam/dict.{type Dict}
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/otp/actor
import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import launcher/report

/// `capacity` bounds what waits for the hub, and `per_sandbox` what one sandbox
/// has there and was told within the window. When more than `remembered` are
/// known, the oldest told ones are forgotten, so a repeat may be told early.
/// `decision` is the word of the log of the launcher.
pub type Settings {
  Settings(
    decision: String,
    window_ms: Int,
    retry_ms: Int,
    capacity: Int,
    per_sandbox: Int,
    remembered: Int,
  )
}

/// Connections of one kind are told once an hour: one entry says that this
/// sandbox reached this host, or was refused it. Entries are kept for ever.
pub fn hourly(decision: String) -> Settings {
  Settings(
    decision:,
    window_ms: 3_600_000,
    retry_ms: 2000,
    capacity: 4096,
    per_sandbox: 256,
    remembered: 32_768,
  )
}

/// Sandbox and host.
pub type Report =
  fn(String, String) -> Result(Nil, report.Failure)

/// Where a line goes: one that tells a connection, and one that says that some
/// are missing.
pub type Write {
  Write(connection: fn(String) -> Nil, warning: fn(String) -> Nil)
}

pub opaque type Queue {
  Queue(name: process.Name(Message))
}

pub opaque type Message {
  Add(Key, shown: String)
  Sent(Result(Nil, report.Failure))
  Retry
}

type Key =
  #(String, String)

/// How far a report is.
type Stage {
  Waiting
  /// The hub took it at this time, in milliseconds.
  Told(at: Int)
}

type State {
  State(
    self: Subject(Message),
    /// The hosts of each sandbox.
    known: Dict(String, Dict(String, Stage)),
    /// Those that wait. The first one is on its way while `sending`.
    pending: List(Key),
    sending: Bool,
    /// When the log last said that a sandbox lost some.
    lost: Dict(String, Int),
  )
}

pub fn new() -> Queue {
  Queue(process.new_name("sandbox_reports"))
}

pub fn supervised(
  queue: Queue,
  settings: Settings,
  report: Report,
  write: Write,
) -> ChildSpecification(Nil) {
  supervision.worker(fn() { start(queue, settings, report, write) })
}

pub fn start(
  queue: Queue,
  settings: Settings,
  report: Report,
  write: Write,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(self) {
    actor.initialised(State(self, dict.new(), [], False, dict.new()))
    |> actor.selecting(process.new_selector() |> process.select(self))
    |> actor.returning(Nil)
    |> Ok
  })
  |> actor.named(queue.name)
  |> actor.on_message(fn(state, message) {
    actor.continue(answer(state, message, settings, report, write))
  })
  |> actor.start
}

/// It never waits, so a caller is not held by a slow hub. `shown` is what the
/// log of the launcher says of the connection: the host, or more.
pub fn add(
  queue: Queue,
  sandbox: String,
  host: String,
  shown shown: String,
) -> Nil {
  process.send(process.named_subject(queue.name), Add(#(sandbox, host), shown:))
}

fn answer(
  state: State,
  message: Message,
  settings: Settings,
  report: Report,
  write: Write,
) -> State {
  case message {
    Add(key, shown:) -> take(state, key, shown, settings, report, write)
    Sent(Ok(Nil)) ->
      case state.pending {
        [key, ..rest] ->
          State(..put(state, key, Told(ffi.monotonic_ms())), pending: rest)
          |> forget(settings.remembered)
          |> send(report)
        [] -> send(state, report)
      }
    // To the back, so that one which the hub never takes does not hold the rest.
    Sent(Error(_)) -> {
      let pending = case state.pending {
        [first, ..rest] -> list.append(rest, [first])
        [] -> []
      }
      process.send_after(state.self, settings.retry_ms, Retry)
      State(..state, pending:)
    }
    Retry -> send(state, report)
  }
}

fn take(
  state: State,
  key: Key,
  shown: String,
  settings: Settings,
  report: Report,
  write: Write,
) -> State {
  let now = ffi.monotonic_ms()
  let counts = fn(stage) {
    case stage {
      Waiting -> True
      Told(at:) -> now - at < settings.window_ms
    }
  }
  let own = hosts(state, key.0)
  let repeated =
    dict.get(own, key.1) |> result.map(counts) |> result.unwrap(False)
  use <- bool.guard(repeated, state)
  let own = dict.filter(own, fn(_, stage) { counts(stage) })
  let lose = lose(state, key.0, now, settings, write, _)
  use <- bool.lazy_guard(dict.size(own) >= settings.per_sandbox, fn() {
    lose("it has too many")
  })
  use <- bool.lazy_guard(list.length(state.pending) >= settings.capacity, fn() {
    lose("too many wait for the hub")
  })
  write.connection(
    "sandbox " <> key.0 <> " " <> settings.decision <> ": " <> shown,
  )
  let state =
    State(
      ..state,
      known: dict.insert(state.known, key.0, dict.insert(own, key.1, Waiting)),
      pending: list.append(state.pending, [key]),
    )
  case state.sending {
    True -> state
    False -> send(state, report)
  }
}

/// Said once in a window for one sandbox.
fn lose(
  state: State,
  sandbox: String,
  now: Int,
  settings: Settings,
  write: Write,
  why: String,
) -> State {
  let lost =
    dict.filter(state.lost, fn(_, at) { now - at < settings.window_ms })
  use <- bool.guard(dict.has_key(lost, sandbox), State(..state, lost:))
  write.warning(
    "some "
    <> settings.decision
    <> " connections of sandbox "
    <> sandbox
    <> " are not told: "
    <> why,
  )
  State(..state, lost: dict.insert(lost, sandbox, now))
}

fn hosts(state: State, sandbox: String) -> Dict(String, Stage) {
  dict.get(state.known, sandbox) |> result.unwrap(dict.new())
}

fn put(state: State, key: Key, stage: Stage) -> State {
  let own = dict.insert(hosts(state, key.0), key.1, stage)
  State(..state, known: dict.insert(state.known, key.0, own))
}

/// Keeps the newer half of what was told once too many are known, so that it
/// has to look at them all only now and then.
fn forget(state: State, remembered: Int) -> State {
  let size = dict.fold(state.known, 0, fn(sum, _, own) { sum + dict.size(own) })
  use <- bool.guard(size <= remembered, state)
  let times =
    dict.values(state.known)
    |> list.flat_map(dict.values)
    |> list.filter_map(fn(stage) {
      case stage {
        Waiting -> Error(Nil)
        Told(at:) -> Ok(at)
      }
    })
    |> list.sort(int.compare)
  let middle =
    list.drop(times, list.length(times) / 2) |> list.first |> result.unwrap(0)
  let known =
    dict.map_values(state.known, fn(_, own) {
      dict.filter(own, fn(_, stage) {
        case stage {
          Waiting -> True
          Told(at:) -> at > middle
        }
      })
    })
    |> dict.filter(fn(_, own) { !dict.is_empty(own) })
  State(..state, known:)
}

/// One at a time, in a process of its own, so that the queue goes on taking.
fn send(state: State, report: Report) -> State {
  case state.pending {
    [] -> State(..state, sending: False)
    [#(sandbox, host), ..] -> {
      let self = state.self
      process.spawn(fn() { process.send(self, Sent(report(sandbox, host))) })
      State(..state, sending: True)
    }
  }
}
