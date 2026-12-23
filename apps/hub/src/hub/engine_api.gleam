//// Routes of the engine. The engine is not trusted: it claims a turn with its
//// key, and every later request carries the token of that turn.
////
//// No transaction is open here: each call of a module ends its own before it
//// returns, so none spans the call of the provider.

import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/access
import hub/context.{type Context} as hub
import hub/model_profile
import hub/reply
import hub/reply_text
import hub/session_summary
import hub/turn_access.{
  require_claim, require_key, require_running, require_turn, still_holds,
}
import identity
import mcp_hub
import models
import sessions
import wisp.{type Request, type Response}

/// Only a live retry may get a new signed token, and only while the
/// installation has sandboxes as before.
pub fn claim(request: Request, context: Context) -> Response {
  use key <- require_key(request)
  let sandbox = access.sandbox(context)
  let claim =
    sessions.claim_turn(
      context.turns,
      claim_key: key,
      lease_seconds: context.claim_seconds,
      sandboxed: option.is_some(sandbox),
    )
  case claim {
    Error(refusal) -> reply.refuse(refusal)
    Ok(sessions.NothingToClaim) -> wisp.response(204)
    Ok(sessions.Claimed(
      turn_id:,
      session_id:,
      question:,
      claim_number:,
      sandbox_name:,
    )) ->
      case access.may_work(context, session_id), sandbox {
        Error(access.Unknown), _ -> reply.problem("try_again", 503)
        Error(access.NotActive), _ ->
          give_up(context, turn_id, claim_number, "person_not_active")
        Ok(Nil), None ->
          grant(context, turn_id, session_id, claim_number, question, None)
        Ok(Nil), Some(launcher) ->
          case
            access.is_own_sandbox(context, launcher, session_id, sandbox_name)
          {
            Ok(True) ->
              grant(
                context,
                turn_id,
                session_id,
                claim_number,
                question,
                Some(#(launcher, sandbox_name)),
              )
            Ok(False) ->
              give_up(context, turn_id, claim_number, "no_own_sandbox")
            Error(_) -> reply.problem("try_again", 503)
          }
      }
  }
}

/// The person may not have this turn any more, so no engine gets it. The engine
/// hears that there is nothing to do and asks for the next one.
fn give_up(
  context: Context,
  turn_id: String,
  claim_number: Int,
  code: String,
) -> Response {
  case sessions.fail_turn(context.turns, turn_id:, claim_number:, code:) {
    Ok(_) -> wisp.response(204)
    Error(refusal) -> reply.refuse(refusal)
  }
}

fn grant(
  context: Context,
  turn_id: String,
  session_id: String,
  claim_number: Int,
  question: String,
  access: Option(#(hub.Sandbox, String)),
) -> Response {
  let #(agent, tools, sandbox) = case access {
    Some(#(launcher, name)) -> #(
      "personal",
      [],
      json.object([
        #("url", json.string(launcher.url)),
        #("name", json.string(name)),
        #("key", json.string(launcher.key(name))),
      ]),
    )
    None -> #("compare_reports", [mcp_hub.read_tool], json.null())
  }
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
          #(
            "model_profile",
            json.string(model_profile.name(context.model_profile)),
          ),
          #("tools", json.array(tools, json.string)),
          #("reports", json.array(context.reports, json.string)),
          #("sandbox", sandbox),
          #("token", json.string(token)),
          #("claim_seconds", json.int(context.claim_seconds)),
        ],
        200,
      )
  }
}

/// One paid model request. `input` is the JSON text of `messages` and `tools`,
/// `output` the one of `content`, `reasoning`, `tool_calls` and `cut`.
/// With `show_text` the text goes to the events of the turn while the model
/// writes it, if its agent allows it.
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
    case key {
      "summary--" <> _ -> {
        use bytes <- decode.field("tools_bytes", decode.int)
        use fields <- decode.then(decode.dict(decode.string, decode.dynamic))
        case bytes >= 0 && dict.size(fields) == 2 {
          True -> decode.success(#(model, SessionSummary(bytes)))
          False ->
            decode.failure(#(model, SessionSummary(0)), "summary request")
        }
      }
      _ -> {
        use input <- decode.field("input", decode.string)
        use show <- decode.optional_field("show_text", False, decode.bool)
        decode.success(#(model, ModelInput(input, show)))
      }
    }
  }
  case decode.run(body, decoder) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(model, call)) -> {
      use <- bool.lazy_guard(!identity.allows_model(grant, model), fn() {
        reply.problem("model_not_allowed", 403)
      })
      let id = turn_id <> "/" <> key
      case context.provider, call {
        None, _ -> reply.problem("provider_not_configured", 503)
        Some(provider), SessionSummary(bytes) -> {
          use input, publish <- session_summary.run(context, grant, key, bytes)
          use output, _ <- send(context, provider, grant, id, input, None)
          publish(output)
        }
        Some(provider), ModelInput(input, show_text) -> {
          let show = case show_text && reply_text.may_show(grant) {
            True ->
              Some(fn(request_id, text) {
                reply_text.show(context, grant, request_id, text)
              })
            False -> None
          }
          use output, cost <- send(context, provider, grant, id, input, show)
          reply.ok([#("output", json.string(output)), cost], 200)
        }
      }
    }
  }
}

type Call {
  SessionSummary(tools_bytes: Int)
  ModelInput(input: String, show_text: Bool)
}

fn send(
  context: Context,
  provider: models.Provider,
  grant: identity.Grant,
  request_id: String,
  input: String,
  show: Option(fn(String, String) -> Result(Nil, Nil)),
  respond: fn(String, #(String, json.Json)) -> Response,
) -> Response {
  let completion =
    models.complete(
      context.meter(grant),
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
      show:,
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
      respond(output, billed(billing))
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
    models.AdmissionDenied(code) -> reply.problem(code, 409)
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
    models.AnswersUnavailable(detail:) -> {
      wisp.log_error("saved answers not read: " <> detail)
      reply.problem("try_again", 503)
    }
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
        Error(refusal) -> reply.refused_document(refusal)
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

/// Drop the lease at a durable step boundary. The signed token alone names
/// the owner: a slow body must not outlive either the token or the claim.
pub fn release(
  request: Request,
  context: Context,
  turn_id: String,
) -> Response {
  use _ <- require_turn(request, context, turn_id)
  use key <- require_key(request)
  use <- bool.lazy_guard(key != "release", fn() {
    reply.problem("invalid_idempotency_key", 422)
  })
  use body <- wisp.require_json(request)
  use grant <- require_turn(request, context, turn_id)
  let empty = dict.new()
  case decode.run(body, decode.dict(decode.string, decode.dynamic)) {
    Ok(fields) if fields == empty ->
      case sessions.release_claim(context.db, turn_id, grant.claim_number) {
        Ok(Nil) -> reply.ok([#("state", json.string("released"))], 200)
        Error(refusal) -> reply.refuse(refusal)
      }
    _ -> reply.problem("invalid_body", 422)
  }
}

/// Keeps the turn with its engine for another lease.
pub fn renew(request: Request, context: Context, turn_id: String) -> Response {
  use grant <- require_turn(request, context, turn_id)
  use _ <- require_key(request)
  use <- require_claim(context, grant)
  reply.ok([#("state", json.string("running"))], 200)
}
