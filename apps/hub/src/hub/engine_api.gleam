//// Routes of the engine. The engine is not trusted: it claims a turn with its
//// key, and every later request carries the token of that turn.
////
//// No transaction is open here: each call of a module ends its own before it
//// returns, so none spans the call of the provider.

import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/answer
import hub/context.{type Context} as hub
import hub/reply
import hub/turn_access.{
  require_claim, require_key, require_running, require_turn, still_holds,
}
import identity
import mcp_hub
import models
import sessions
import wisp.{type Request, type Response}

const agent = "compare_reports"

/// Gives the oldest turn that no engine holds, or 204. A repeat with the same
/// key gets the same turn and a new token.
pub fn claim(request: Request, context: Context) -> Response {
  use key <- require_key(request)
  let claim =
    sessions.claim_turn(
      context.turns,
      claim_key: key,
      lease_seconds: context.claim_seconds,
    )
  case claim {
    Error(refusal) -> reply.refuse(refusal)
    Ok(sessions.NothingToClaim) -> wisp.response(204)
    Ok(sessions.Claimed(turn_id:, session_id:, question:, claim_number:)) ->
      grant(context, turn_id, session_id, claim_number, question)
  }
}

fn grant(
  context: Context,
  turn_id: String,
  session_id: String,
  claim_number: Int,
  question: String,
) -> Response {
  let tools = [mcp_hub.read_tool]
  let grant =
    identity.Grant(
      turn_id:,
      session_id:,
      claim_number:,
      agent:,
      model: context.model,
      tools:,
    )
  case
    identity.issue_turn_token(
      context.turn_key,
      context.clock,
      grant:,
      lifetime_seconds: context.turn_seconds,
    )
  {
    Error(refusal) -> reply.defect("turn token: " <> string.inspect(refusal))
    Ok(token) ->
      reply.ok(
        [
          #("turn_id", json.string(turn_id)),
          #("question", json.string(question)),
          #("model", json.string(context.model)),
          #("tools", json.array(tools, json.string)),
          #("reports", json.array(context.reports, json.string)),
          #("token", json.string(token)),
          #("claim_seconds", json.int(context.claim_seconds)),
        ],
        200,
      )
  }
}

/// One paid model request. `input` is the JSON text of `messages` and `tools`,
/// `output` the one of `content` and `tool_calls`.
pub fn model_call(
  request: Request,
  context: Context,
  turn_id: String,
) -> Response {
  use _ <- require_turn(request, context, turn_id)
  use key <- require_key(request)
  use body <- wisp.require_json(request)
  use grant <- require_running(request, context, turn_id)
  let decoder = {
    use model <- decode.field("model", decode.string)
    use input <- decode.field("input", decode.string)
    decode.success(#(model, input))
  }
  case decode.run(body, decoder) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(model, input)) -> {
      use <- bool.lazy_guard(!identity.allows_model(grant, model), fn() {
        reply.problem("model_not_allowed", 403)
      })
      case context.provider {
        None -> reply.problem("provider_not_configured", 503)
        Some(provider) ->
          send(context, provider, grant, turn_id <> "/" <> key, input)
      }
    }
  }
}

fn send(
  context: Context,
  provider: models.Provider,
  grant: identity.Grant,
  request_id: String,
  input: String,
) -> Response {
  let completion =
    models.complete(
      context.meter,
      context.answers,
      provider,
      context.retry,
      context.timer,
      context.route,
      request_id:,
      turn_id: grant.turn_id,
      account: hub.account,
      period: hub.period,
      route: grant.model,
      input:,
      turn_limit_micro: context.turn_limit_micro,
      turn_request_limit: context.turn_request_limit,
      go_on: fn() { still_holds(context, grant) },
    )
  case completion {
    Error(refusal) -> refused_call(refusal)
    // Another model than the allowed one answered: the turn fails (ADR-0030).
    Ok(models.Completion(model:, ..)) if model != grant.model ->
      case
        sessions.fail_turn(
          context.turns,
          turn_id: grant.turn_id,
          claim_number: grant.claim_number,
          code: "model_mismatch",
        )
      {
        Ok(_) -> reply.problem("model_mismatch", 502)
        Error(refusal) -> reply.refuse(refusal)
      }
    Ok(models.Completion(output:, billing:, save_failure:, retries:, ..)) -> {
      case save_failure {
        None -> Nil
        Some(error) ->
          wisp.log_error("answer not saved: " <> answer_error(error))
      }
      case retries {
        [] -> Nil
        _ ->
          wisp.log_warning(
            "model request repeated after: " <> string.join(retries, ", "),
          )
      }
      reply.ok([#("output", json.string(output)), billed(billing)], 200)
    }
  }
}

fn answer_error(error: models.AnswerError) -> String {
  case error {
    models.AnswerUnavailable -> "AnswerUnavailable"
    models.AnswerFailed(detail:) -> "AnswerFailed: " <> detail
  }
}

fn billed(billing: models.Billing) -> #(String, json.Json) {
  case billing {
    models.Charged(cost_micro:) -> #("charged_micro", json.int(cost_micro))
    models.Held(maximum_micro:, reason:) -> {
      case reason {
        models.NoUsage -> wisp.log_warning("model call without token counts")
        models.NotRecorded(detail:) ->
          wisp.log_error("settlement not recorded: " <> detail)
      }
      #("held_micro", json.int(maximum_micro))
    }
  }
}

fn refused_call(refusal: models.Refusal) -> Response {
  case refusal {
    models.RouteNotAllowed -> reply.problem("model_not_allowed", 403)
    models.InvalidInput -> reply.problem("invalid_input", 422)
    models.BudgetExhausted -> reply.problem("budget_exhausted", 409)
    models.TurnLimitReached -> reply.problem("turn_limit_reached", 409)
    models.TurnRequestsExhausted ->
      reply.problem("turn_request_limit_reached", 409)
    models.RequestIdReused -> reply.problem("idempotency_key_reused", 409)
    models.AlreadyRequested -> reply.problem("already_requested", 409)
    models.AlreadyReleased -> reply.problem("already_released", 409)
    models.MeterUnavailable -> reply.problem("try_again", 503)
    models.MeterRefused(detail:) -> reply.defect("meter: " <> detail)
    models.AnswersUnavailable -> reply.problem("try_again", 503)
    models.OutcomeUnknown(code:, retries:) -> {
      let repeated = case retries {
        [] -> ""
        _ -> "; repeated after: " <> string.join(retries, ", ")
      }
      wisp.log_warning("provider interrupted: " <> code <> repeated)
      reply.problem("outcome_unknown", 502)
    }
  }
}

/// A repeat reads the same immutable document and records nothing new.
pub fn tool_call(
  request: Request,
  context: Context,
  turn_id: String,
) -> Response {
  use _ <- require_turn(request, context, turn_id)
  use _ <- require_key(request)
  use body <- wisp.require_json(request)
  use grant <- require_running(request, context, turn_id)
  let decoder = {
    use tool <- decode.field("tool", decode.string)
    use document <- decode.field("document", decode.string)
    decode.success(#(tool, document))
  }
  case decode.run(body, decoder) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(tool, document)) ->
      case
        mcp_hub.read_document(
          context.documents,
          turn_id:,
          granted_tools: grant.tools,
          tool:,
          document:,
        )
      {
        Error(refusal) -> refused_document(refusal)
        Ok(mcp_hub.Document(name:, sha256:, content:)) ->
          reply.ok(
            [
              #("document", json.string(name)),
              #("sha256", json.string(sha256)),
              #("content", json.string(content)),
            ],
            200,
          )
      }
  }
}

/// Keeps the turn with its engine for another lease.
pub fn renew(request: Request, context: Context, turn_id: String) -> Response {
  use grant <- require_turn(request, context, turn_id)
  use _ <- require_key(request)
  use <- require_claim(context, grant)
  reply.ok([#("state", json.string("running"))], 200)
}

/// Stores the answer after the hub checked every citation of it. `sessions`
/// decides whether a repeat is the same answer.
pub fn finish(request: Request, context: Context, turn_id: String) -> Response {
  use grant <- require_turn(request, context, turn_id)
  use _ <- require_key(request)
  use body <- wisp.require_json(request)
  let decoder = {
    use text <- decode.field("answer", decode.string)
    use private_draft <- decode.field("private_draft", decode.string)
    decode.success(#(text, private_draft))
  }
  case decode.run(body, decoder) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(sent, private_draft)) ->
      case checked(sent) {
        Error(Nil) -> reply.problem("invalid_answer", 422)
        Ok(#(text, citations)) ->
          case
            mcp_hub.verify_citations(context.documents, turn_id:, citations:)
          {
            Error(refusal) -> refused_document(refusal)
            Ok(Nil) -> complete(context, grant, text, private_draft)
          }
      }
  }
}

/// The text to store and the citations of exactly that text.
fn checked(sent: String) -> Result(#(String, List(mcp_hub.Citation)), Nil) {
  use text <- result.try(answer.normalize(sent))
  use citations <- result.map(answer.citations(text))
  #(text, citations)
}

fn complete(
  context: Context,
  grant: identity.Grant,
  text: String,
  private_draft: String,
) -> Response {
  case
    sessions.complete_turn(
      context.turns,
      turn_id: grant.turn_id,
      claim_number: grant.claim_number,
      answer: text,
      private_draft:,
    )
  {
    Ok(sessions.Completed) -> finished("done", False)
    Ok(sessions.CompletedBefore) -> finished("done", True)
    Error(refusal) -> reply.refuse(refusal)
  }
}

pub fn fail(request: Request, context: Context, turn_id: String) -> Response {
  use grant <- require_turn(request, context, turn_id)
  use _ <- require_key(request)
  use body <- wisp.require_json(request)
  case decode.run(body, decode.at(["code"], decode.string)) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(code) ->
      case
        sessions.fail_turn(
          context.turns,
          turn_id:,
          claim_number: grant.claim_number,
          code:,
        )
      {
        Ok(sessions.TurnFailed) -> finished("failed", False)
        Ok(sessions.TurnFailedBefore) -> finished("failed", True)
        Error(refusal) -> reply.refuse(refusal)
      }
  }
}

/// The engine stopped the work of a turn that a person stopped.
pub fn stopped(
  request: Request,
  context: Context,
  turn_id: String,
) -> Response {
  use grant <- require_turn(request, context, turn_id)
  use _ <- require_key(request)
  case
    sessions.confirm_stop(
      context.turns,
      turn_id:,
      claim_number: grant.claim_number,
    )
  {
    Ok(sessions.StopConfirmed) -> finished("stopped", False)
    Ok(sessions.StopConfirmedBefore) -> finished("stopped", True)
    Error(refusal) -> reply.refuse(refusal)
  }
}

fn finished(state: String, replayed: Bool) -> Response {
  reply.ok(
    [#("state", json.string(state)), #("replayed", json.bool(replayed))],
    200,
  )
}

fn refused_document(refusal: mcp_hub.Refusal) -> Response {
  case refusal {
    mcp_hub.ToolDenied -> reply.problem("tool_denied", 403)
    mcp_hub.UnknownDocument -> reply.problem("unknown_document", 404)
    mcp_hub.InvalidCitation(..) -> reply.problem("invalid_citation", 422)
    mcp_hub.TryAgain -> reply.problem("try_again", 503)
    mcp_hub.Failed(detail:) -> reply.defect("documents: " <> detail)
    mcp_hub.InvalidTurnId
    | mcp_hub.InvalidName
    | mcp_hub.InvalidReport
    | mcp_hub.NameTaken -> reply.defect("documents: unexpected refusal")
  }
}
