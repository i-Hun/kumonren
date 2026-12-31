//// Only the launcher can register or settle an operation, and tell what a
//// sandbox was refused. The engine's proof is needed at admission, not when the
//// work eventually finishes.

import audit
import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/http
import gleam/json.{type Json}
import gleam/option.{None, Some}
import gleam/string
import hub/access
import hub/agent_powers
import hub/context.{type Context}
import hub/keyed_operation
import hub/record
import hub/reply
import hub/sandbox_allowance as allowance
import hub/sandbox_record
import hub/turn_access
import identity
import pog
import session_sandboxes
import sessions
import storage
import wisp.{type Request, type Response}

/// Without a launcher there is no such route.
pub fn handle(request: Request, context: Context, path: String) -> Response {
  case context.launcher_token {
    None -> wisp.not_found()
    Some(secret) -> {
      use <- record.require_token(context, request, secret, "launcher")
      use <- wisp.require_method(request, http.Post)
      use body <- wisp.require_json(request)
      case decode.run(body, decode.dict(decode.string, decode.string)) {
        Error(_) -> reply.problem("invalid_body", 422)
        Ok(fields) ->
          case path, dict.size(fields), dict.get(fields, "operation_id") {
            "admit", 5, Ok(id) -> admit(context, fields, id)
            "withdraw", 5, Ok(id) -> withdraw(context, fields, id)
            "finish", 1, Ok(id) -> finish(context, id)
            "denied", 2, _ ->
              network(context, fields, sandbox_record.denied_host)
            "allowed", 2, _ ->
              network(context, fields, sandbox_record.allowed_host)
            "keyed-get", size, Ok(id) if size >= 8 && size <= 10 ->
              keyed_operation.start(context, fields, id)
            "keyed-target", 5, Ok(id) ->
              keyed_operation.target(context, fields, id)
            "keyed-resume", 6, Ok(id) ->
              keyed_operation.resume(context, fields, id)
            _, _, _ -> reply.problem("invalid_body", 422)
          }
      }
    }
  }
}

/// What an admission and its withdrawal name besides the operation.
type Asked {
  Asked(sandbox: String, action: String, turn_id: String, token: String)
}

fn asked(
  fields: dict.Dict(String, String),
  next: fn(Asked) -> Response,
) -> Response {
  case
    dict.get(fields, "sandbox"),
    dict.get(fields, "action"),
    dict.get(fields, "turn_id"),
    dict.get(fields, "token")
  {
    Ok(sandbox), Ok(action), Ok(turn_id), Ok(token) ->
      next(Asked(sandbox:, action:, turn_id:, token:))
    _, _, _, _ -> reply.problem("invalid_body", 422)
  }
}

fn admit(
  context: Context,
  fields: dict.Dict(String, String),
  id: String,
) -> Response {
  use Asked(sandbox: name, action:, turn_id:, token:) <- asked(fields)
  use grant <- turn_access.require_proof(context, token, turn_id)
  let not_allowed = fn() {
    let owner = option.from_result(access.owner(context, grant.session_id))
    let reason = sandbox_record.not_allowed
    record.keep(
      context,
      sandbox_record.refused_admission(grant, owner, action, id, reason),
    )
    reply.problem("sandbox_not_allowed", 403)
  }
  case context.sandbox {
    // The store admits only the sandbox of the turn itself.
    Some(_) if grant.agent == "personal" -> {
      use <- bool.lazy_guard(!agent_powers.has_sandbox(grant), not_allowed)
      use cleared <- require_person(
        context,
        grant.session_id,
        action,
        not_allowed,
      )
      use owner, allowance <- require_allowance(context, grant, cleared)
      store(context, grant, owner, name, action, id, allowance)
    }
    _ -> not_allowed()
  }
}

/// The launcher did not hear the answer to `admit`, so it did not call the
/// driver. It may say so after the time of the token and without the right of
/// the person: this only closes.
fn withdraw(
  context: Context,
  fields: dict.Dict(String, String),
  id: String,
) -> Response {
  use Asked(sandbox: name, action:, turn_id:, token:) <- asked(fields)
  use grant <- turn_access.require_past_proof(context, token, turn_id)
  let owner = option.from_result(access.owner(context, grant.session_id))
  let note = fn(transaction, withdrawal) {
    let closed = withdrawal == sessions.withdrawn
    let entry = sandbox_record.withdrawn(grant, owner, action, id, closed)
    case closed {
      True -> audit.record_action(transaction, entry)
      False -> Ok(keep_refusal(transaction, entry))
    }
  }
  respond(
    sessions.withdrawn,
    session_sandboxes.withdraw(
      context.database,
      id,
      name,
      action,
      grant.turn_id,
      grant.session_id,
      grant.claim_number,
      note,
    ),
  )
}

/// The refusal stands also when its entry cannot be written.
fn keep_refusal(transaction: pog.Connection, entry: audit.Action) -> Nil {
  case audit.record_action(transaction, entry) {
    Ok(Nil) -> Nil
    Error(failure) ->
      wisp.log_error("action not recorded: " <> string.inspect(failure))
  }
}

/// The admission and its entry are stored together.
fn store(
  context: Context,
  grant: identity.Grant,
  owner: String,
  name: String,
  action: String,
  id: String,
  allowance: List(#(String, Json)),
) -> Response {
  let note = fn(transaction, admission) {
    case admission == sessions.admitted {
      True ->
        audit.record_action(
          transaction,
          sandbox_record.admitted(grant.turn_id, owner, action, id),
        )
      False ->
        sandbox_record.refused_admission(
          grant,
          Some(owner),
          action,
          id,
          sandbox_record.operation_refused,
        )
        |> keep_refusal(transaction, _)
        |> Ok
    }
  }
  let outcome =
    session_sandboxes.admit(
      context.database,
      id,
      name,
      action,
      grant.turn_id,
      grant.session_id,
      grant.claim_number,
      note,
    )
  case outcome, allowance {
    Ok(change), [_, ..] if change == sessions.operation_changed ->
      json.object(allowance)
      |> json.to_string
      |> wisp.json_response(200)
    _, _ -> respond(sessions.operation_changed, outcome)
  }
}

/// What an operation that runs something gets. Read at every operation, so a
/// change holds for the next one. Without it nothing runs.
fn require_allowance(
  context: Context,
  grant: identity.Grant,
  cleared: Cleared,
  next: fn(String, List(#(String, Json))) -> Response,
) -> Response {
  case cleared {
    Looks(owner) -> next(owner, [])
    // An executor whose split is over runs nothing new either.
    Runs(standing) -> {
      use authority <- turn_access.require_chain(context, grant, standing)
      let right = standing.right
      case allowance.of_authority(context, authority, right.team) {
        Ok(allowed) -> next(right.person, allowance.fields(allowed))
        Error(allowance.Unknown) -> reply.problem("try_again", 503)
      }
    }
  }
}

/// What the proxy decided about a connection. The launcher sends it again until
/// it is written.
fn network(
  context: Context,
  fields: dict.Dict(String, String),
  entry: fn(String, String) -> audit.Action,
) -> Response {
  case dict.get(fields, "sandbox"), dict.get(fields, "host") {
    Ok(sandbox), Ok(host) ->
      case context.record(entry(sandbox, host)) {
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
fn finish(context: Context, id: String) -> Response {
  let outcome = session_sandboxes.finish(context.database, id)
  case outcome == Ok(sessions.operation_unchanged) {
    True -> record.keep(context, sandbox_record.refused_finish(id))
    False -> Nil
  }
  respond(sessions.operation_changed, outcome)
}

/// May the operation run something new, or does it only look at or stop what
/// runs already.
type Cleared {
  Runs(standing: access.Standing)
  Looks(owner: String)
}

/// Nothing new runs for a person who may not work any more. What already runs
/// can still be inspected and stopped.
fn require_person(
  context: Context,
  session_id: String,
  action: String,
  not_allowed: fn() -> Response,
  next: fn(Cleared) -> Response,
) -> Response {
  case action {
    "state" | "stop" ->
      case access.owner(context, session_id) {
        Ok(owner) -> next(Looks(owner))
        Error(_) -> reply.problem("try_again", 503)
      }
    _ ->
      case access.standing(context, session_id) {
        Ok(standing) -> next(Runs(standing))
        Error(access.Unknown) -> reply.problem("try_again", 503)
        Error(access.NotActive) | Error(access.KeyEnded) -> not_allowed()
      }
  }
}

fn respond(
  success: change,
  outcome: Result(change, storage.Failure),
) -> Response {
  case outcome {
    Ok(change) ->
      case change == success {
        True -> wisp.response(204)
        False -> reply.problem("operation_refused", 409)
      }
    Error(storage.Unavailable) -> reply.problem("try_again", 503)
    Error(storage.Constraint(detail)) | Error(storage.Defect(detail)) ->
      reply.defect("sandbox operation: " <> detail)
  }
}
