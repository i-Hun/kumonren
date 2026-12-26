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
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/agent_powers
import hub/context.{type Context}
import hub/record
import hub/reply
import hub/sandbox_record
import hub/split_rights
import hub/turn_access
import hub/written_agent
import identity
import pog
import rights.{type SessionRight}
import sessions
import storage
import wisp.{type Request, type Response}

/// Without a launcher there is no such route.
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
            "withdraw", 5, Ok(id) -> withdraw(ctx, fields, id)
            "finish", 1, Ok(id) -> finish(ctx, id)
            "denied", 2, _ -> denied(ctx, fields)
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
  ctx: Context,
  fields: dict.Dict(String, String),
  id: String,
) -> Response {
  use Asked(sandbox: name, action:, turn_id:, token:) <- asked(fields)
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
      use cleared <- require_person(ctx, grant.session_id, action, not_allowed)
      use <- require_split(ctx, grant, action)
      use owner, allowance <- require_allowance(ctx, grant, cleared)
      store(ctx, grant, owner, name, action, id, allowance)
    }
    _ -> not_allowed()
  }
}

/// The launcher did not hear the answer to `admit`, so it did not call the
/// driver. It may say so after the time of the token and without the right of
/// the person: this only closes.
fn withdraw(
  ctx: Context,
  fields: dict.Dict(String, String),
  id: String,
) -> Response {
  use Asked(sandbox: name, action:, turn_id:, token:) <- asked(fields)
  use grant <- turn_access.require_past_proof(ctx, token, turn_id)
  let owner = option.from_result(access.owner(ctx, grant.session_id))
  let note = fn(tx, withdrawal) {
    let closed = withdrawal == sessions.withdrawn
    let entry = sandbox_record.withdrawn(grant, owner, action, id, closed)
    case closed {
      True -> audit.record_action(tx, entry)
      False -> Ok(keep_refusal(tx, entry))
    }
  }
  respond(
    sessions.withdrawn,
    sessions.sandbox_operations.withdraw(
      ctx.db,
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
fn keep_refusal(tx: pog.Connection, entry: audit.Action) -> Nil {
  case audit.record_action(tx, entry) {
    Ok(Nil) -> Nil
    Error(failure) ->
      wisp.log_error("action not recorded: " <> string.inspect(failure))
  }
}

/// The admission and its entry are stored together.
fn store(
  ctx: Context,
  grant: identity.Grant,
  owner: String,
  name: String,
  action: String,
  id: String,
  allowance: List(#(String, Json)),
) -> Response {
  let note = fn(tx, admission) {
    case admission == sessions.admitted {
      True ->
        audit.record_action(
          tx,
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
        |> keep_refusal(tx, _)
        |> Ok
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
    Ok(change), [_, ..] if change == sessions.operation_changed ->
      json.object(allowance)
      |> json.to_string
      |> wisp.json_response(200)
    _, _ -> respond(sessions.operation_changed, outcome)
  }
}

/// Nobody knows now what the operation may get.
type NoAllowance {
  AllowanceUnknown
}

/// The hosts of the team or the company, narrowed by the agent and by that of
/// its lead, and the image and size that the agent names.
fn allowance_of(
  ctx: Context,
  grant: identity.Grant,
  team: Option(String),
) -> Result(List(#(String, Json)), NoAllowance) {
  use agent <- result.try(
    written_agent.of(ctx, grant) |> result.replace_error(AllowanceUnknown),
  )
  let named = option.then(agent, fn(agent) { agent.hosts })
  use lead <- result.try(
    split_rights.hosts_of_lead(ctx, grant.session_id, grant.turn_id)
    |> result.replace_error(AllowanceUnknown),
  )
  use hosts <- result.map(
    egress.allowed(ctx.db, team:, agents: [named, lead])
    |> result.map_error(fn(failure) {
      wisp.log_error("hosts of a sandbox: " <> string.inspect(failure))
      AllowanceUnknown
    }),
  )
  option.values([
    option.map(hosts, fn(hosts) { #("hosts", json.array(hosts, json.string)) }),
    option.then(agent, fn(agent) { agent.image })
      |> option.map(fn(name) { #("image", json.string(name)) }),
    option.then(agent, fn(agent) { agent.size })
      |> option.map(fn(name) { #("size", json.string(name)) }),
  ])
}

/// What an operation that runs something gets. Read at every operation, so a
/// change holds for the next one. Without it nothing runs.
fn require_allowance(
  ctx: Context,
  grant: identity.Grant,
  cleared: Cleared,
  next: fn(String, List(#(String, Json))) -> Response,
) -> Response {
  case cleared {
    Looks(owner) -> next(owner, [])
    Runs(right) ->
      case allowance_of(ctx, grant, right.team) {
        Ok(allowance) -> next(right.person, allowance)
        Error(AllowanceUnknown) -> reply.problem("try_again", 503)
      }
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
  case outcome == Ok(sessions.operation_unchanged) {
    True -> record.keep(ctx, sandbox_record.refused_finish(id))
    False -> Nil
  }
  respond(sessions.operation_changed, outcome)
}

/// May the operation run something new, or does it only look at or stop what
/// runs already.
type Cleared {
  Runs(right: SessionRight)
  Looks(owner: String)
}

/// Nothing new runs for a person who may not work any more. What already runs
/// can still be inspected and stopped.
fn require_person(
  ctx: Context,
  session_id: String,
  action: String,
  not_allowed: fn() -> Response,
  next: fn(Cleared) -> Response,
) -> Response {
  case action {
    "state" | "stop" ->
      case access.owner(ctx, session_id) {
        Ok(owner) -> next(Looks(owner))
        Error(_) -> reply.problem("try_again", 503)
      }
    _ ->
      case access.may_work(ctx, session_id) {
        Ok(right) -> next(Runs(right))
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
