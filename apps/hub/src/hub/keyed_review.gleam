//// The existing approval is the prepared action. Its send record, created
//// together with the hub's operation hold, is the only permit to dispatch.

import agent_loop
import approval_rules
import approvals
import audit
import gleam/bool
import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import history
import hub/access
import hub/context.{type Context}
import hub/keyed_get.{
  type Checked, type Failure, type Reply, Denied, NeedsHuman, Reply, Unavailable,
}
import hub/keyed_prepared
import hub/keyed_private
import hub/record
import hub/sandbox_record
import hub/send_record
import identity
import pog
import rights.{type SessionRight}
import session_sandboxes
import sessions
import storage

pub type Scope {
  Scope(
    grant: identity.Grant,
    right: SessionRight,
    hosts: Option(List(String)),
    sandbox: String,
    operation: String,
    call_id: String,
  )
}

/// The entry of a request in the action log. It tells a read from a change and
/// from a removal, names the host, and holds nothing of the path, the body or
/// the key. A method that no grant can name is left out, and the caller gives no
/// host of a refused request: they are words of the script.
pub fn entry(
  person: String,
  turn_id: String,
  host: Option(String),
  method: String,
  outcome: audit.Outcome,
) -> audit.Action {
  let effect = case method {
    "GET" | "HEAD" -> [#("effect", audit.Code("read"))]
    "POST" | "PUT" | "PATCH" -> [#("effect", audit.Code("change"))]
    "DELETE" -> [#("effect", audit.Code("removal"))]
    _ -> []
  }
  audit.Action(
    actor: audit.Engine,
    on_behalf_of: Some(person),
    name: "sandbox.keyed_get",
    target: "turn/" <> turn_id,
    outcome:,
    facts: dict.from_list(case host {
      None -> effect
      Some(host) -> [#("host", sandbox_record.host_fact(host)), ..effect]
    }),
  )
}

fn question_id(scope: Scope) -> String {
  send_record.request_id(
    scope.grant.turn_id,
    keyed_prepared.tool <> "/" <> scope.call_id,
  )
}

/// A previously prepared call can never start a new dispatch through the
/// initial callback, even if a more permissive policy takes effect.
pub fn not_prepared(context: Context, scope: Scope) -> Result(Nil, Failure) {
  use found <- result.try(
    approvals.find_question(context.database, question_id(scope))
    |> result.map_error(refusal),
  )
  case found {
    None -> Ok(Nil)
    Some(_) -> Error(Denied)
  }
}

pub fn prepare(
  context: Context,
  scope: Scope,
  request: keyed_get.Request,
) -> Result(Nil, Failure) {
  let grant = scope.grant
  let person = scope.right.person
  use <- bool.guard(person == approval_rules.automatic, Error(Denied))
  use checked <- result.try(keyed_get.check(
    context.keyed_get,
    request,
    scope.right,
    scope.hosts,
  ))
  use pending <- result.try(case request.body {
    None -> Ok(None)
    Some(body) -> {
      use owner <- result.try(
        access.owner(context, grant.session_id)
        |> result.replace_error(Unavailable),
      )
      use <- bool.guard(owner != person, Error(Denied))
      keyed_private.prepare(context, body) |> result.map(Some)
    }
  })
  use arguments <- result.try(keyed_prepared.describe(
    keyed_prepared.Action(
      request,
      scope.sandbox,
      grant.claim_number,
      keyed_get.stamp(checked),
    ),
    option.is_some(pending),
  ))
  use tx, _ <- command(context.database, scope)
  let id = question_id(scope)
  use permission <- result.try(
    approvals.request(
      approvals.requesting(tx),
      mode: approvals.AlwaysAsk,
      request_id: id,
      turn_id: grant.turn_id,
      tool: keyed_prepared.tool,
      arguments:,
      approvers: [person],
      ttl_seconds: context.approval_seconds,
    )
    |> result.map_error(refusal),
  )
  case pending, permission {
    None, approvals.Waiting(_) | None, approvals.Allowed -> Ok(Nil)
    Some(payload), approvals.Waiting(digest) ->
      keyed_private.keep(tx, id, digest, person, payload)
    Some(_), approvals.Allowed -> Error(Denied)
  }
}

pub fn target(context: Context, scope: Scope) -> Result(String, Failure) {
  use tx, _ <- command(context.database, scope)
  use prepared <- result.map(find(tx, context, scope))
  prepared.host
}

pub fn resume(
  context: Context,
  scope: Scope,
  host: String,
) -> Result(Reply, Failure) {
  // The hub, not a launcher connection, owns the hold and the result.
  use <- keyed_get.owned
  use ready <- result.try(reserve(context, scope, host))
  case ready {
    Recorded(answer) -> Ok(answer)
    Reserved(id, checked, method) -> {
      let answer =
        keyed_get.bounded(12_000, fn() {
          keyed_get.send_checked(context.keyed_get, checked)
        })
      let turn = scope.grant.turn_id
      let entry = entry(scope.right.person, turn, Some(host), method, _)
      let kept = case answer {
        Ok(answer) ->
          send_record.store_result(
            context,
            turn,
            scope.call_id,
            output(answer),
            entry(audit.Allowed),
          )
          |> result.replace(answer)
          |> result.map_error(refusal)
        Error(failure) -> {
          record.keep(
            context,
            entry(case failure {
              Denied | NeedsHuman -> audit.Denied
              Unavailable -> audit.Unconfirmed
            }),
          )
          Error(failure)
        }
      }
      keyed_get.finish(context.database, id, kept)
    }
  }
}

type Ready {
  Recorded(Reply)
  Reserved(hold: String, checked: Checked, method: String)
}

fn reserve(
  context: Context,
  scope: Scope,
  host: String,
) -> Result(Ready, Failure) {
  let grant = scope.grant
  use tx, id <- command(context.database, scope)
  use prepared <- result.try(find(tx, context, scope))
  use <- bool.guard(prepared.host != host, Error(Denied))
  let question = prepared.question
  case question.state {
    approvals.Open -> Error(NeedsHuman)
    approvals.Denial | approvals.Withdrawn | approvals.Lapsed -> Error(Denied)
    approvals.Used -> recorded(tx, scope, question.request_id)
    approvals.Approved -> {
      use hold <- result.try(
        session_sandboxes.hold_locked(
          tx,
          id,
          scope.sandbox,
          grant.turn_id,
          grant.session_id,
          grant.claim_number,
        )
        |> result.replace_error(Unavailable)
        |> result.try(option.to_result(_, Denied)),
      )
      use checked <- result.try(
        case keyed_prepared.is_private(question.arguments) {
          False -> Ok(prepared.checked)
          True ->
            keyed_private.for_send(tx, context, question, scope.right.person)
            |> result.try(keyed_get.reviewed_body(prepared.checked, _))
        },
      )
      use _ <- result.try(
        approvals.use_for_send(
          tx,
          question.request_id,
          grant.turn_id,
          scope.call_id,
          keyed_prepared.tool,
          question.arguments,
        )
        |> result.map_error(refusal),
      )
      Ok(Reserved(hold, checked, prepared.method))
    }
  }
}

fn recorded(
  tx: pog.Connection,
  scope: Scope,
  request_id: String,
) -> Result(Ready, Failure) {
  use found <- result.try(
    approvals.find_send(tx, scope.grant.turn_id, scope.call_id)
    |> result.map_error(refusal),
  )
  case found {
    Some(approvals.Send(id, Some(text))) if id == request_id -> {
      let #(status, body) = case string.split_once(text, "\n") {
        Ok(#(status, body)) -> #(status, Some(body))
        Error(Nil) -> #(text, None)
      }
      int.parse(status)
      |> result.map(fn(status) { Recorded(Reply(status, body)) })
      |> result.replace_error(Unavailable)
    }
    Some(approvals.Send(..)) | None -> Error(Unavailable)
  }
}

pub fn output(answer: Reply) -> String {
  let status = int.to_string(answer.status)
  case answer.body {
    None -> status
    Some(text) -> status <> "\n" <> text
  }
}

type Prepared {
  Prepared(
    question: approvals.Question,
    host: String,
    method: String,
    checked: Checked,
  )
}

fn find(
  tx: pog.Connection,
  context: Context,
  scope: Scope,
) -> Result(Prepared, Failure) {
  let grant = scope.grant
  use found <- result.try(
    approvals.find_question(tx, question_id(scope)) |> result.map_error(refusal),
  )
  use question <- result.try(option.to_result(found, Denied))
  use <- bool.guard(
    question.turn_id != grant.turn_id || question.tool != keyed_prepared.tool,
    Error(Denied),
  )
  use action <- result.try(keyed_prepared.read(question.arguments))
  use <- bool.guard(
    action.sandbox != scope.sandbox || action.claim >= grant.claim_number,
    Error(Denied),
  )
  use checked <- result.try(keyed_get.check(
    context.keyed_get,
    action.request,
    scope.right,
    scope.hosts,
  ))
  use <- bool.guard(keyed_get.stamp(checked) != action.stamp, Error(Denied))
  let request = action.request
  Ok(Prepared(question, request.host, request.method, checked))
}

fn command(
  database: pog.Connection,
  scope: Scope,
  work: fn(pog.Connection, String) -> Result(value, Failure),
) -> Result(value, Failure) {
  let grant = scope.grant
  use tx <- storage.transaction(database, fn(_) { Unavailable })
  use _ <- result.try(
    sessions.lock_claim(tx, grant.session_id, grant.turn_id, grant.claim_number)
    |> result.map_error(fn(reason) {
      case reason == sessions.TryAgain {
        True -> Unavailable
        False -> Denied
      }
    }),
  )
  use locked <- result.try(
    session_sandboxes.lock_command(
      tx,
      scope.operation,
      scope.sandbox,
      grant.turn_id,
      grant.claim_number,
    )
    |> result.replace_error(Unavailable),
  )
  use id <- result.try(option.to_result(locked, Denied))
  use calls <- result.try(
    history.started_tools(tx, grant.turn_id)
    |> result.replace_error(Unavailable),
  )
  let foreground =
    list.any(calls, fn(entry) {
      let call = entry.0
      call.id == scope.call_id
      && option.is_some(
        agent_loop.keyed_command(agent_loop.tool_call(
          id: call.id,
          name: call.name,
          arguments: call.arguments,
        )),
      )
    })
  use <- bool.guard(!foreground, Error(Denied))
  work(tx, id)
}

fn refusal(reason: approvals.Refusal) -> Failure {
  case reason {
    approvals.TryAgain | approvals.Failed(_) -> Unavailable
    approvals.Invalid(_)
    | approvals.DeniedByMode
    | approvals.RequestIdReused
    | approvals.UnknownRequest
    | approvals.NotAnApprover
    | approvals.ApprovalStale
    | approvals.Cancelled
    | approvals.AlreadyUsed
    | approvals.AlreadyDecided
    | approvals.Expired
    | approvals.Denied
    | approvals.NotDecided -> Denied
  }
}
