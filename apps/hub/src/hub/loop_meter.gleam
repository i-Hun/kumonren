//// A loop uses the same reservations and charges as every other model caller.
//// The scheduler's trigger lock orders new reservations across its ticks.

import gleam/bool
import gleam/list
import gleam/option.{None}
import gleam/result
import hub/claimed_meter
import model_admission
import models
import pog
import session_erasure
import storage
import trigger_loop_budget
import turn_sessions
import usage
import usage_loop
import wisp

pub const spend_limit = "loop_spend_limit"

pub fn judge_turn_id(turn_id: String) -> String {
  "loop-judge-" <> turn_id
}

/// For the bounded judge, which is billed separately but belongs to its tick.
pub fn judge(
  database: pog.Connection,
  session_id: String,
  turn_id: String,
) -> models.Meter {
  model_admission.guarded_meter(
    database,
    judge_active(_, session_id, turn_id),
    claimed_meter.payers(_, session_id),
    None,
    fn(_) { Ok(Nil) },
    fn(_) { Nil },
    fn(reason) {
      wisp.log_warning(
        "hold of " <> judge_turn_id(turn_id) <> " not returned: " <> reason,
      )
    },
    fn(transaction, request) { check(transaction, turn_id, turn_id, request) },
  )
}

fn judge_active(
  transaction: pog.Connection,
  session_id: String,
  turn_id: String,
) -> Result(Nil, models.MeterError) {
  use Nil <- result.try(
    session_erasure.lock(transaction, [session_id]) |> result.map_error(failed),
  )
  use kept <- result.try(
    turn_sessions.opening_kept(transaction, session_id, turn_id)
    |> result.map_error(failed),
  )
  use <- bool.guard(!kept, Error(models.admission_denied("loop_inactive")))
  use budgets <- result.try(lock(transaction, [turn_id]))
  case budgets {
    [budget] if budget.active -> Ok(Nil)
    _ -> Error(models.admission_denied("loop_inactive"))
  }
}

/// Source and billed turn can differ for work delegated from a tick. An
/// automatic approval or a judge supplies its real parent, not its synthetic
/// billing identifier. Neither a later turn nor another schedule participates.
pub fn check(
  transaction: pog.Connection,
  turn_id: String,
  billed: String,
  request: model_admission.Reservation,
) -> Result(model_admission.Decision, models.MeterError) {
  let turns = case billed == turn_id {
    True -> [turn_id]
    False -> [turn_id, billed]
  }
  use budgets <- result.try(lock(transaction, turns))
  use <- bool.guard(budgets == [], Ok(model_admission.allow([])))
  // A replay cannot buy anything: the regular reservation checks that the
  // request still matches its stored identity and price, and allows no new hold.
  use reserved <- result.try(
    usage.has_reservation(transaction, request.request_id)
    |> result.map_error(failed),
  )
  use <- bool.guard(reserved, Ok(model_admission.allow([])))
  use denied <- result.try(
    list.try_fold(budgets, False, fn(denied, budget) {
      use <- bool.guard(budget.blocked, Ok(True))
      use used <- result.try(usage_loop.used(transaction, budget.trigger_id))
      case request.maximum_micro <= budget.spend_micro - used {
        True -> Ok(denied)
        False ->
          trigger_loop_budget.block(transaction, budget)
          |> result.replace(True)
      }
    })
    |> result.map_error(failed),
  )
  case denied {
    True -> Ok(model_admission.deny(spend_limit))
    False ->
      Ok(
        model_admission.allow(
          list.map(budgets, fn(budget) { usage_loop.account(budget.trigger_id) }),
        ),
      )
  }
}

fn lock(
  transaction: pog.Connection,
  turn_ids: List(String),
) -> Result(List(trigger_loop_budget.Budget), models.MeterError) {
  turn_sessions.automated_openings(transaction, turn_ids)
  |> result.try(trigger_loop_budget.lock(transaction, _))
  |> result.map_error(failed)
}

/// A successful tick can consume the full ceiling without ever being refused.
pub fn exhausted(
  database: pog.Connection,
  trigger_id: String,
  ceiling_micro: Int,
) -> Result(Bool, storage.Failure) {
  use used <- result.map(usage_loop.used(database, trigger_id))
  used >= ceiling_micro
}

fn failed(failure: storage.Failure) -> models.MeterError {
  case failure {
    storage.Unavailable -> models.meter_unavailable
    storage.Constraint(name) -> models.meter_refused("constraint " <> name)
    storage.Defect(detail) -> models.meter_refused(detail)
  }
}
