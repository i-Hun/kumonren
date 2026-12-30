//// Sends the action log to the destination of the company, in the order of its
//// numbers and each entry at least once. It only reads the log, so a slow or
//// missing receiver delays nothing else. Nothing is ever given up: what the
//// receiver did not take is sent again.

import audit
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result
import hub/audit_export/otlp
import hub/collector
import hub/guard
import pog
import storage
import wisp

const every_ms = 5000

/// Shorter than the lease of the position, or another hub would send too.
const timeout_ms = 10_000

/// Entries of one request.
const batch = 200

/// How one pass ended.
pub type End {
  /// Nothing waits, or another hub sends it.
  NothingWaits
  /// The entries come back when their lease ends.
  NotTaken(collector.SendFailure)
  NotRead(storage.Failure)
}

pub fn supervised(
  database: pog.Connection,
  url: String,
) -> supervision.ChildSpecification(Nil) {
  let post = collector.http(url, timeout_ms)
  supervision.worker(fn() { start(database, post, period_ms: every_ms) })
}

pub fn start(
  database: pog.Connection,
  post: collector.Post,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
    process.send_after(tick, period_ms, Nil)
    actor.initialised(tick) |> Ok
  })
  |> actor.on_message(fn(tick, _) {
    guard.run("action log not sent", fn() { report(pass(database, post)) })
    process.send_after(tick, period_ms, Nil)
    actor.continue(tick)
  })
  |> actor.start
}

/// Sends batches until none waits or one is not taken. No connection of the
/// database is held while a batch is sent.
pub fn pass(database: pog.Connection, post: collector.Post) -> End {
  case send_next(database, post) {
    Ok(True) -> pass(database, post)
    Ok(False) -> NothingWaits
    Error(end) -> end
  }
}

fn send_next(
  database: pog.Connection,
  post: collector.Post,
) -> Result(Bool, End) {
  use entries <- result.try(
    audit.take_unsent_actions(database, limit: batch)
    |> result.map_error(NotRead),
  )
  case list.last(entries) {
    Error(Nil) -> Ok(False)
    Ok(last) -> {
      use Nil <- result.try(
        post(otlp.body(entries)) |> result.map_error(NotTaken),
      )
      audit.actions_sent(database, last.id)
      |> result.replace(True)
      |> result.map_error(NotRead)
    }
  }
}

fn report(end: End) -> Nil {
  case end {
    NothingWaits -> Nil
    NotTaken(collector.Refused(status:)) ->
      wisp.log_warning(
        "action log not sent: the receiver answered "
        <> int.to_string(status)
        <> ", it is tried again",
      )
    NotTaken(collector.PartialRejection) ->
      wisp.log_warning(
        "action log not sent: the receiver rejected part of the batch, it is tried again",
      )
    NotTaken(collector.InvalidAcknowledgement) ->
      wisp.log_warning(
        "action log not sent: the receiver did not acknowledge the batch, it is tried again",
      )
    NotTaken(collector.NoAnswer) ->
      wisp.log_warning(
        "action log not sent: the receiver does not answer, it is tried again",
      )
    NotRead(storage.Unavailable) ->
      wisp.log_warning("action log not sent: the database is unavailable")
    NotRead(storage.Constraint(name:)) ->
      wisp.log_error("action log not sent: " <> name)
    NotRead(storage.Defect(detail:)) ->
      wisp.log_error("action log not sent: " <> detail)
  }
}
