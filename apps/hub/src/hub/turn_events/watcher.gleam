//// Asks the journal for all open event streams of this hub at once: how far do
//// the turns go that somebody watches? Only a stream whose turn has something
//// after its position reads. A hint that crossed the last read prompts another
//// check at registration. Even without hints the position tells what was missed.
//// Nothing here is worth keeping: after a restart the streams register again.

import audit
import ffi
import gleam/dict.{type Dict}
import gleam/erlang/process.{type Monitor, type Name, type Pid, type Subject}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/supervision
import gleam/string
import pog
import storage
import wisp

/// How often to check positions even if a journal hint went missing.
pub const period_ms = 5000

/// Collect a burst of writes without waiting for the journal to go quiet.
const batch_ms = 10

/// How far these turns go, in any order.
pub type Find =
  fn(List(String)) -> Result(List(audit.Position), storage.Failure)

/// A stream that has everything up to `after` and waits for more.
pub type Reader {
  Reader(
    stream: Pid,
    turn_id: String,
    after: Int,
    /// Monotonic time before the page read, not the time of registration.
    read_ms: Int,
    hear: fn(Signal) -> Nil,
  )
}

pub type Signal {
  /// The registration arrived.
  Watched
  /// There is something to read. The registration ended with this signal.
  News
}

pub type Message {
  Watch(Reader)
  Changed
  Tick
  Check
  Found(
    asked: List(String),
    positions: Result(List(audit.Position), storage.Failure),
  )
  Down(process.Down)
}

type Question {
  Idle
  Scheduled
  Asking(pid: Pid, again: Bool)
}

type State {
  State(
    self: Subject(Message),
    find: Find,
    period_ms: Int,
    readers: Dict(Pid, #(Reader, Monitor)),
    question: Question,
    last_hint_ms: Option(Int),
  )
}

pub fn supervised(
  database: pog.Connection,
  name: Name(Message),
) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() {
    start(name, audit.positions(database, _), period_ms:)
  })
}

pub fn start(
  name: Name(Message),
  find: Find,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(inbox) {
    // Answers and timers belong to this watcher, not to its replacement.
    let self = process.new_subject()
    process.send_after(self, period_ms, Tick)
    let selector =
      process.new_selector()
      |> process.select(inbox)
      |> process.select(self)
      |> process.select_monitors(Down)
    State(
      self:,
      find:,
      period_ms:,
      readers: dict.new(),
      question: Idle,
      last_hint_ms: None,
    )
    |> actor.initialised
    |> actor.selecting(selector)
    |> Ok
  })
  |> actor.on_message(fn(state, message) {
    actor.continue(next(state, message))
  })
  |> actor.named(name)
  |> actor.start
}

/// Registers the reader until there is news or its process ends. A new
/// registration replaces the last one of the same process. Without a watcher
/// nothing happens, and the reader hears no `Watched`.
pub fn watch(name: Name(Message), reader: Reader) -> Nil {
  send(name, Watch(reader))
}

/// A journal write may have committed. Only the positions can wake a reader.
pub fn changed(name: Name(Message)) -> Nil {
  send(name, Changed)
}

fn send(name: Name(Message), message: Message) -> Nil {
  // A named timer drops the message if the watcher has gone away. A lookup
  // followed by a send would race a restart.
  process.send_after(process.named_subject(name), 0, message)
  Nil
}

fn next(state: State, message: Message) -> State {
  case message {
    Watch(reader) -> {
      let #(monitor, fresh) = case dict.get(state.readers, reader.stream) {
        Ok(#(old, monitor)) -> #(
          monitor,
          old.turn_id != reader.turn_id || old.after != reader.after,
        )
        Error(Nil) -> #(process.monitor(reader.stream), True)
      }
      reader.hear(Watched)
      let readers =
        dict.insert(state.readers, reader.stream, #(reader, monitor))
      let registered = State(..state, readers:)
      // Repeating a registration checks the watcher, not the journal.
      case state.last_hint_ms {
        Some(hint) if fresh && hint >= reader.read_ms -> schedule(registered)
        _ -> registered
      }
    }
    Changed -> schedule(State(..state, last_hint_ms: Some(ffi.monotonic_ms())))
    Tick -> {
      process.send_after(state.self, state.period_ms, Tick)
      schedule(state)
    }
    Check -> ask(state)
    Found(asked:, positions:) -> tell(state, asked, positions)
    Down(process.ProcessDown(pid:, reason:, ..)) ->
      case state.question {
        Asking(asking, again) if asking == pid -> {
          case reason {
            process.Normal -> Nil
            process.Killed | process.Abnormal(_) ->
              wisp.log_error(
                "turn events not asked: " <> string.inspect(reason),
              )
          }
          let idle = State(..state, question: Idle)
          case again {
            True -> schedule(idle)
            False -> idle
          }
        }
        Idle | Scheduled | Asking(..) ->
          State(..state, readers: dict.delete(state.readers, pid))
      }
    Down(process.PortDown(..)) -> state
  }
}

/// A question in flight may have taken its snapshot before the write.
/// Keep one more question, no matter how many hints arrive meanwhile.
fn schedule(state: State) -> State {
  case state.question {
    Scheduled | Asking(_, True) -> state
    Asking(pid, False) -> State(..state, question: Asking(pid, True))
    Idle ->
      case dict.size(state.readers) {
        0 -> state
        _ -> {
          process.send_after(state.self, batch_ms, Check)
          State(..state, question: Scheduled)
        }
      }
  }
}

/// A process of its own asks: the database may be slow and its driver may crash,
/// and streams come and go meanwhile. There is never more than one question.
fn ask(state: State) -> State {
  let turns =
    dict.fold(state.readers, dict.new(), fn(turns, _, watched) {
      dict.insert(turns, { watched.0 }.turn_id, Nil)
    })
    |> dict.keys
  case turns {
    [] -> State(..state, question: Idle)
    [_, ..] -> {
      let State(self:, find:, ..) = state
      let asking =
        process.spawn_unlinked(fn() {
          process.send(self, Found(asked: turns, positions: find(turns)))
        })
      process.monitor(asking)
      State(..state, question: Asking(asking, again: False))
    }
  }
}

fn tell(
  state: State,
  asked: List(String),
  positions: Result(List(audit.Position), storage.Failure),
) -> State {
  case positions {
    // The next tick asks again.
    Error(storage.Unavailable) -> state
    // It will not get better. The readers go on as if each were alone, and
    // their own reading says what is wrong.
    Error(storage.Constraint(_) as failure)
    | Error(storage.Defect(_) as failure) -> {
      wisp.log_error("turn events not asked: " <> string.inspect(failure))
      wake(state, fn(_) { True })
    }
    Ok(positions) -> {
      // A turn that was asked for and has no position is gone.
      let gone = list.map(asked, fn(turn_id) { #(turn_id, None) })
      let found = list.map(positions, fn(at) { #(at.turn_id, Some(at)) })
      let positions = dict.from_list(list.append(gone, found))
      wake(state, fn(reader) {
        case dict.get(positions, reader.turn_id) {
          Ok(Some(at)) ->
            at.last_sequence != reader.after || at.final_sequence != None
          Ok(None) -> True
          // It registered after the question.
          Error(Nil) -> False
        }
      })
    }
  }
}

fn wake(state: State, has_news: fn(Reader) -> Bool) -> State {
  let readers =
    dict.filter(state.readers, fn(_, watched) {
      let #(reader, monitor) = watched
      let woken = has_news(reader)
      case woken {
        True -> {
          process.demonitor_process(monitor)
          reader.hear(News)
        }
        False -> Nil
      }
      !woken
    })
  State(..state, readers:)
}
