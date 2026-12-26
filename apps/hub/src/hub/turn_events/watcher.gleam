//// Asks the journal for all open event streams of this hub at once: how far do
//// the turns go that somebody watches? Only a stream whose turn has something
//// after its position reads. A stream registers a position, never a moment, so
//// an event that came between its last read and the registration still wakes it.
//// Nothing here is worth keeping: after a restart the streams register again.

import audit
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

/// An event reaches its readers at most about this late.
pub const period_ms = 500

/// How far these turns go, in any order.
pub type Find =
  fn(List(String)) -> Result(List(audit.Position), storage.Failure)

/// A stream that has everything up to `after` and waits for more.
pub type Reader {
  Reader(stream: Pid, turn_id: String, after: Int, hear: fn(Signal) -> Nil)
}

pub type Signal {
  /// The registration arrived.
  Watched
  /// There is something to read. The registration ended with this signal.
  News
}

pub type Message {
  Watch(Reader)
  Tick
  Found(
    asked: List(String),
    positions: Result(List(audit.Position), storage.Failure),
  )
  Down(process.Down)
}

type State {
  State(
    self: Subject(Message),
    find: Find,
    period_ms: Int,
    readers: Dict(Pid, #(Reader, Monitor)),
    /// The process that asks the journal now.
    asking: Option(Pid),
  )
}

pub fn supervised(
  db: pog.Connection,
  name: Name(Message),
) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() { start(name, audit.positions(db, _), period_ms:) })
}

pub fn start(
  name: Name(Message),
  find: Find,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(self) {
    process.send_after(self, period_ms, Tick)
    let selector =
      process.new_selector()
      |> process.select(self)
      |> process.select_monitors(Down)
    State(self:, find:, period_ms:, readers: dict.new(), asking: None)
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
  case process.named(name) {
    Ok(_) -> process.send(process.named_subject(name), Watch(reader))
    Error(Nil) -> Nil
  }
}

fn next(state: State, message: Message) -> State {
  case message {
    Watch(reader) -> {
      let monitor = case dict.get(state.readers, reader.stream) {
        Ok(#(_, monitor)) -> monitor
        Error(Nil) -> process.monitor(reader.stream)
      }
      reader.hear(Watched)
      let readers =
        dict.insert(state.readers, reader.stream, #(reader, monitor))
      State(..state, readers:)
    }
    Tick -> {
      process.send_after(state.self, state.period_ms, Tick)
      ask(state)
    }
    Found(asked:, positions:) -> tell(state, asked, positions)
    Down(process.ProcessDown(pid:, reason:, ..)) if state.asking == Some(pid) -> {
      case reason {
        process.Normal -> Nil
        process.Killed | process.Abnormal(_) ->
          wisp.log_error("turn events not asked: " <> string.inspect(reason))
      }
      State(..state, asking: None)
    }
    Down(process.ProcessDown(pid:, ..)) ->
      State(..state, readers: dict.delete(state.readers, pid))
    Down(process.PortDown(..)) -> state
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
  case state.asking, turns {
    Some(_), _ | None, [] -> state
    None, [_, ..] -> {
      let State(self:, find:, ..) = state
      let asking =
        process.spawn_unlinked(fn() {
          process.send(self, Found(asked: turns, positions: find(turns)))
        })
      process.monitor(asking)
      State(..state, asking: Some(asking))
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
