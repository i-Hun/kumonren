//// The engine routes of the `send` tool (ADR-0051): ask, look up or send once,
//// and put a turn to wait. No transaction spans the call of the receiver.

import approvals
import audit
import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/answer
import hub/context.{type Context} as hub
import hub/gateway.{type Gateway}
import hub/reply
import hub/send_delivery
import hub/send_record
import hub/turn_access
import identity
import sessions
import storage
import usage
import wisp.{type Request, type Response}

pub const tool = "send"

const denied_text = "not sent: the person denied this call"

const expired_text = "not sent: the deadline of the question passed"

const cancelled_text = "not sent: the question was taken back"

const rights_text = "not sent: the right to do this is gone"

const budget_text = "not sent: the budget is used up"

const reused_text =
  "not sent: this call was made before with other arguments. Make a new call"

const hidden_text =
  "not sent: the text holds invisible or direction-changing characters, and the person could not see what they allow"

/// Bytes of a call id: it is a key of the send record.
const call_id_limit = 256

const arguments_text =
  "not sent: the arguments must be an object with the string \"text\" alone"

const unknown_text =
  "outcome unknown: it may or may not have been sent, and it will not be sent again. To try again make a new call: the person is asked again"

type Call {
  Call(grant: identity.Grant, id: String, arguments: String)
}

/// The tools of a grant: `send` only when there is a receiver.
pub fn granted(context: Context, tools: List(String)) -> List(String) {
  case context.send {
    Some(_) -> list.append(tools, [tool])
    None -> tools
  }
}

pub fn handle(request: Request, context: Context, turn_id: String) -> Response {
  use _ <- turn_access.require_turn(request, context, turn_id)
  use _ <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  use grant <- turn_access.require_turn(request, context, turn_id)
  let decoder = {
    use call_id <- decode.field("call_id", decode.string)
    use name <- decode.field("tool", decode.string)
    use arguments <- decode.field("arguments", decode.string)
    decode.success(#(call_id, name, arguments))
  }
  case decode.run(body, decoder) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(call_id, name, arguments)) -> {
      use <- bool.guard(
        call_id == ""
          || bit_array.byte_size(bit_array.from_string(call_id)) > call_id_limit
          || string.contains(call_id, "\u{0000}"),
        reply.problem("invalid_body", 422),
      )
      case context.send, name == tool && list.contains(grant.tools, name) {
        Some(gateway), True -> {
          use <- holding(context, grant)
          let call = Call(grant:, id: call_id, arguments:)
          run(context, gateway, call)
        }
        _, _ -> {
          turn_access.tool_refused(context, grant)
          reply.problem("tool_denied", 403)
        }
      }
    }
  }
}

/// Stores the deadline of the open question, if there still is one, and ends
/// the claim.
pub fn wait(request: Request, context: Context, turn_id: String) -> Response {
  use grant <- turn_access.require_turn(request, context, turn_id)
  use _ <- turn_access.require_key(request)
  let done = {
    use tx <- storage.transaction(context.db, fn(failure) {
      Stored(send_record.unavailable(failure))
    })
    // The session and the turn are locked before the question is read.
    use _ <- result.try(
      sessions.lock_claim(tx, turn_id, grant.claim_number)
      |> result.map_error(Claim),
    )
    use question <- result.try(
      approvals.open_question(tx, turn_id) |> result.map_error(Stored),
    )
    let until = option.map(question, fn(question) { question.expires_at })
    sessions.wait_claim(tx, turn_id, grant.claim_number, until)
    |> result.map_error(Claim)
  }
  case done {
    Ok(Nil) -> reply.ok([#("state", json.string("released"))], 200)
    Error(failure) -> failed(failure)
  }
}

type Failure {
  Claim(sessions.Refusal)
  Stored(approvals.Refusal)
}

fn failed(failure: Failure) -> Response {
  case failure {
    Claim(refusal) -> reply.refuse(refusal)
    Stored(refusal) -> reply.approvals_failed(refusal)
  }
}

/// Keeps the turn with its engine; the right to act is asked where it matters.
fn holding(
  context: Context,
  grant: identity.Grant,
  next: fn() -> Response,
) -> Response {
  case
    sessions.renew_claim(
      context.turns,
      turn_id: grant.turn_id,
      claim_number: grant.claim_number,
      lease_seconds: context.claim_seconds,
    )
  {
    Ok(Nil) -> next()
    Error(refusal) -> reply.refuse(refusal)
  }
}

fn content(text: String) -> Response {
  reply.ok(
    [#("state", json.string("done")), #("content", json.string(text))],
    200,
  )
}

fn refuse(
  context: Context,
  call: Call,
  reason: String,
  text: String,
) -> Response {
  send_record.refused(context, call.grant, call.id, reason)
  content(text)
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

/// A record is the answer. Without one nothing was sent yet.
fn recorded(
  context: Context,
  call: Call,
  otherwise: fn() -> Response,
) -> Response {
  use record <- read(approvals.find_send(
    context.db,
    call.grant.turn_id,
    call.id,
  ))
  case record {
    Some(approvals.Send(result: Some(result))) -> content(result)
    Some(approvals.Send(result: None)) -> content(unknown_text)
    None -> otherwise()
  }
}

fn run(context: Context, gateway: Gateway, call: Call) -> Response {
  case answer.personal(call.arguments) {
    Error(Nil) -> content(arguments_text)
    Ok(text) -> {
      use <- recorded(context, call)
      use <- bool.lazy_guard(gateway.hides(text), fn() {
        refuse(context, call, "hidden_characters", hidden_text)
      })
      may_work(context, call, fn() { ask(context, gateway, call, text) })
    }
  }
}

fn may_work(context: Context, call: Call, next: fn() -> Response) -> Response {
  case access.may_work(context, call.grant.session_id) {
    Ok(Nil) -> next()
    Error(access.NotActive) -> content(rights_text)
    Error(access.Unknown) -> reply.problem("try_again", 503)
  }
}

/// Asking again finds the same question and keeps its deadline.
fn ask(
  context: Context,
  gateway: Gateway,
  call: Call,
  text: String,
) -> Response {
  case access.owner(context, call.grant.session_id) {
    Error(_) -> reply.problem("try_again", 503)
    Ok(owner) -> {
      let id = send_record.request_id(call.grant.turn_id, call.id)
      let asked =
        approvals.request(
          approvals.postgres(context.db),
          mode: approvals.AlwaysAsk,
          request_id: id,
          turn_id: call.grant.turn_id,
          tool:,
          arguments: call.arguments,
          approvers: [owner],
          ttl_seconds: context.approval_seconds,
        )
      case asked {
        Error(refusal) ->
          case refusal {
            approvals.RequestIdReused ->
              refuse(context, call, "reused_call_id", reused_text)
            approvals.Invalid(_)
            | approvals.DeniedByMode
            | approvals.UnknownRequest
            | approvals.NotAnApprover
            | approvals.ApprovalStale
            | approvals.Cancelled
            | approvals.AlreadyUsed
            | approvals.AlreadyDecided
            | approvals.Expired
            | approvals.Denied
            | approvals.NotDecided
            | approvals.TryAgain
            | approvals.Failed(_) -> reply.approvals_failed(refusal)
          }
        Ok(_) -> answered(context, gateway, call, text, id, owner)
      }
    }
  }
}

fn answered(
  context: Context,
  gateway: Gateway,
  call: Call,
  text: String,
  id: String,
  owner: String,
) -> Response {
  use question <- read(approvals.find_question(context.db, id))
  case option.map(question, fn(question) { question.state }) {
    Some(approvals.Open) -> reply.ok([#("state", json.string("waiting"))], 200)
    Some(approvals.Approved) -> {
      use <- within_budget(context, call)
      send_once(context, gateway, call, text, id, owner)
    }
    Some(approvals.Denial) -> content(denied_text)
    Some(approvals.Lapsed) -> content(expired_text)
    Some(approvals.Withdrawn) -> content(cancelled_text)
    // Another request used the yes since the record was looked up.
    Some(approvals.Used) -> {
      use <- recorded(context, call)
      reply.defect("a used yes without a send record")
    }
    None -> reply.defect("the question is gone")
  }
}

/// The installation budget and the limits of the person and their teams.
fn within_budget(
  context: Context,
  call: Call,
  next: fn() -> Response,
) -> Response {
  case hub.payers(context.db, call.grant.session_id) {
    Error(_) -> reply.problem("try_again", 503)
    Ok(payers) ->
      case
        usage.exhausted(
          context.db,
          account: context.account,
          period: context.period,
          shares: payers,
        )
      {
        Ok(False) -> next()
        Ok(True) -> refuse(context, call, "budget_exhausted", budget_text)
        Error(_) -> reply.problem("try_again", 503)
      }
  }
}

/// Stop cannot pass between the lock of the claim and the record. Only after
/// the commit the receiver is called, once.
fn send_once(
  context: Context,
  gateway: Gateway,
  call: Call,
  text: String,
  id: String,
  owner: String,
) -> Response {
  let turn_id = call.grant.turn_id
  let used = {
    use tx <- storage.transaction(context.db, fn(failure) {
      Stored(send_record.unavailable(failure))
    })
    use _ <- result.try(
      sessions.lock_claim(tx, turn_id, call.grant.claim_number)
      |> result.map_error(Claim),
    )
    use _ <- result.try(
      approvals.use_for_send(tx, id, turn_id, call.id, tool, call.arguments)
      |> result.map_error(Stored),
    )
    audit.record_action(
      tx,
      send_record.entry(
        call.grant.turn_id,
        id,
        owner,
        "send.started",
        audit.Allowed,
      ),
    )
    |> result.map_error(fn(failure) { Stored(send_record.unavailable(failure)) })
  }
  case used {
    Ok(Nil) ->
      send_delivery.deliver(
        context,
        gateway,
        send_delivery.Delivery(
          turn_id:,
          call_id: call.id,
          send_id: id,
          owner:,
          tool:,
          text:,
        ),
      )
      |> result.unwrap(unknown_text)
      |> content
    Error(Claim(refusal)) -> reply.refuse(refusal)
    Error(Stored(refusal)) ->
      case refusal {
        approvals.AlreadyUsed -> {
          use <- recorded(context, call)
          reply.defect("a used yes without a send record")
        }
        approvals.Expired -> content(expired_text)
        approvals.Invalid(_)
        | approvals.DeniedByMode
        | approvals.RequestIdReused
        | approvals.UnknownRequest
        | approvals.NotAnApprover
        | approvals.ApprovalStale
        | approvals.Cancelled
        | approvals.AlreadyDecided
        | approvals.Denied
        | approvals.NotDecided
        | approvals.TryAgain
        | approvals.Failed(_) -> reply.approvals_failed(refusal)
      }
  }
}
