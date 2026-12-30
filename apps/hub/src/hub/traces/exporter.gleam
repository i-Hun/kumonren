//// Sends one trace for every turn that has ended. It reads what the database
//// already holds and no step of a turn calls it, so a slow or missing receiver
//// delays no turn.

import audit
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/order
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result
import gleam/string
import gleam/time/duration
import gleam/time/timestamp.{type Timestamp}
import history
import hub/collector
import hub/guard
import hub/langfuse
import hub/traces/otlp
import hub/traces/settings.{
  type Settings, type Texts, Langfuse, Settings, TextsLeftOut,
}
import hub/traces/trace.{type Trace}
import pog
import storage
import wisp

const every_ms = 5000

/// Shorter than the lease of a turn, or another hub would send it meanwhile.
const timeout_ms = 10_000

/// How long a trace waits for the price of a request.
const price_seconds = 300

pub type Exporter {
  Exporter(
    database: pog.Connection,
    texts: Texts,
    post: collector.Post,
    now: fn() -> Timestamp,
  )
}

/// What one pass did with each turn it took, in order, and why it ended.
pub type Pass {
  Pass(turns: List(#(String, Fate)), end: End)
}

pub type Fate {
  Sent
  /// The receiver will never take this trace.
  GivenUp(status: Int)
  /// OTLP forbids retrying a partial success: some spans may have been taken.
  GivenUpAfterPartialRejection
  /// It comes back after its lease.
  NotTaken(collector.SendFailure)
  /// It comes back after its lease: the price of a request is not known yet.
  WaitsForPrice
  /// The records do not make a trace, and they never change.
  Broken
  /// It comes back after its lease: the query for its records is broken.
  Unreadable
}

pub type End {
  NothingWaits
  /// The next turn would fare the same.
  ReceiverAway
  DatabaseAway
  /// The query for the next turn is broken.
  NotRead(detail: String)
}

pub fn supervised(
  database: pog.Connection,
  settings: Settings,
) -> supervision.ChildSpecification(Nil) {
  let exporter = configured(database, settings)
  supervision.worker(fn() { start(exporter, period_ms: every_ms) })
}

pub fn configured(database: pog.Connection, settings: Settings) -> Exporter {
  let #(texts, post) = case settings {
    Settings(url:, texts:) -> #(texts, collector.http(url, timeout_ms))
    Langfuse(destination:) -> #(TextsLeftOut, langfuse.post(destination))
  }
  Exporter(database:, texts:, post:, now: timestamp.system_time)
}

pub fn start(
  exporter: Exporter,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
    process.send_after(tick, period_ms, Nil)
    actor.initialised(tick) |> Ok
  })
  |> actor.on_message(fn(tick, _) {
    guard.run("traces not sent", fn() { report(pass(exporter)) })
    process.send_after(tick, period_ms, Nil)
    actor.continue(tick)
  })
  |> actor.start
}

/// Sends the traces of the turns that wait until none is left or the receiver
/// is away. No connection of the database is held while a trace is sent.
pub fn pass(exporter: Exporter) -> Pass {
  let #(turns, end) = send_next(exporter, [])
  Pass(turns: list.reverse(turns), end:)
}

fn send_next(
  exporter: Exporter,
  done: List(#(String, Fate)),
) -> #(List(#(String, Fate)), End) {
  case audit.take_ended_turn(exporter.database) {
    Ok(None) -> #(done, NothingWaits)
    Error(storage.Unavailable) -> #(done, DatabaseAway)
    Error(storage.Constraint(name:)) -> #(done, NotRead(name))
    Error(storage.Defect(detail:)) -> #(done, NotRead(detail))
    Ok(Some(turn_id)) ->
      case export(exporter, turn_id) {
        Ok(fate) -> {
          let done = [#(turn_id, fate), ..done]
          case fate {
            NotTaken(_) -> #(done, ReceiverAway)
            Sent
            | GivenUp(_)
            | GivenUpAfterPartialRejection
            | WaitsForPrice
            | Broken
            | Unreadable -> send_next(exporter, done)
          }
        }
        // The turn comes back after its lease.
        Error(DatabaseUnavailable) -> #(done, DatabaseAway)
      }
  }
}

/// Why nobody knows what became of a turn.
type Unreached {
  DatabaseUnavailable
}

fn export(exporter: Exporter, turn_id: String) -> Result(Fate, Unreached) {
  case read(exporter.database, turn_id) {
    Error(Away) -> Error(DatabaseUnavailable)
    Error(Defect(what:)) -> {
      wisp.log_error("trace of turn " <> turn_id <> " not read: " <> what)
      Ok(Unreadable)
    }
    Error(NoTrace(problem:)) -> {
      let problem = string.inspect(problem)
      wisp.log_error("trace of turn " <> turn_id <> " not built: " <> problem)
      mark(exporter.database, turn_id, Broken)
    }
    Ok(trace) ->
      case waits_for_price(trace, exporter.now()) {
        True -> Ok(WaitsForPrice)
        False ->
          otlp.body(trace, exporter.texts)
          |> exporter.post
          |> settle(exporter.database, turn_id, _)
      }
  }
}

fn waits_for_price(turn: Trace, now: Timestamp) -> Bool {
  let until = timestamp.add(turn.ended, duration.seconds(price_seconds))
  trace.has_unknown_price(turn) && timestamp.compare(now, until) == order.Lt
}

fn settle(
  database: pog.Connection,
  turn_id: String,
  sent: Result(Nil, collector.SendFailure),
) -> Result(Fate, Unreached) {
  case sent {
    Ok(Nil) -> mark(database, turn_id, Sent)
    Error(collector.NoAnswer as failure)
    | Error(collector.InvalidAcknowledgement as failure) ->
      Ok(NotTaken(failure))
    Error(collector.PartialRejection) -> {
      wisp.log_error(
        "trace of turn "
        <> turn_id
        <> " given up: the receiver rejected part of the trace",
      )
      mark(database, turn_id, GivenUpAfterPartialRejection)
    }
    // Only these are about the trace itself. Any other, such as 401 or 404, is
    // about the receiver or its address, and somebody may put that right.
    Error(collector.Refused(status:)) if status == 400 || status == 413 -> {
      wisp.log_error(
        "trace of turn "
        <> turn_id
        <> " given up: the receiver answered "
        <> int.to_string(status),
      )
      mark(database, turn_id, GivenUp(status))
    }
    Error(collector.Refused(status:)) -> Ok(NotTaken(collector.Refused(status)))
  }
}

/// The turn is done with. A trace that was sent and not marked is sent again
/// with the same ids.
fn mark(
  database: pog.Connection,
  turn_id: String,
  fate: Fate,
) -> Result(Fate, Unreached) {
  case audit.mark_exported(database, turn_id) {
    Ok(Nil) -> Ok(fate)
    Error(storage.Unavailable) -> Error(DatabaseUnavailable)
    Error(storage.Constraint(_)) | Error(storage.Defect(_)) -> {
      wisp.log_error("trace of turn " <> turn_id <> " not marked as exported")
      Ok(fate)
    }
  }
}

/// `what` never holds a text of the turn.
type NotBuilt {
  Away
  Defect(what: String)
  NoTrace(problem: trace.Problem)
}

fn read(database: pog.Connection, turn_id: String) -> Result(Trace, NotBuilt) {
  use journal <- result.try(stored(audit.events(database, turn_id), "journal"))
  use late <- result.try(stored(
    audit.late_events(database, turn_id),
    "late money",
  ))
  use times <- result.try(stored(
    history.event_times(database, turn_id),
    "times",
  ))
  use recorded <- result.try(
    history.read_history(history.postgres(database), turn_id:)
    |> result.map_error(fn(refusal) {
      case refusal {
        history.TryAgain -> Away
        history.InvalidTurnId
        | history.InvalidRequestKey
        | history.InvalidToolCall
        | history.EmptySummary
        | history.InvalidNumber
        | history.EventTooLarge(_)
        | history.EmptyText
        | history.NullCharacter
        | history.RequestKeyReused
        | history.CallsOpen
        | history.UnknownCall
        | history.CallStartedBefore
        | history.CallNotStarted
        | history.UnsafeCut
        | history.UnknownResult
        | history.Failed(_) -> Defect("history")
      }
    }),
  )
  trace.build(turn_id, journal, late, recorded, times)
  |> result.map_error(NoTrace)
}

fn stored(
  read: Result(a, storage.Failure),
  what: String,
) -> Result(a, NotBuilt) {
  use failure <- result.map_error(read)
  case failure {
    storage.Unavailable -> Away
    storage.Constraint(_) | storage.Defect(_) -> Defect(what)
  }
}

fn report(pass: Pass) -> Nil {
  case pass.end {
    NothingWaits -> Nil
    ReceiverAway ->
      wisp.log_warning(
        "traces not sent: " <> reason(pass.turns) <> ", they are tried again",
      )
    DatabaseAway ->
      wisp.log_warning("traces not sent: the database is unavailable")
    NotRead(detail:) -> wisp.log_error("traces not sent: " <> detail)
  }
}

fn reason(turns: List(#(String, Fate))) -> String {
  case list.last(turns) {
    Ok(#(_, NotTaken(collector.Refused(status:)))) ->
      "the receiver answered " <> int.to_string(status)
    Ok(#(_, NotTaken(collector.InvalidAcknowledgement))) ->
      "the receiver did not acknowledge the trace"
    Ok(#(_, NotTaken(collector.NoAnswer)))
    | Ok(#(_, NotTaken(collector.PartialRejection)))
    | Ok(#(_, Sent))
    | Ok(#(_, GivenUp(_)))
    | Ok(#(_, GivenUpAfterPartialRejection))
    | Ok(#(_, WaitsForPrice))
    | Ok(#(_, Broken))
    | Ok(#(_, Unreadable))
    | Error(Nil) -> "the receiver does not answer"
  }
}
