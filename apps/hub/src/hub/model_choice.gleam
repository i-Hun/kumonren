//// Only a stored choice can select provider settings. Resolve it afresh on
//// each hub: a token can outlive a change of the catalogue.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context, Context}
import hub/model_setting
import hub/purpose
import hub/reply
import hub/split_guard
import hub/stored_model
import identity
import models
import sessions
import storage
import task_models
import usage
import wisp.{type Response}

/// A card is bound to a particular turn, not to every message in its
/// conversation. A missing choice on an old attempt must never fall through.
fn selected(
  context: Context,
  session_id: String,
  turn_id: String,
) -> Result(Option(Context), sessions.Refusal) {
  case task_models.for_turn(context.database, turn_id) {
    Error(reason) -> Error(purpose.refused(reason))
    Ok(None) -> {
      use stored <- result.map(stored_model.read(context.database, session_id))
      option.then(stored, scoped(context, _))
    }
    Ok(Some(frozen)) -> {
      // The operator's spare is only for an ordinary conversation. Narrow
      // the catalogue after resolving all settings of the selected route.
      case option.then(frozen, scoped(context, _)) {
        None -> Ok(None)
        Some(route) ->
          card(
            context,
            session_id,
            turn_id,
            Context(..route, additional_models: []),
          )
      }
    }
  }
}

/// Changing an executor's route cannot enlarge the lead's remaining budget.
fn card(
  context: Context,
  session: String,
  turn: String,
  route: Context,
) -> Result(Option(Context), sessions.Refusal) {
  use part <- result.try(
    split_guard.read_part(context, session, turn)
    |> result.map_error(purpose.failure),
  )
  case part {
    None -> Ok(Some(route))
    Some(split) -> {
      use name <- result.try(split_guard.lead_model(context, split))
      use <- bool.guard(name == Some(route.model), Ok(Some(route)))
      let payer = option.then(name, scoped(context, _))
      Ok(option.map(payer, split_guard.budget(route, _)))
    }
  }
}

/// A pending turn needs a proven choice, including after an upgrade. The engine
/// repeats a claim for ever, so only a lost database is worth that: a turn whose
/// choice is a defect goes to the log and to `unavailable`.
pub fn at_claim(
  context: Context,
  session_id: String,
  turn_id: String,
  unavailable: fn(String) -> Response,
  next: fn(Context) -> Response,
) -> Response {
  case selected(context, session_id, turn_id) {
    Error(refusal) -> {
      // It has logged a defect, the only refusal with this status.
      let refused = reply.refuse(refusal)
      case refused.status {
        500 -> unavailable("model_no_answer")
        _ -> refused
      }
    }
    Ok(None) -> unavailable("model_unavailable")
    Ok(Some(route)) -> next(route)
  }
}

/// The signed grant must still agree with the stored choice. No engine input
/// participates in the lookup, including for summaries and image uploads.
pub fn require(
  context: Context,
  grant: identity.Grant,
  next: fn(Context) -> Response,
) -> Response {
  case selected(context, grant.session_id, grant.turn_id) {
    Error(refusal) -> reply.refuse(refusal)
    Ok(Some(route)) if route.model == grant.model -> next(route)
    Ok(None) -> fail(context, grant)
    Ok(Some(_)) -> reply.problem("model_not_allowed", 403)
  }
}

/// Only a configured spare needs a reservation lookup before replay.
pub fn spare(
  context: Context,
  id: String,
  owner: String,
  billed: String,
) -> Result(Option(models.Spare), models.Refusal) {
  // A split executor's receipts belong to its lead, not to its own turn.
  use <- bool.guard(owner != billed, Ok(None))
  case model_setting.spare_for(context.additional_models, context.model) {
    None -> Ok(None)
    Some(model) -> {
      use reserved <- result.map(
        usage.has_reservation(context.database, models.spare_id(id))
        |> result.map_error(unread),
      )
      Some(models.spare(
        model.route,
        model.provider,
        model.retry,
        model.input_tokens,
        model.turn_limit_micro,
        model.turn_request_limit,
        reserved,
      ))
    }
  }
}

/// What a request is refused with when the choice of its model was not read. A
/// defect is logged and ends the request; only a lost database is asked again.
pub fn unread(failure: storage.Failure) -> models.Refusal {
  case failure {
    storage.Unavailable -> models.MeterUnavailable
    storage.Constraint(detail) | storage.Defect(detail) ->
      models.MeterRefused("model choice: " <> detail)
  }
}

fn fail(context: Context, grant: identity.Grant) -> Response {
  case
    sessions.fail_turn(
      context.turns,
      turn_id: grant.turn_id,
      claim_number: grant.claim_number,
      code: "model_unavailable",
    )
  {
    Ok(_) -> reply.refuse(sessions.ModelUnavailable)
    Error(refusal) -> reply.refuse(refusal)
  }
}

pub fn scoped(context: Context, name: String) -> Option(Context) {
  case name == context.model {
    True -> Some(context)
    False -> {
      use model <- option.map(
        list.find(context.additional_models, fn(model) { model.model == name })
        |> option.from_result,
      )
      Context(
        ..context,
        model: name,
        model_profile: model.model_profile,
        route: model.route,
        answer_route: model.route,
        provider: option.map(context.provider, fn(_) { model.provider }),
        input_tokens: model.input_tokens,
        retry: model.retry,
        quota: model.quota,
        turn_limit_micro: model.turn_limit_micro,
        turn_request_limit: model.turn_request_limit,
      )
    }
  }
}

/// A backup keeps the limits of the request and, for an executor, the meter of
/// the lead. Its own answer is what the turn sets aside.
pub fn backup(
  context: Context,
  catalogue: Context,
  name: String,
) -> Option(Context) {
  use <- bool.guard(name == context.model, Some(context))
  use found <- option.map(scoped(catalogue, name))
  Context(
    ..split_guard.budget(found, context),
    answer_route: found.answer_route,
  )
}
