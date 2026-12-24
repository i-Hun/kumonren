//// Only the launcher can register or settle an operation, and tell what a
//// sandbox was refused. The engine's proof is needed at admission, not when the
//// work eventually finishes.

import audit
import egress
import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/http
import gleam/json.{type Json}
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context}
import hub/record
import hub/reply
import hub/sandbox_record
import hub/turn_access
import hub/written_agent
import identity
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
            "finish", 1, Ok(id) -> finish(ctx, id)
            "denied", 2, _ -> denied(ctx, fields)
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
          use <- bool.lazy_guard(!written_agent.has_sandbox(grant), not_allowed)
          use <- require_person(ctx, grant.session_id, action, not_allowed)
          use allowance <- require_allowance(ctx, grant, action)
          store(ctx, grant, name, action, id, allowance)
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
  allowance: List(#(String, Json)),
) -> Response {
  case access.owner(ctx, grant.session_id) {
    Error(_) -> reply.problem("try_again", 503)
    Ok(owner) -> {
      let note = fn(tx, admitted) {
        case admitted {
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
      let outcome =
        sessions.sandbox_operations.admit(
          ctx.db,
          id,
          name,
          action,
          grant.turn_id,
          grant.session_id,
          grant.claim_number,
          note,
        )
      case outcome, allowance {
        Ok(True), [_, ..] ->
          json.object(allowance)
          |> json.to_string
          |> wisp.json_response(200)
        _, _ -> respond(outcome)
      }
    }
  }
}

/// What an operation that runs something gets: the hosts of the team or the
/// company, narrowed by the agent, and the image and size that the agent names.
/// Read at every operation, so a change holds for the next one. Without them
/// nothing runs.
fn require_allowance(
  ctx: Context,
  grant: identity.Grant,
  action: String,
  next: fn(List(#(String, Json))) -> Response,
) -> Response {
  case action {
    "command" | "start" -> {
      let found = {
        use team <- result.try(
          access.team(ctx, grant.session_id) |> result.replace_error(Nil),
        )
        use agent <- result.try(written_agent.of(ctx, grant))
        let named = option.then(agent, fn(agent) { agent.hosts })
        use hosts <- result.map(
          egress.allowed(ctx.db, team:, agent: named)
          |> result.map_error(fn(failure) {
            wisp.log_error("hosts of a sandbox: " <> string.inspect(failure))
          }),
        )
        option.values([
          option.map(hosts, fn(hosts) {
            #("hosts", json.array(hosts, json.string))
          }),
          option.then(agent, fn(agent) { agent.image })
            |> option.map(fn(name) { #("image", json.string(name)) }),
          option.then(agent, fn(agent) { agent.size })
            |> option.map(fn(name) { #("size", json.string(name)) }),
        ])
      }
      case found {
        Ok(allowance) -> next(allowance)
        Error(Nil) -> reply.problem("try_again", 503)
      }
    }
    _ -> next([])
  }
}

/// A refusal of the proxy. The launcher sends it again until it is written.
fn denied(ctx: Context, fields: dict.Dict(String, String)) -> Response {
  case dict.get(fields, "sandbox"), dict.get(fields, "host") {
    Ok(sandbox), Ok(host) ->
      case ctx.record(sandbox_record.denied_host(sandbox, host)) {
        Ok(Nil) -> wisp.response(204)
        Error(storage.Unavailable) -> reply.problem("try_again", 503)
        Error(storage.Constraint(_)) | Error(storage.Defect(_)) ->
          reply.problem("invalid_body", 422)
      }
    _, _ -> reply.problem("invalid_body", 422)
  }
}

/// A finish says nothing about the outcome of the work, so only a refused one
/// is recorded.
fn finish(ctx: Context, id: String) -> Response {
  let outcome = sessions.sandbox_operations.finish(ctx.db, id)
  case outcome {
    Ok(False) -> record.keep(ctx, sandbox_record.refused_finish(id))
    _ -> Nil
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
        Error(access.NotActive) -> not_allowed()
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
