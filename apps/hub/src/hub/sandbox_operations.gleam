//// Only the launcher can register or settle an operation. The engine's proof
//// is needed at admission, not when the work eventually finishes.

import audit
import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/http
import gleam/option.{None, Some}
import gleam/string
import hub/access
import hub/agent_powers
import hub/context.{type Context}
import hub/record
import hub/reply
import hub/sandbox_record
import hub/turn_access
import identity
import sessions
import storage
import wisp.{type Request, type Response}

/// `path` is `admit` or `finish`. Without a launcher there is no such route.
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
            "finish", 1, Ok(id) -> finish(ctx, id)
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
      let not_allowed = fn() {
        let owner = option.from_result(access.owner(ctx, grant.session_id))
        let reason = sandbox_record.not_allowed
        record.keep(
          ctx,
          sandbox_record.refused_admission(grant, owner, action, id, reason),
        )
        reply.problem("sandbox_not_allowed", 403)
      }
      case ctx.sandbox {
        // The store admits only the sandbox of the turn itself.
        Some(_) if grant.agent == "personal" -> {
          use <- bool.lazy_guard(!agent_powers.has_sandbox(grant), not_allowed)
          use <- require_person(ctx, grant.session_id, action, not_allowed)
          use <- require_split(ctx, grant, action)
          store(ctx, grant, name, action, id)
        }
        _ -> not_allowed()
      }
    }
    _, _, _, _ -> reply.problem("invalid_body", 422)
  }
}

/// The admission and its entry are stored together.
fn store(
  ctx: Context,
  grant: identity.Grant,
  name: String,
  action: String,
  id: String,
) -> Response {
  case access.owner(ctx, grant.session_id) {
    Error(_) -> reply.problem("try_again", 503)
    Ok(owner) -> {
      let note = fn(tx, admission) {
        case admission == sessions.admitted {
          True ->
            audit.record_action(
              tx,
              sandbox_record.admitted(grant.turn_id, owner, action, id),
            )
          // The refusal stands also when its entry cannot be written.
          False -> {
            let entry =
              sandbox_record.refused_admission(
                grant,
                Some(owner),
                action,
                id,
                sandbox_record.operation_refused,
              )
            case audit.record_action(tx, entry) {
              Ok(Nil) -> Nil
              Error(failure) ->
                wisp.log_error(
                  "action not recorded: " <> string.inspect(failure),
                )
            }
            Ok(Nil)
          }
        }
      }
      respond(sessions.sandbox_operations.admit(
        ctx.db,
        id,
        name,
        action,
        grant.turn_id,
        grant.session_id,
        grant.claim_number,
        note,
      ))
    }
  }
}

/// A finish says nothing about the outcome of the work, so only a refused one
/// is recorded.
fn finish(ctx: Context, id: String) -> Response {
  let outcome = sessions.sandbox_operations.finish(ctx.db, id)
  case outcome == Ok(sessions.operation_unchanged) {
    True -> record.keep(ctx, sandbox_record.refused_finish(id))
    False -> Nil
  }
  respond(outcome)
}

/// Nothing new runs for a person who may not work any more. What already runs
/// can still be inspected and stopped.
fn require_person(
  ctx: Context,
  session_id: String,
  action: String,
  not_allowed: fn() -> Response,
  next: fn() -> Response,
) -> Response {
  case action {
    "state" | "stop" -> next()
    _ ->
      case access.may_work(ctx, session_id) {
        Ok(Nil) -> next()
        Error(access.Unknown) -> reply.problem("try_again", 503)
        Error(access.NotActive) | Error(access.KeyEnded) -> not_allowed()
      }
  }
}

/// An executor whose split is over runs nothing new either.
fn require_split(
  ctx: Context,
  grant: identity.Grant,
  action: String,
  next: fn() -> Response,
) -> Response {
  case action {
    "state" | "stop" -> next()
    _ -> turn_access.require_open_split(ctx, grant, next)
  }
}

fn respond(
  outcome: Result(sessions.OperationChange, storage.Failure),
) -> Response {
  case outcome {
    Ok(change) ->
      case change == sessions.operation_changed {
        True -> wisp.response(204)
        False -> reply.problem("operation_refused", 409)
      }
    Error(storage.Unavailable) -> reply.problem("try_again", 503)
    Error(storage.Constraint(detail)) | Error(storage.Defect(detail)) ->
      reply.defect("sandbox operation: " <> detail)
  }
}
