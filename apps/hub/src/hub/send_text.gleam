//// A text that may go to the receiver of `send`: with the yes of a person or
//// without a question. Each goes once.

import gleam/bool
import gleam/json
import gleam/option.{type Option, None, Some}
import hub/context.{type Context}
import hub/gateway.{type Gateway}
import hub/held_call.{type Allowed, type Call}
import hub/mcp/approval
import hub/mcp/free_call
import hub/person_calls
import hub/send_record
import hub/turn_access
import mcp_calls
import mcp_hub
import pog
import wisp.{type Response}

/// Only after the commit the receiver is called, once.
pub fn once(
  context: Context,
  gateway: Gateway,
  call: Call,
  text: String,
  allowed: Allowed,
) -> Response {
  case held_call.begin(context, call, allowed) {
    Error(failure) -> held_call.not_begun(context, call, failure)
    Ok(Nil) -> {
      use <- turn_access.require_open_split(context, call.grant)
      let answer = post(gateway, allowed.request_id, text) |> option.from_result
      let response = held_call.finish(context, call, allowed, answer)
      send_record.returned(context.database, call.grant, call.id, "send")
      use <- turn_access.require_open_split(context, call.grant)
      response
    }
  }
}

/// The same without a question. The record comes first here too.
pub fn freely(
  context: Context,
  gateway: Gateway,
  call: Call,
  text: String,
  governed: person_calls.Governed,
) -> Response {
  use <- unasked(
    context,
    call,
    gateway.url,
    gateway.timeout_ms,
    person_calls.sending(governed),
  )
  let id = send_record.request_id(call.grant.turn_id, call.id)
  post(gateway, id, text) |> option.from_result
}

/// Sends once to `place` what nobody was asked about. `deliver` gives none when
/// nobody knows what arrived.
pub fn unasked(
  context: Context,
  call: Call,
  place: String,
  timeout_ms: Int,
  decided: fn(pog.Connection) -> Result(Nil, mcp_calls.Refusal),
  deliver: fn() -> Option(String),
) -> Response {
  use _ <- held_call.may_work(context, call.grant)
  use <- free_call.run(
    context,
    call,
    place:,
    timeout_ms:,
    plan: None,
    address: None,
    limit: None,
    decided:,
  )
  case approval.free(context, call, place, None, fn(_) { Ok(Nil) }) {
    Ok(approval) if approval == mcp_hub.approved -> {
      use <- bool.guard(
        !turn_access.still_holds(context, call.grant),
        mcp_calls.Refused(code: "undecided"),
      )
      let answer = deliver()
      use <- bool.guard(
        !turn_access.still_holds(context, call.grant),
        mcp_calls.NoAnswer,
      )
      case answer {
        Some(text) -> mcp_calls.Answered(text:)
        None -> mcp_calls.NoAnswer
      }
    }
    Ok(_) -> mcp_calls.Refused(code: "already_sent")
    Error(_) -> mcp_calls.Refused(code: "undecided")
  }
}

fn post(
  receiver: Gateway,
  id: String,
  text: String,
) -> Result(String, gateway.SendError) {
  json.object([
    #("tool", json.string("send")),
    #("arguments", json.object([#("text", json.string(text))])),
    #("send_id", json.string(id)),
  ])
  |> json.to_string
  |> receiver.post
}
