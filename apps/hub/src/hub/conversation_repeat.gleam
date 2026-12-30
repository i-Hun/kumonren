//// The completion phase of the ordinary trigger scheduler. Only the stored
//// receipt can close a tick, and only its terminal result can schedule another.

import gleam/bit_array
import gleam/crypto
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/context.{type Context}
import hub/loop_judge
import hub/loop_meter
import sessions
import storage
import trigger_loops.{type Tick}
import wisp

pub fn pass(context: Context, now: Int) -> Nil {
  case trigger_loops.pending(context.database) {
    Error(failure) -> unavailable(failure)
    Ok(ticks) -> list.each(ticks, observe(context, _, now))
  }
}

fn observe(context: Context, tick: Tick, now: Int) -> Nil {
  let end = fn(outcome) {
    case trigger_loops.resolve(context.database, tick, outcome, now:) {
      Ok(Nil) -> Nil
      Error(failure) -> unavailable(failure)
    }
  }
  let stop = fn(reason) { end(trigger_loops.Ended(reason)) }
  case sessions.read_session(context.turns, session_id: tick.session_id) {
    Error(refusal) ->
      case refusal == sessions.UnknownSession, refusal == sessions.TryAgain {
        True, _ -> stop("conversation_gone")
        False, True -> Nil
        False, False -> {
          wisp.log_warning("loop receipt not read: " <> string.inspect(refusal))
          stop("receipt_unreadable")
        }
      }
    Ok(entries) ->
      case list.find(entries, fn(entry) { entry.sequence == tick.sequence }) {
        Error(Nil) -> stop("message_gone")
        Ok(entry) ->
          case entry.correction == Some(sessions.Cancelled), entry.turn {
            True, _ -> stop("message_cancelled")
            False, None -> Nil
            False, Some(turn) ->
              case turn.state {
                sessions.Running | sessions.Waiting | sessions.Stopping -> Nil
                sessions.Stopped -> stop("tick_stopped")
                sessions.Failed(_) if tick.spend_blocked -> stop("spend_limit")
                sessions.Failed(_) -> stop("tick_failed")
                sessions.Done(answer, _) ->
                  case tick.terminal_reason, tick.spend_blocked {
                    Some(reason), _ -> stop(reason)
                    None, True -> stop("spend_limit")
                    None, False ->
                      complete(context, tick, turn.turn_id, answer, end)
                  }
              }
          }
      }
  }
}

fn complete(
  context: Context,
  tick: Tick,
  turn_id: String,
  answer: String,
  end: fn(trigger_loops.ResultOfTick) -> Nil,
) -> Nil {
  let exhausted = fn() {
    loop_meter.exhausted(context.database, tick.trigger_id, tick.spend_micro)
  }
  let again = fn() {
    end(trigger_loops.Answered(
      crypto.hash(crypto.Sha256, <<answer:utf8>>) |> bit_array.base16_encode,
    ))
  }
  case tick.stop_condition, exhausted() {
    _, Error(failure) -> unavailable(failure)
    _, Ok(True) -> end(trigger_loops.Ended("spend_limit"))
    None, Ok(False) -> again()
    Some(condition), Ok(False) -> {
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
        loop_judge.Pending | loop_judge.Failed("loop_inactive") -> Nil
        loop_judge.Stop -> end(trigger_loops.Ended("condition_met"))
        loop_judge.Continue ->
          case exhausted() {
            Error(failure) -> unavailable(failure)
            Ok(True) -> end(trigger_loops.Ended("spend_limit"))
            Ok(False) -> again()
          }
        loop_judge.Failed(code) -> end(trigger_loops.Ended(code))
      }
    }
  }
}

fn unavailable(failure: storage.Failure) -> Nil {
  wisp.log_warning("conversation loop: " <> string.inspect(failure))
}
