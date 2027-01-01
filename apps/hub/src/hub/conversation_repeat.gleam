//// The completion phase of the ordinary trigger scheduler. Only the stored
//// receipt can close a tick, and only its terminal result can schedule another.

import gleam/bit_array
import gleam/crypto
import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/loop_judge
import hub/loop_meter
import session_erasure
import session_message
import session_queue
import sessions
import storage
import trigger_loops.{type Tick}
import turn_sessions
import wisp

/// Checks the answered ticks one after another.
pub fn pass(context: Context, now: Int) -> Nil {
  list.each(answered(context), check(context, _, now))
}

/// The ticks that need a check now. Many turns work or wait for a person, and
/// one query for all of them says which do.
pub fn answered(context: Context) -> List(Tick) {
  let database = context.database
  let found = {
    use ticks <- result.try(trigger_loops.pending(database))
    use openings <- result.map(session_queue.opening_states(
      database,
      list.map(ticks, receipt),
    ))
    list.filter(ticks, fn(tick) {
      case dict.get(openings, receipt(tick)) {
        Ok(opening) ->
          !list.contains(
            ["queued", "running", "waiting", "stopping"],
            opening.state,
          )
        Error(Nil) -> True
      }
    })
  }
  case found {
    Ok(ticks) -> ticks
    Error(failure) -> {
      unavailable(failure)
      []
    }
  }
}

fn receipt(tick: Tick) -> #(String, Int) {
  #(tick.session_id, tick.sequence)
}

/// Ends the tick, or the whole loop, when its turn has ended. It may wait for
/// the model that judges the stop condition.
pub fn check(context: Context, tick: Tick, now: Int) -> Nil {
  let stop = fn(reason) {
    report(trigger_loops.resolve(
      context.database,
      tick,
      trigger_loops.Ended(reason),
      now:,
    ))
  }
  let read =
    session_message.read(
      context.database,
      session_id: tick.session_id,
      sequence: tick.sequence,
    )
  case read {
    Error(refusal) ->
      case refusal == sessions.TryAgain {
        True -> Nil
        False -> {
          wisp.log_warning("loop receipt not read: " <> string.inspect(refusal))
          stop("receipt_unreadable")
        }
      }
    // A message goes only with its conversation.
    Ok(None) -> stop("conversation_gone")
    Ok(Some(entry)) ->
      case
        entry.undone || entry.correction == Some(sessions.Cancelled),
        entry.turn
      {
        True, _ -> stop("message_cancelled")
        False, None -> Nil
        False, Some(turn) ->
          case turn.state {
            sessions.Running | sessions.Waiting | sessions.Stopping -> Nil
            sessions.Stopped -> stop("tick_stopped")
            sessions.Failed(_) if tick.spend_blocked -> stop("spend_limit")
            sessions.Failed(_) -> stop("tick_failed")
            sessions.Done(answer, _) ->
              complete(context, tick, turn.turn_id, answer, now)
          }
      }
  }
}

fn complete(
  context: Context,
  tick: Tick,
  turn_id: String,
  answer: String,
  now: Int,
) -> Nil {
  let end = fn(outcome, at) { finish(context, tick, turn_id, outcome, at) }
  let stop = fn(reason) { end(trigger_loops.Ended(reason), now) }
  let again = fn(clock) {
    case
      loop_meter.exhausted(context.database, tick.trigger_id, tick.spend_micro)
    {
      Error(failure) -> unavailable(failure)
      Ok(True) -> stop("spend_limit")
      Ok(False) ->
        end(
          trigger_loops.Answered(
            crypto.hash(crypto.Sha256, <<answer:utf8>>)
            |> bit_array.base16_encode,
          ),
          clock(),
        )
    }
  }
  case tick.terminal_reason, tick.stop_condition {
    Some(reason), _ -> stop(reason)
    None, None if tick.spend_blocked -> stop("spend_limit")
    None, None -> again(fn() { now })
    None, Some(condition) -> {
      // Only new reservations are subject to admission. A held or paid
      // judgement still has to recover its stable request and result.
      let go_on = fn() {
        trigger_loops.can_judge(context.database, tick) == Ok(True)
      }
      case
        loop_judge.ask(
          context,
          tick.session_id,
          turn_id,
          condition,
          answer,
          go_on,
        )
      {
        loop_judge.Pending -> Nil
        loop_judge.Failed("loop_inactive") ->
          case
            turn_sessions.opening_kept(
              context.database,
              tick.session_id,
              turn_id,
            )
          {
            Ok(False) -> stop("message_cancelled")
            Ok(True) -> Nil
            Error(failure) -> unavailable(failure)
          }
        loop_judge.Stop -> stop("condition_met")
        loop_judge.Continue -> again(fn() { int.max(now, context.clock.now()) })
        loop_judge.Failed(code) -> stop(code)
      }
    }
  }
}

fn finish(
  context: Context,
  tick: Tick,
  turn_id: String,
  outcome: trigger_loops.ResultOfTick,
  now: Int,
) -> Nil {
  let stored = {
    // Rewind, intake and erasure all lock the session before touching the turn
    // or schedule. Never hold that lock across a model call.
    use tx <- storage.transaction(context.database, fn(failure) { failure })
    use Nil <- result.try(session_erasure.lock(tx, [tick.session_id]))
    use kept <- result.try(turn_sessions.opening_kept(
      tx,
      tick.session_id,
      turn_id,
    ))
    let outcome = case kept {
      True -> outcome
      False -> trigger_loops.Ended("message_cancelled")
    }
    trigger_loops.resolve(tx, tick, outcome, now:)
  }
  report(stored)
}

fn report(stored: Result(Nil, storage.Failure)) -> Nil {
  case stored {
    Ok(Nil) -> Nil
    Error(failure) -> unavailable(failure)
  }
}

fn unavailable(failure: storage.Failure) -> Nil {
  wisp.log_warning("conversation loop: " <> string.inspect(failure))
}
