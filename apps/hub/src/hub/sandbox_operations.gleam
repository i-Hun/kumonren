//// Only the launcher can register or settle an operation. The engine's proof
//// is needed at admission, not when the work eventually finishes.

import gleam/dict
import gleam/dynamic/decode
import gleam/http
import gleam/option.{None, Some}
import hub/access
import hub/context.{type Context}
import hub/record
import hub/reply
import hub/turn_access
import sessions
import storage
import wisp.{type Request, type Response}

pub fn handle(request: Request, ctx: Context, path: String) -> Response {
  case ctx.launcher_token {
    None -> wisp.not_found()
    Some(secret) -> {
      use <- record.require_token(ctx, request, secret, "launcher")
      use <- wisp.require_method(request, http.Post)
      use body <- wisp.require_json(request)
      case decode.run(body, decode.dict(decode.string, decode.string)) {
        Error(_) -> reply.problem("invalid_body", 422)
        Ok(fields) ->
          case path, dict.size(fields), dict.get(fields, "operation_id") {
            "admit", 5, Ok(id) -> admit(ctx, fields, id)
            "finish", 1, Ok(id) ->
              respond(sessions.finish_sandbox_operation(ctx.db, id))
            _, _, _ -> reply.problem("invalid_body", 422)
          }
      }
    }
  }
}

fn admit(
  ctx: Context,
  fields: dict.Dict(String, String),
  id: String,
) -> Response {
  case
    dict.get(fields, "sandbox"),
    dict.get(fields, "action"),
    dict.get(fields, "turn_id"),
    dict.get(fields, "token")
  {
    Ok(name), Ok(action), Ok(turn_id), Ok(token) -> {
      use grant <- turn_access.require_proof(ctx, token, turn_id)
      case ctx.sandbox {
        // The store admits only the sandbox of the turn itself.
        Some(_) if grant.agent == "personal" -> {
          use <- require_person(ctx, grant.session_id, action)
          respond(sessions.admit_sandbox_operation(
            ctx.db,
            id,
            name,
            action,
            grant.turn_id,
            grant.session_id,
            grant.claim_number,
          ))
        }
        _ -> reply.problem("sandbox_not_allowed", 403)
      }
    }
    _, _, _, _ -> reply.problem("invalid_body", 422)
  }
}

/// Nothing new runs for a person who may not work any more. What already runs
/// can still be inspected and stopped.
fn require_person(
  ctx: Context,
  session_id: String,
  action: String,
  next: fn() -> Response,
) -> Response {
  case action {
    "state" | "stop" -> next()
    _ ->
      case access.may_work(ctx, session_id) {
        Ok(Nil) -> next()
        Error(access.Unknown) -> reply.problem("try_again", 503)
        Error(access.NotActive) -> reply.problem("sandbox_not_allowed", 403)
      }
  }
}

fn respond(outcome: Result(Bool, storage.Failure)) -> Response {
  case outcome {
    Ok(True) -> wisp.response(204)
    Ok(False) -> reply.problem("operation_refused", 409)
    Error(storage.Unavailable) -> reply.problem("try_again", 503)
    Error(storage.Constraint(detail)) | Error(storage.Defect(detail)) ->
      reply.defect("sandbox operation: " <> detail)
  }
}
