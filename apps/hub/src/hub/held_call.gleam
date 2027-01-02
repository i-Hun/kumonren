//// Allow one send. No transaction spans the receiver call.

import approvals
import audit
import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/approval_target
import hub/change_dispatch
import hub/claimed_meter
import hub/context.{type Context}
import hub/gateway
import hub/named_approvers
import hub/record
import hub/reply
import hub/send_record
import hub/send_reply
import identity
import pog
import sessions
import turn_progress
import usage
import wisp.{type Response}

const denied_text = "not sent: the person denied this call"

const expired_text = "not sent: the deadline of the question passed"

pub const reused_text =
  "not sent: this call was made before with other arguments. Make a new call"

const hidden_text =
  "not sent: the text holds invisible or direction-changing characters, and the person could not see what they allow"

pub type Call {
  Call(grant: identity.Grant, id: String, tool: String, arguments: String)
}

pub type Allowed {
  Allowed(request_id: String, person: String)
}

pub type Failure {
  Claim(sessions.Refusal)
  Stored(approvals.Refusal)
}

pub type View {
  ShowsAll
  HidesPart
}

pub fn view(arguments: String) -> View {
  case gateway.hides(arguments) {
    True -> HidesPart
    False -> ShowsAll
  }
}

pub fn run(
  context: Context,
  call: Call,
  view view: View,
  send send: fn(Allowed) -> Response,
) -> Response {
  run_asked(context, call, view, [call.tool], send)
}

pub fn run_asked(
  context: Context,
  call: Call,
  view: View,
  asking: List(String),
  send: fn(Allowed) -> Response,
) -> Response {
  use <- recorded(context, call)
  use <- bool.lazy_guard(view == HidesPart, fn() {
    refuse(context, call, "hidden_characters", hidden_text)
  })
  use person <- may_work(context, call.grant)
  let id = send_record.request_id(call.grant.turn_id, call.id)
  let asked =
    named_approvers.ask(
      context,
      request_id: id,
      call_id: call.id,
      grant: call.grant,
      tool: call.tool,
      arguments: call.arguments,
      person:,
      asking:,
    )
  case asked {
    Ok(Nil) -> answered(context, call, Allowed(id, person), send)
    Error(named_approvers.NoCommonApprover) ->
      refuse(
        context,
        call,
        "no_common_approver",
        "not sent: no one person may allow all of these calls",
      )
    Error(named_approvers.Refused(refusal)) ->
      case refusal == approvals.RequestIdReused {
        True -> refuse(context, call, "reused_call_id", reused_text)
        False -> failed(Stored(refusal))
      }
  }
}

pub fn begin(
  context: Context,
  call: Call,
  allowed: Allowed,
) -> Result(Nil, Failure) {
  begin_checked(context, call, allowed, fn(_) { Ok(Nil) })
}

pub fn begin_checked(
  context: Context,
  call: Call,
  allowed: Allowed,
  check: fn(pog.Connection) -> Result(Nil, approvals.Refusal),
) -> Result(Nil, Failure) {
  let Call(grant:, id:, tool:, arguments:) = call
  let fail = fn(failure) { Stored(send_record.unavailable(failure)) }
  use tx <- named_approvers.with_answer(
    context,
    grant,
    id,
    tool,
    arguments,
    Claim,
    Stored,
  )
  use _ <- result.try(check(tx) |> result.map_error(Stored))
  use _ <- result.try(
    change_dispatch.authorize(
      tx,
      grant,
      allowed.person,
      id,
      tool,
      approval_target.shown(arguments),
    )
    |> result.map_error(Stored),
  )
  use _ <- result.try(use_up(tx, call, allowed) |> result.map_error(Stored))
  use fresh <- result.try(case tool {
    "send" ->
      turn_progress.dispatch(tx, grant.turn_id, id, gateway.timeout_ms)
      |> result.map_error(fail)
    _ -> Ok(True)
  })
  use <- bool.guard(!fresh, Error(Stored(approvals.AlreadyUsed)))
  let entry = entry(call, allowed, "send.started", audit.Allowed)
  audit.record_action(tx, entry) |> result.map_error(fail)
}

pub fn close(
  context: Context,
  call: Call,
  allowed: Allowed,
  text: String,
) -> Result(Nil, Failure) {
  use tx <- named_approvers.with_answer(
    context,
    call.grant,
    call.id,
    call.tool,
    call.arguments,
    Claim,
    Stored,
  )
  use _ <- result.try(use_up(tx, call, allowed) |> result.map_error(Stored))
  use _ <- result.try(
    approvals.store_result(tx, call.grant.turn_id, call.id, text)
    |> result.map_error(Stored),
  )
  entry(call, allowed, "send.refused", audit.Denied)
  |> audit.record_action(tx, _)
  |> result.map_error(fn(f) { Stored(send_record.unavailable(f)) })
}

fn use_up(
  transaction: pog.Connection,
  call: Call,
  allowed: Allowed,
) -> Result(Nil, approvals.Refusal) {
  approvals.use_for_send(
    transaction,
    allowed.request_id,
    call.grant.turn_id,
    call.id,
    call.tool,
    call.arguments,
  )
}

pub fn finish(
  context: Context,
  call: Call,
  allowed: Allowed,
  outcome: Option(String),
) -> Response {
  case outcome {
    None -> {
      let event = entry(call, allowed, "send.finished", audit.Unconfirmed)
      record.keep(context, event)
      send_reply.unknown()
    }
    Some(text) -> {
      keep_result(context, call, allowed, text)
      send_reply.done(text)
    }
  }
}

pub fn keep_result(
  context: Context,
  call: Call,
  allowed: Allowed,
  text: String,
) -> Nil {
  let event = entry(call, allowed, "send.finished", audit.Done)
  let stored =
    send_record.store_result(context, call.grant.turn_id, call.id, text, event)
  case stored {
    Ok(Nil) -> Nil
    Error(refusal) ->
      wisp.log_error("send result not saved: " <> string.inspect(refusal))
  }
}

fn entry(
  call: Call,
  allowed: Allowed,
  name: String,
  outcome: audit.Outcome,
) -> audit.Action {
  send_record.entry(
    call.grant.turn_id,
    allowed.request_id,
    allowed.person,
    name,
    outcome,
  )
}

pub fn failed(failure: Failure) -> Response {
  case failure {
    Claim(refusal) -> reply.refuse(refusal)
    Stored(refusal) -> reply.approvals_failed(refusal)
  }
}

pub fn not_begun(context: Context, call: Call, failure: Failure) -> Response {
  let stored = fn(refusal) { failure == Stored(refusal) }
  use <- bool.lazy_guard(stored(approvals.AlreadyUsed), fn() {
    recorded(context, call, fn() {
      reply.defect("a used yes without a send record")
    })
  })
  use <- bool.guard(stored(approvals.Expired), send_reply.done(expired_text))
  use <- bool.lazy_guard(stored(approvals.NotDecided), send_reply.waiting)
  failed(failure)
}

pub fn refuse(
  context: Context,
  call: Call,
  reason: String,
  text: String,
) -> Response {
  send_record.refused(context, call.grant, call.id, reason)
  send_reply.done(text)
}

fn read(
  result: Result(a, approvals.Refusal),
  next: fn(a) -> Response,
) -> Response {
  case result {
    Ok(value) -> next(value)
    Error(refusal) -> failed(Stored(refusal))
  }
}

pub fn asked(
  context: Context,
  call: Call,
  next: fn(Option(String)) -> Response,
) -> Response {
  let id = send_record.request_id(call.grant.turn_id, call.id)
  use question <- read(approvals.find_question(context.database, id))
  case question {
    None -> next(None)
    Some(question) ->
      case
        question.tool == call.tool
        && approval_target.shown(question.arguments) == call.arguments
      {
        True -> next(Some(question.arguments))
        False -> refuse(context, call, "reused_call_id", reused_text)
      }
  }
}

pub fn recorded(
  context: Context,
  call: Call,
  otherwise: fn() -> Response,
) -> Response {
  let turn = call.grant.turn_id
  use record <- read(approvals.find_send(context.database, turn, call.id))
  case record {
    None -> otherwise()
    Some(send) -> {
      let Call(id:, tool:, arguments:, ..) = call
      let matches =
        send_record.matches(context, turn, id, send, tool, arguments)
      use same <- read(matches)
      case same, send.result {
        False, _ -> refuse(context, call, "reused_call_id", reused_text)
        True, None -> send_reply.unknown()
        True, Some(text) -> send_reply.done(text)
      }
    }
  }
}

pub fn may_work(
  context: Context,
  grant: identity.Grant,
  next: fn(String) -> Response,
) -> Response {
  case access.may_work(context, grant.session_id) {
    Ok(right) -> next(right.person)
    Error(access.NotActive) | Error(access.KeyEnded) ->
      send_reply.done("not sent: the right to do this is gone")
    Error(access.Unknown) -> reply.problem("try_again", 503)
  }
}

fn answered(
  context: Context,
  call: Call,
  allowed: Allowed,
  send: fn(Allowed) -> Response,
) -> Response {
  let found = approvals.find_question(context.database, allowed.request_id)
  use question <- read(found)
  case option.map(question, fn(question) { question.state }) {
    Some(approvals.Open) -> send_reply.waiting()
    Some(approvals.Approved) -> {
      use <- within_budget(context, call)
      send(allowed)
    }
    Some(approvals.Denial) -> send_reply.done(denied_text)
    Some(approvals.Lapsed) -> send_reply.done(expired_text)
    Some(approvals.Withdrawn) ->
      send_reply.done("not sent: the question was taken back")
    Some(approvals.Used) -> {
      use <- recorded(context, call)
      reply.defect("a used yes without a send record")
    }
    None -> reply.defect("the question is gone")
  }
}

pub fn within_budget(
  context: Context,
  call: Call,
  next: fn() -> Response,
) -> Response {
  case claimed_meter.payers(context.database, call.grant.session_id) {
    Error(_) -> reply.problem("try_again", 503)
    Ok(payers) ->
      case
        usage.exhausted(
          context.database,
          account: context.account,
          period: context.period,
          shares: payers,
        )
      {
        Ok(False) -> next()
        Ok(True) ->
          refuse(
            context,
            call,
            "budget_exhausted",
            "not sent: the budget is used up",
          )
        Error(_) -> reply.problem("try_again", 503)
      }
  }
}
