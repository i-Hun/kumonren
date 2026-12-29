//// Routes of an engine that has claimed a turn. The engine is not trusted: every
//// request carries the token of that turn.
////
//// No transaction is open here: each call of a module ends its own before it
//// returns, so none spans the call of the provider.

import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/function
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/compaction
import hub/context.{type Context}
import hub/context_retry
import hub/handoff
import hub/model_choice
import hub/model_record
import hub/observe
import hub/purpose
import hub/refused_call
import hub/reply
import hub/reply_text
import hub/session_summary
import hub/split_guard
import hub/turn_access
import hub/turn_send
import hub/turn_summary
import identity
import mcp_hub
import models
import sessions
import wisp.{type Request, type Response}

/// One paid model request. Stream text only while the grant remains live.
pub fn model_call(
  request: Request,
  catalogue: Context,
  turn_id: String,
) -> Response {
  use _ <- turn_access.require_turn_or_shared(request, catalogue, turn_id)
  use key <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  use grant <- turn_access.require_running_or_shared(
    request,
    catalogue,
    turn_id,
  )
  use context <- model_choice.require(catalogue, grant)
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
        let visibility = case show {
          True -> Shown
          False -> Hidden
        }
        decode.success(#(model, ModelInput(input, visibility)))
      }
    }
  }
  case decode.run(body, decoder) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(model, call)) -> {
      use <- bool.lazy_guard(!identity.allows_model(grant, model), fn() {
        model_record.refused(context.database, grant, "model_not_allowed")
        reply.problem("model_not_allowed", 403)
      })
      let id = turn_id <> "/" <> key
      case call, key {
        SessionSummary(bytes), _ -> {
          use target <- compaction.require(catalogue, context, grant)
          use provider <- configured(target.context.provider)
          use payer <- billed(context, grant)
          use input, ended, publish <- session_summary.run(
            context,
            target,
            grant,
            key,
            bytes,
            payer,
          )
          use <- compaction.record(target, id, input)
          use output, _ <- ask(
            catalogue,
            target.context,
            provider,
            grant,
            id,
            input,
            None,
            target.route,
            "session",
            compaction.purpose(target),
            ended,
          )
          publish(output)
        }
        ModelInput(_, _), "handoff-" <> _ ->
          reply.problem("invalid_idempotency_key", 422)
        ModelInput(input, _), "summary-" <> _ -> {
          use target <- compaction.require(catalogue, context, grant)
          use provider <- configured(target.context.provider)
          use attempt, body, scoped, publish <- turn_summary.run(
            context,
            target,
            grant,
            key,
            input,
          )
          let kind = case attempt == key {
            True -> "selected"
            False -> "warm"
          }
          let id = turn_id <> "/" <> attempt
          use <- compaction.record(target, id, body)
          use output, _ <- ask(
            catalogue,
            target.context,
            provider,
            grant,
            id,
            body,
            None,
            scoped,
            kind,
            // A warm prompt never leaves the turn's own model.
            case kind {
              "warm" -> None
              _ -> compaction.purpose(target)
            },
            function.identity,
          )
          publish(output)
        }
        ModelInput(input, visibility), _ -> {
          use provider <- configured(context.provider)
          use scope, kind, source <- purpose.ordinary(
            context.database,
            grant,
            id,
          )
          let show = case visibility == Shown && reply_text.may_show(grant) {
            True ->
              Some(fn(request_id, text) {
                use <- bool.guard(
                  turn_access.split_is_open(context, grant) != Ok(True),
                  Error(models.not_shown),
                )
                reply_text.show(context, grant, request_id, text)
                |> result.replace_error(models.not_shown)
              })
            False -> None
          }
          use output, cost <- ask(
            catalogue,
            context,
            provider,
            grant,
            id,
            input,
            show,
            handoff.route(context, grant),
            "",
            Some(#(scope, kind, source)),
            function.identity,
          )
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
  ModelInput(input: String, visibility: Visibility)
}

/// Whether the turn wants to show the text while the model writes it.
type Visibility {
  Shown
  Hidden
}

fn ask(
  catalogue: Context,
  context: Context,
  provider: models.Provider,
  grant: identity.Grant,
  request_id: String,
  input: String,
  show: Option(fn(String, String) -> Result(Nil, models.NotShown)),
  route: models.Route,
  summary: String,
  purpose: Option(#(String, String, String)),
  ended: fn(Response) -> Response,
  respond: fn(String, #(String, json.Json)) -> Response,
) -> Response {
  // The requests of an executor count against the limits of the lead's turn.
  use payer <- billed(context, grant)
  use request_id <- context_retry.authorize(
    context.database,
    payer,
    request_id,
    input,
  )
  let request =
    turn_send.Request(
      catalogue:,
      context:,
      provider:,
      grant:,
      payer:,
      id: request_id,
      input:,
      show:,
      route:,
      summary:,
      purpose:,
      ended:,
    )
  use completion <- turn_send.run(request)
  case completion {
    // Another model than the allowed one answered: the turn fails.
    models.Completion(route:, model:, save_failure:, ..) if model != route -> {
      context.model_failed(observe.Mismatch, 1)
      // The turn fails all the same; the next one must not ask again.
      let _ = ended(reply.problem("model_mismatch", 502))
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
    }
    models.Completion(output:, billing:, save_failure:, retries:, ..) -> {
      use _ <- turn_access.require_person(context, grant)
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
      context.model_failed(observe.Repeated, list.length(retries))
      let unsettled = reply.problem("summary_unsettled", 503)
      let answered = fn() { respond(output, reply.billed(billing)) }
      case summary {
        "" -> answered()
        _ ->
          case save_failure, billing {
            None, models.Charged(_) -> answered()
            // Only a settlement can still come for a repeat.
            None, models.Held(reason: models.NotRecorded(_), ..) -> unsettled
            None, models.Held(reason: models.NoUsage, ..)
            | Some(_), models.Charged(_)
            | Some(_), models.Held(..)
            -> ended(unsettled)
          }
      }
      |> refused_call.after_answer(saved: save_failure == None)
    }
  }
}

fn billed(
  context: Context,
  grant: identity.Grant,
  next: fn(String) -> Response,
) -> Response {
  case split_guard.billed(context, grant.session_id, grant.turn_id) {
    Ok(payer) -> next(payer)
    Error(split_guard.Unread) -> reply.problem("try_again", 503)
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
  use _ <- turn_access.require_turn_or_shared(request, context, turn_id)
  use key <- turn_access.require_key(request)
  use <- bool.lazy_guard(key != "release", fn() {
    reply.problem("invalid_idempotency_key", 422)
  })
  use body <- wisp.require_json(request)
  use grant <- turn_access.require_turn_or_shared(request, context, turn_id)
  let empty = dict.new()
  case decode.run(body, decode.dict(decode.string, decode.dynamic)) {
    Ok(fields) if fields == empty ->
      case
        sessions.release_claim(context.database, turn_id, grant.claim_number)
      {
        Ok(Nil) -> reply.ok([#("state", json.string("released"))], 200)
        Error(refusal) -> reply.refuse(refusal)
      }
    _ -> reply.problem("invalid_body", 422)
  }
}

/// Keeps the turn with its engine for another lease.
pub fn renew(request: Request, context: Context, turn_id: String) -> Response {
  use grant <- turn_access.require_turn_or_shared(request, context, turn_id)
  use _ <- turn_access.require_key(request)
  use _ <- turn_access.require_claim(context, grant)
  reply.ok([#("state", json.string("running"))], 200)
}
