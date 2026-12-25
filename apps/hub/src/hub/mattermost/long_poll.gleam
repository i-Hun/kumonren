//// The long poll of Telegram: the hub asks what people wrote to the bot, so
//// Telegram needs no way into the hub. A call waits until something is written.
//// What was not confirmed comes again, also after a crash.

import gleam/erlang/process.{type Subject}
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result
import gleam/string
import mattermost
import pog
import wisp

/// How long one call waits for something to be written.
const wait_seconds = 50

/// Before the next call after one that failed.
const again_ms = 5000

pub fn supervised(
  db: pog.Connection,
  token: String,
) -> supervision.ChildSpecification(Nil) {
  let api = mattermost.telegram_api
  supervision.worker(fn() { start(db, api, token, wait_seconds:, again_ms:) })
}

/// What the next call needs.
type Poll {
  Poll(itself: Subject(Nil), offset: Int)
}

pub fn start(
  db: pog.Connection,
  api: String,
  token: String,
  wait_seconds wait_seconds: Int,
  again_ms again_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(itself: Subject(Nil)) {
    process.send(itself, Nil)
    actor.initialised(Poll(itself:, offset: 0))
    |> actor.selecting(process.new_selector() |> process.select(itself))
    |> Ok
  })
  |> actor.on_message(fn(poll: Poll, _) {
    let call = fn() {
      mattermost.telegram_poll(
        db,
        api:,
        token:,
        offset: poll.offset,
        wait_seconds:,
      )
    }
    case apart(call) {
      Ok(offset) -> {
        process.send(poll.itself, Nil)
        actor.continue(Poll(..poll, offset:))
      }
      Error(Skipped(reason:)) -> {
        wisp.log_warning("telegram: " <> reason)
        process.send_after(poll.itself, again_ms, Nil)
        actor.continue(poll)
      }
    }
  })
  |> actor.start
}

/// Why a call brought nothing, in words for the log.
type Skipped {
  Skipped(reason: String)
}

/// The call in a process of its own, so that a crash of the driver costs one
/// call and no restart. The reason of a crash is not written: it can hold the
/// address of the call, and the token is part of it.
fn apart(
  call: fn() -> Result(Int, mattermost.NotPolled),
) -> Result(Int, Skipped) {
  let answer = process.new_subject()
  let monitor =
    process.spawn_unlinked(fn() { process.send(answer, call()) })
    |> process.monitor
  let _ =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(down) { down })
    |> process.selector_receive_forever
  case process.receive(answer, 0) {
    Ok(polled) ->
      result.map_error(polled, fn(reason) { Skipped(string.inspect(reason)) })
    Error(Nil) -> Error(Skipped("the poll crashed"))
  }
}
