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
import hub/image_api
import hub/model_profile
import hub/model_record
import hub/opening
import hub/refused_call
import hub/reply
import hub/reply_text
import hub/send
import hub/session_summary
import hub/turn_access
import identity
import mcp_hub
import models
import sessions
import wisp.{type Request, type Response}

/// Only a live retry may get a new signed token. A turn that began without a
/// sandbox gets none later, also when the installation has them by now.
pub fn claim(request: Request, context: Context) -> Response {
  use key <- turn_access.require_key(request)
  let claim =
    sessions.claim_turn(
      context.turns,
      claim_key: key,
      lease_seconds: context.claim_seconds,
      sandboxed: option.is_some(access.sandbox(context)),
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
      case access.may_start_work(context, session_id) {
        Error(access.Unknown) -> reply.problem("try_again", 503)
        Error(access.NotActive) ->
          give_up(context, turn_id, claim_number, "person_not_active")
        Ok(right) -> {
          use <- with_its_reports(context, turn_id, claim_number)
          // Without sandboxes, as with reports, the name is empty.
          let own = case context.reports {
            [_, ..] -> True
            [] -> access.is_own_sandbox(context, right, turn_id, sandbox_name)
          }
          case own {
            True ->
              grant(
                context,
                turn_id,
                session_id,
                claim_number,
                question,
                sandbox_name,
              )
            False -> give_up(context, turn_id, claim_number, "no_own_sandbox")
          }
        }
      }
  }
}

/// Another agent must not continue the journal of a turn.
fn with_its_reports(
  context: Context,
  turn_id: String,
  claim_number: Int,
  next: fn() -> Response,
) -> Response {
  case opening.has_reports_of_now(context, turn_id, claim_number) {
    Ok(True) -> next()
    Ok(False) -> give_up(context, turn_id, claim_number, "reports_changed")
    Error(Nil) -> reply.problem("try_again", 503)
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

/// An empty `sandbox_name` grants no sandbox.
fn grant(
  context: Context,
  turn_id: String,
  session_id: String,
  claim_number: Int,
  question: String,
  sandbox_name: String,
) -> Response {
  let #(agent, tools) = case context.reports {
    [] -> #("personal", [])
    [_, ..] -> #("compare_reports", [mcp_hub.read_tool])
  }
  let sandbox = case access.sandbox(context), sandbox_name {
    None, _ | Some(_), "" -> json.null()
    Some(launcher), name ->
      json.object([
        #("url", json.string(launcher.url)),
        #("name", json.string(name)),
        #("key", json.string(launcher.key(name))),
      ])
  }
  let tools = send.granted(context, tools)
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
          #("sees_images", json.bool(models.image_tokens(context.route) > 0)),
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
  use _ <- turn_access.require_turn(request, context, turn_id)
  use key <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  use grant <- turn_access.require_running(request, context, turn_id)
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
        model_record.refused(context.db, grant, "model_not_allowed")
        reply.problem("model_not_allowed", 403)
      })
      let id = turn_id <> "/" <> key
      use provider <- configured(context.provider)
      case call {
        SessionSummary(bytes) -> {
          use input, publish <- session_summary.run(context, grant, key, bytes)
          use output, _ <- ask(context, provider, grant, id, input, None)
          publish(output)
        }
        ModelInput(input, show_text) -> {
          let show = case show_text && reply_text.may_show(grant) {
            True ->
              Some(fn(request_id, text) {
                reply_text.show(context, grant, request_id, text)
              })
            False -> None
          }
          use output, cost <- ask(context, provider, grant, id, input, show)
          reply.ok([#("output", json.string(output)), cost], 200)
        }
      }
    }
  }
}

fn configured(
  provider: Option(models.Provider),
  next: fn(models.Provider) -> Response,
) -> Response {
  case provider {
    None -> reply.problem("provider_not_configured", 503)
    Some(provider) -> next(provider)
  }
}

type Call {
  SessionSummary(tools_bytes: Int)
  ModelInput(input: String, show_text: Bool)
}

fn ask(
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
      image: image_api.of_turn(context, grant.turn_id),
      turn_limit_micro: context.turn_limit_micro,
      turn_request_limit: context.turn_request_limit,
      show:,
      go_on: fn() { turn_access.still_holds(context, grant) },
    )
  case completion {
    Error(refusal) -> refused_call.response(context, grant, refusal)
    // Another model than the allowed one answered: the turn fails (ADR-0030).
    Ok(models.Completion(model:, save_failure:, ..)) if model != grant.model ->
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
      |> refused_call.after_answer(saved: save_failure == None)
    Ok(models.Completion(output:, billing:, save_failure:, retries:, ..)) -> {
      case save_failure {
        None -> Nil
        Some(error) ->
          wisp.log_error("answer not saved: " <> models.answer_error(error))
      }
      case retries {
        [] -> Nil
        _ ->
          wisp.log_warning(
            "model request repeated after: " <> string.join(retries, ", "),
          )
      }
      respond(output, reply.billed(billing))
      |> refused_call.after_answer(saved: save_failure == None)
    }
  }
}

/// A repeat reads the same immutable document and records nothing new.
pub fn tool_call(
  request: Request,
  context: Context,
  turn_id: String,
) -> Response {
  use _ <- turn_access.require_turn(request, context, turn_id)
  use _ <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  use grant <- turn_access.require_running(request, context, turn_id)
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
        Error(refusal) -> {
          case refusal {
            mcp_hub.ToolDenied -> turn_access.tool_refused(context, grant)
            mcp_hub.InvalidName
            | mcp_hub.InvalidReport
            | mcp_hub.NameTaken
            | mcp_hub.InvalidTurnId
            | mcp_hub.UnknownDocument
            | mcp_hub.InvalidCitation(_)
            | mcp_hub.TryAgain
            | mcp_hub.Failed(_) -> Nil
          }
          reply.refused_document(refusal)
        }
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
  use _ <- turn_access.require_turn(request, context, turn_id)
  use key <- turn_access.require_key(request)
  use <- bool.lazy_guard(key != "release", fn() {
    reply.problem("invalid_idempotency_key", 422)
  })
  use body <- wisp.require_json(request)
  use grant <- turn_access.require_turn(request, context, turn_id)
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
  use grant <- turn_access.require_turn(request, context, turn_id)
  use _ <- turn_access.require_key(request)
  use <- turn_access.require_claim(context, grant)
  reply.ok([#("state", json.string("running"))], 200)
}
