//// What the engine is told when a model request is refused.
////
//// `try_again` is a promise: the engine repeats the request with the same key
//// and body, and that pays nothing twice. It holds because of when it is said:
////
//// - `ImagesUnavailable` and the first `AnswersUnavailable` come before the
////   reservation, `MeterUnavailable` comes from `reserve`, `mark_sent` or the
////   age of a send. All of them end an attempt before its own send.
//// - If the reservation or its mark was stored and only the reply was lost, the
////   repeat finds it under the same key: a stored reservation is used again, and
////   a request that is marked sent gets `already_requested` until its send would
////   be too old to be on its way. One that the provider refused without a bill is
////   passed over at once, and the turn has one request less.
//// - An attempt before may have been sent. The hub goes on to the next attempt
////   only after a refusal that made no answer (`models/complete/retry`), or when
////   that send is too old. A repeat meets the same
////   marks and waits for the same age.
//// - A failure after the answer came is no refusal: the answer is saved before
////   anything else, and a repeat reads it. If it could not be saved, see
////   `after_answer`.

import gleam/list
import gleam/string
import hub/context.{type Context}
import hub/model_record
import hub/observe
import hub/reply
import identity
import models
import wisp.{type Response}

/// The code tells the engine whether to go on. Only after `try_again` the same
/// request may be sent again.
pub fn response(
  context: Context,
  grant: identity.Grant,
  refusal: models.Refusal,
) -> Response {
  case refusal {
    models.AdmissionDenied(code) -> reply.problem(code, 409)
    // The hub's route changed while the turn kept its token.
    models.RouteNotAllowed -> {
      model_record.refused(context.database, grant, "model_not_allowed")
      reply.problem("model_not_allowed", 403)
    }
    models.InvalidInput -> reply.problem("invalid_input", 422)
    models.ContextRefused -> reply.problem("context_overflow", 409)
    models.ImagesNotAllowed -> reply.problem("images_not_allowed", 409)
    models.UnknownImage -> reply.problem("unknown_image", 409)
    models.ImagesUnavailable(detail:) -> {
      wisp.log_error("images not read: " <> detail)
      reply.problem("try_again", 503)
    }
    models.BudgetExhausted -> reply.problem("budget_exhausted", 409)
    models.PersonLimitReached -> reply.problem("person_limit_reached", 409)
    models.TeamLimitReached -> reply.problem("team_limit_reached", 409)
    models.KeyLimitReached -> reply.problem("key_limit_reached", 409)
    models.TurnLimitReached -> reply.problem("turn_limit_reached", 409)
    models.TurnRequestsExhausted ->
      reply.problem("turn_request_limit_reached", 409)
    models.RequestIdReused -> reply.problem("idempotency_key_reused", 409)
    models.AlreadyRequested -> reply.problem("already_requested", 409)
    models.AlreadyReleased -> reply.problem("already_released", 409)
    models.MeterUnavailable -> reply.problem("try_again", 503)
    models.MeterRefused(detail:) -> reply.defect("meter: " <> detail)
    models.AnswersUnavailable(detail:) -> {
      wisp.log_error("saved answers not read: " <> detail)
      reply.problem("try_again", 503)
    }
    models.OutcomeUnknown(code:, retries:) -> {
      context.model_failed(observe.OutcomeUnknown, 1)
      context.model_failed(observe.Repeated, list.length(retries))
      let repeated = case retries {
        [] -> ""
        _ -> "; repeated after: " <> string.join(retries, ", ")
      }
      wisp.log_warning("provider interrupted: " <> code <> repeated)
      reply.problem("outcome_unknown", 502)
    }
  }
}

/// Whether a repeat of the request meets the same refusal. A lost claim and
/// Stop end the turn, not the request.
pub fn is_final(refusal: models.Refusal) -> Bool {
  case refusal {
    models.AdmissionDenied(_)
    | models.AlreadyRequested
    | models.ImagesUnavailable(..)
    | models.MeterUnavailable
    | models.AnswersUnavailable(..) -> False
    models.RouteNotAllowed
    | models.InvalidInput
    | models.ContextRefused
    | models.ImagesNotAllowed
    | models.UnknownImage
    | models.BudgetExhausted
    | models.PersonLimitReached
    | models.TeamLimitReached
    | models.KeyLimitReached
    | models.TurnLimitReached
    | models.TurnRequestsExhausted
    | models.RequestIdReused
    | models.AlreadyReleased
    | models.MeterRefused(..)
    | models.OutcomeUnknown(..) -> True
  }
}

/// The reply to a paid answer. When the answer was not saved, a later step that
/// failed must not ask for a repeat: the hub would take the request for
/// abandoned after a while and pay again.
pub fn after_answer(response: Response, saved saved: Bool) -> Response {
  case saved, response.status {
    False, 503 -> reply.problem("outcome_unknown", 502)
    _, _ -> response
  }
}
