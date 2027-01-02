//// A call of a tool that asks nobody: written down, sent once, and its result
//// kept for an engine that asks again.

import audit
import gleam/bool
import gleam/dict
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/autonomy
import hub/context.{type Context}
import hub/held_call.{type Call}
import hub/record
import hub/reply
import hub/send_record
import hub/send_reply
import mcp_calls
import pog
import sessions
import storage
import turn_progress
import wisp.{type Response}

const too_many_text =
  "not sent: this turn has made as many calls of this tool as it may. Finish with what you have and say what is missing"

/// Runs `send` when this is a new call that the budget and the limit allow. The
/// call opens `address`, if any.
pub fn run(
  context: Context,
  call: Call,
  place place: String,
  plan plan: Option(String),
  address address: Option(String),
  limit limit: Option(Int),
  timeout_ms timeout_ms: Int,
  decided decided: fn(pog.Connection) -> Result(Nil, mcp_calls.Refusal),
  send send: fn() -> mcp_calls.Outcome,
) -> Response {
  use <- held_call.within_budget(context, call)
  use person <- person(context, call)
  let started = {
    use transaction <- storage.transaction(context.database, unstored)
    let grant = call.grant
    use _ <- result.try(
      sessions.lock_claim(
        transaction,
        grant.session_id,
        grant.turn_id,
        grant.claim_number,
      )
      |> result.replace_error(mcp_calls.TryAgain),
    )
    use earlier <- result.try(mcp_calls.start_call(
      transaction,
      turn_id: call.grant.turn_id,
      call_id: call.id,
      tool: call.tool,
      arguments: call.arguments,
      session_id: call.grant.session_id,
      address:,
      place: Some(place),
      plan:,
      limit:,
    ))
    use <- bool.guard(earlier != mcp_calls.New, Ok(earlier))
    use fresh <- result.try(
      turn_progress.dispatch(transaction, grant.turn_id, call.id, timeout_ms)
      |> result.map_error(unstored),
    )
    use <- bool.guard(!fresh, Error(mcp_calls.TryAgain))
    use _ <- result.try(decided(transaction))
    entry(context, person, call, "mcp.started", audit.Allowed)
    |> audit.record_action(transaction, _)
    |> result.map_error(unstored)
    |> result.replace(earlier)
  }
  use <- answered(context, call, started)
  let response = finish(context, person, call, send())
  let step = case call.tool {
    "send" -> "send"
    _ -> "mcp"
  }
  send_record.returned(context.database, call.grant, call.id, step)
  response
}

/// Read before the transaction, which holds a connection.
fn person(
  context: Context,
  call: Call,
  next: fn(String) -> Response,
) -> Response {
  case access.owner(context, call.grant.session_id) {
    Ok(person) -> next(person)
    Error(_) -> reply.problem("try_again", 503)
  }
}

/// The record is the answer. Without one nothing was sent this way yet.
pub fn recorded(
  context: Context,
  call: Call,
  route: String,
  otherwise: fn() -> Response,
) -> Response {
  mcp_calls.find_call(
    context.database,
    turn_id: call.grant.turn_id,
    call_id: call.id,
    tool: call.tool,
    arguments: call.arguments,
    plan: None,
    route: Some(route),
  )
  |> answered(context, call, _, otherwise)
}

fn answered(
  context: Context,
  call: Call,
  earlier: Result(mcp_calls.Earlier, mcp_calls.Refusal),
  otherwise: fn() -> Response,
) -> Response {
  case earlier {
    Ok(mcp_calls.New) -> otherwise()
    Ok(mcp_calls.Finished(result:)) -> send_reply.done(result)
    Ok(mcp_calls.Unfinished) -> send_reply.unknown()
    Ok(mcp_calls.Reused) ->
      held_call.refuse(context, call, "reused_call_id", held_call.reused_text)
    Ok(mcp_calls.TooMany) ->
      held_call.refuse(context, call, "too_many_calls", too_many_text)
    Error(refusal) -> refused(refusal)
  }
}

/// The record says whether the hub let the call through. When it did not, the
/// call is closed, so a late question of the gateway gets a no.
fn finish(
  context: Context,
  person: String,
  call: Call,
  outcome: mcp_calls.Outcome,
) -> Response {
  let turn_id = call.grant.turn_id
  let log = fn(result) {
    record.keep(context, entry(context, person, call, "mcp.finished", result))
  }
  let done = fn(how, result, display) {
    log(how)
    case
      mcp_calls.finish_call(
        context.database,
        turn_id:,
        call_id: call.id,
        result:,
      )
    {
      Ok(Nil) -> Nil
      Error(refusal) ->
        wisp.log_error("mcp result not saved: " <> string.inspect(refusal))
    }
    case display {
      None -> send_reply.done(result)
      Some(text) -> send_reply.done_with_diagnostic(result, text)
    }
  }
  let unsent = fn(why) {
    let result = "not sent: " <> why
    case
      mcp_calls.close_call(
        context.database,
        turn_id:,
        call_id: call.id,
        result:,
      )
    {
      Ok(mcp_calls.Closed) -> {
        log(audit.Denied)
        send_reply.done(result)
      }
      Ok(mcp_calls.NotClosed) -> {
        log(audit.Unconfirmed)
        send_reply.unknown()
      }
      Error(refusal) -> refused(refusal)
    }
  }
  case outcome {
    mcp_calls.Answered(text:) -> done(audit.Done, text, None)
    mcp_calls.AnsweredWithDiagnostic(stored:, display:) ->
      done(audit.Done, stored, Some(display))
    // The server said no to it, so what became of the call is known.
    mcp_calls.Rejected(status:) ->
      done(audit.Denied, send_reply.rejected(status), None)
    mcp_calls.ServerUnauthorized ->
      done(audit.Denied, send_reply.rejected(401), None)
    mcp_calls.Refused(code:) -> unsent("the hub refused it: " <> code)
    mcp_calls.Failed -> unsent("the gateway failed")
    mcp_calls.NoAnswer -> unsent("the gateway gave no clear answer")
  }
}

pub fn refused(refusal: mcp_calls.Refusal) -> Response {
  case refusal {
    mcp_calls.TryAgain -> reply.problem("try_again", 503)
    mcp_calls.Broken(detail:) -> reply.defect("mcp call: " <> detail)
  }
}

fn entry(
  context: Context,
  person: String,
  call: Call,
  name: String,
  outcome: audit.Outcome,
) -> audit.Action {
  let grant = call.grant
  audit.Action(
    actor: audit.Engine,
    on_behalf_of: Some(person),
    name:,
    target: send_record.request_id(grant.turn_id, call.id),
    outcome:,
    facts: dict.from_list([
      #("turn_id", audit.Code(grant.turn_id)),
      #("tool", audit.Code(call.tool)),
      // Under which level nobody was asked.
      #("autonomy", audit.Code(autonomy.text(context.autonomy))),
    ]),
  )
}

pub fn unstored(failure: storage.Failure) -> mcp_calls.Refusal {
  case failure {
    storage.Unavailable -> mcp_calls.TryAgain
    storage.Constraint(name:) -> mcp_calls.Broken(name)
    storage.Defect(detail:) -> mcp_calls.Broken(detail)
  }
}
