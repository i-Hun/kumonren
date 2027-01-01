//// One comparison and subscription in the same actor step. Even an engine
//// that was between HTTP requests when the hint arrived sees the change.
////
//// Several hubs may answer the polls of one engine in turn, and each hears every
//// change. So a cursor holds what the engine saw at each of them, and only the
//// first poll at another hub returns at once.

import gleam/bit_array
import gleam/crypto
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/erlang/process.{type Name, type Subject, type Timer}
import gleam/json
import gleam/list
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result
import gleam/string
import hub/reply
import wisp

const poll_ms = 20_000

// One poll per engine, not per worker. Excess engines back off on unchanged cursors.
const max_waiters = 256

/// Hubs in one cursor. The ones that an engine heard of least recently, such as
/// those before an upgrade, make room.
const max_hubs = 8

pub type Change {
  Work
  Stop
}

type Cursors {
  Cursors(work: String, stop: String)
}

pub opaque type Message {
  Changed(Change)
  Wait(Cursors, Subject(Cursors))
  Expire(Subject(Cursors))
}

type Waiter {
  Waiter(seen: Cursors, timer: Timer)
}

type State {
  State(
    /// Names this hub, or this start of it, in the cursors.
    hub: String,
    /// The generations of this hub alone.
    current: Cursors,
    waiters: Dict(Subject(Cursors), Waiter),
    inbox: Subject(Message),
    wait_ms: Int,
  )
}

pub fn supervised(name: Name(Message)) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() { start(name, wait_ms: poll_ms) })
}

pub fn generation() -> String {
  crypto.strong_random_bytes(8) |> bit_array.base16_encode
}

pub fn start(
  name: Name(Message),
  wait_ms wait_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(inbox) {
    // A restart invalidates both cursors, even without a new notification.
    let current = Cursors(generation(), generation())
    let state = State(generation(), current, dict.new(), inbox, wait_ms)
    Ok(actor.initialised(state))
  })
  |> actor.named(name)
  |> actor.on_message(handle)
  |> actor.start
}

pub fn changed(name: Name(Message), change: Change) -> Nil {
  // A timer addressed to a name can safely expire during a restart.
  process.send_after(process.named_subject(name), 0, Changed(change))
  Nil
}

fn handle(state: State, message: Message) -> actor.Next(State, Message) {
  let full = dict.size(state.waiters) >= max_waiters
  case message {
    Changed(change) -> {
      let current = case change {
        Work -> Cursors(..state.current, work: generation())
        Stop -> Cursors(..state.current, stop: generation())
      }
      let state = State(..state, current:)
      dict.each(state.waiters, fn(to, waiter) {
        process.cancel_timer(waiter.timer)
        process.send(to, seen_here(state, waiter.seen))
      })
      actor.continue(State(..state, waiters: dict.new()))
    }
    Wait(seen, to) -> {
      let next = seen_here(state, seen)
      case next != seen || full {
        True -> {
          process.send(to, next)
          actor.continue(state)
        }
        False -> {
          // Bound each subscription even if the HTTP connection dies silently.
          let timer = process.send_after(state.inbox, state.wait_ms, Expire(to))
          let waiters = dict.insert(state.waiters, to, Waiter(seen, timer))
          actor.continue(State(..state, waiters:))
        }
      }
    }
    Expire(to) -> {
      case dict.get(state.waiters, to) {
        Ok(waiter) -> process.send(to, waiter.seen)
        Error(Nil) -> Nil
      }
      actor.continue(State(..state, waiters: dict.delete(state.waiters, to)))
    }
  }
}

/// The cursors of an engine once it has heard of the changes here. The same ones
/// when it had already.
fn seen_here(state: State, seen: Cursors) -> Cursors {
  let State(hub:, current:, ..) = state
  Cursors(
    work: marked(seen.work, hub, current.work),
    stop: marked(seen.stop, hub, current.stop),
  )
}

fn marked(cursor: String, hub: String, generation: String) -> String {
  let own = hub <> ":" <> generation
  let marks = string.split(cursor, ",")
  case list.contains(marks, own) {
    True -> cursor
    False -> {
      let others =
        list.filter(marks, fn(mark) {
          mark != "" && !string.starts_with(mark, hub <> ":")
        })
      [own, ..others] |> list.take(max_hubs) |> string.join(",")
    }
  }
}

type Failure {
  Unavailable
}

fn wait(name: Name(Message), seen: Cursors) -> Result(Cursors, Failure) {
  use pid <- result.try(
    process.named(name) |> result.replace_error(Unavailable),
  )
  let monitor = process.monitor(pid)
  let answers = process.new_subject()
  process.send_after(process.named_subject(name), 0, Wait(seen, answers))
  let answer =
    process.new_selector()
    |> process.select_map(answers, Ok)
    |> process.select_specific_monitor(monitor, fn(_) { Error(Nil) })
    |> process.selector_receive(poll_ms + 1000)
    |> result.flatten
    |> result.replace_error(Unavailable)
  process.demonitor_process(monitor)
  answer
}

pub fn poll(request: wisp.Request, name: Name(Message)) -> wisp.Response {
  use body <- wisp.require_json(wisp.set_max_body_size(request, 1024))
  let cursors = {
    use work <- decode.field("work", decode.string)
    use stop <- decode.field("stop", decode.string)
    decode.success(Cursors(work, stop))
  }
  case decode.run(body, cursors) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(seen) ->
      case wait(name, seen) {
        Error(Unavailable) -> reply.problem("try_again", 503)
        Ok(current) ->
          reply.ok(
            [
              #("work", json.string(current.work)),
              #("stop", json.string(current.stop)),
            ],
            200,
          )
      }
  }
}
