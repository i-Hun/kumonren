//// What the engine is told when a model request is refused.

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
      model_record.refused(context.db, grant, "model_not_allowed")
      reply.problem("model_not_allowed", 403)
    }
    models.InvalidInput -> reply.problem("invalid_input", 422)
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
