//// What was decided about the connections of sandboxes, on its way to the
//// action log of the hub. A report is made again until the hub takes it.
//// Repeats of one sandbox and host within a window are one report, so that a
//// loop in a sandbox writes a bounded number of rows. The queue is bounded and
//// in memory.

import gleam/dict.{type Dict}
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/otp/actor
import gleam/otp/supervision.{type ChildSpecification}
import gleam/time/timestamp
import launcher/report

/// `capacity` bounds what waits and what was told within the window, and
/// `per_sandbox` keeps one sandbox from filling it for the others. `decision`
/// is the word of the log of the launcher.
pub type Settings {
  Settings(
    decision: String,
    window_ms: Int,
    retry_ms: Int,
    capacity: Int,
    per_sandbox: Int,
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

type State {
  State(
    self: Subject(Message),
    /// When each one that still counts was taken, in milliseconds.
    taken: Dict(Key, Int),
    /// The first one is on its way while `sending`.
    pending: List(Key),
    sending: Bool,
    full: Bool,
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
    actor.initialised(State(self, dict.new(), [], False, False))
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
      send(State(..state, pending: list.drop(state.pending, 1)), report)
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
  let now = now_ms()
  let taken =
    dict.filter(state.taken, fn(other, at) {
      now - at < settings.window_ms || list.contains(state.pending, other)
    })
  let state = State(..state, taken:)
  let own = list.count(dict.keys(taken), fn(other) { other.0 == key.0 })
  let room = dict.size(taken) < settings.capacity && own < settings.per_sandbox
  case dict.has_key(taken, key), room {
    True, _ -> state
    False, False -> {
      case state.full {
        True -> Nil
        False ->
          write.warning(
            "queue of "
            <> settings.decision
            <> " connections is full: the action log misses some",
          )
      }
      State(..state, full: True)
    }
    False, True -> {
      write.connection(
        "sandbox " <> key.0 <> " " <> settings.decision <> ": " <> shown,
      )
      let state =
        State(
          ..state,
          taken: dict.insert(taken, key, now),
          pending: list.append(state.pending, [key]),
          full: False,
        )
      case state.sending {
        True -> state
        False -> send(state, report)
      }
    }
  }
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

fn now_ms() -> Int {
  let #(seconds, nanoseconds) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  seconds * 1000 + nanoseconds / 1_000_000
}
