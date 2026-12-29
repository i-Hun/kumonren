//// One comparison and subscription in the same actor step. Even an engine
//// that was between HTTP requests when the hint arrived sees the change.

import gleam/bit_array
import gleam/crypto
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/erlang/process.{type Name, type Subject, type Timer}
import gleam/json
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result
import hub/reply
import wisp

const poll_ms = 20_000

// One poll per engine, not per worker. Excess engines back off on unchanged cursors.
const max_waiters = 256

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

type State {
  State(
    current: Cursors,
    waiters: Dict(Subject(Cursors), Timer),
    inbox: Subject(Message),
    wait_ms: Int,
  )
}

pub fn supervised(name: Name(Message)) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() { start(name, wait_ms: poll_ms) })
}

fn generation() -> String {
  crypto.strong_random_bytes(16) |> bit_array.base16_encode
}

pub fn start(
  name: Name(Message),
  wait_ms wait_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(inbox) {
    // A restart invalidates both cursors, even without a new notification.
    let current = Cursors(generation(), generation())
    Ok(actor.initialised(State(current, dict.new(), inbox, wait_ms)))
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
      dict.each(state.waiters, fn(to, timer) {
        process.cancel_timer(timer)
        process.send(to, current)
      })
      actor.continue(State(..state, current:, waiters: dict.new()))
    }
    Wait(seen, to) if seen != state.current || full -> {
      process.send(to, state.current)
      actor.continue(state)
    }
    Wait(_, to) -> {
      // Bound each subscription even if the HTTP connection dies silently.
      let timer = process.send_after(state.inbox, state.wait_ms, Expire(to))
      let waiters = dict.insert(state.waiters, to, timer)
      actor.continue(State(..state, waiters:))
    }
    Expire(to) -> {
      case dict.has_key(state.waiters, to) {
        True -> process.send(to, state.current)
        False -> Nil
      }
      actor.continue(State(..state, waiters: dict.delete(state.waiters, to)))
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
