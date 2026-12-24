//// One yes for a list of calls. The person sees every call of the list that
//// needs a yes, and a yes for the list becomes a yes for each of them. From
//// there on each is a call like any other: checked again, sent at most once and
//// recorded.

import approvals
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/gateway
import hub/held_call.{type Call, type Failure, Call}
import hub/send_record
import hub/send_reply
import sessions
import storage
import wisp.{type Response}

pub type Row {
  Row(
    /// Its place in the list, from 1.
    number: Int,
    tool: String,
    arguments: String,
  )
}

/// The id of a call of the list, as the engine makes it.
fn row_id(call: Call, number: Int) -> String {
  call.id <> "/" <> int.to_string(number)
}

/// Asks about the calls that need a yes, and answers `ready` when there is
/// nothing more to ask. The same list again gives the same answer.
pub fn allow(context: Context, call: Call, rows: List(Row)) -> Response {
  use <- bool.lazy_guard(rows == [], send_reply.ready)
  let text =
    list.map(rows, fn(row) {
      int.to_string(row.number) <> ". " <> row.tool <> " " <> row.arguments
    })
    |> string.join("\n")
  let call = Call(..call, arguments: text)
  let id = send_record.request_id(call.grant.turn_id, call.id)
  case approvals.find_question(context.db, id) {
    Error(refusal) -> held_call.failed(held_call.Stored(refusal))
    Ok(found) -> {
      let state = case found {
        Some(question)
          if question.tool == call.tool && question.arguments == text
        -> Some(question.state)
        _ -> None
      }
      let open = fn() { given(context, call, id, rows) }
      use <- bool.lazy_guard(state == Some(approvals.Used), send_reply.ready)
      use <- bool.lazy_guard(state == Some(approvals.Approved), open)
      use _ <- held_call.run(context, call, hides: gateway.hides(text))
      open()
    }
  }
}

fn given(
  context: Context,
  call: Call,
  request_id: String,
  rows: List(Row),
) -> Response {
  let outcome = give(context, call, request_id, rows)
  // The same list was sent twice to us, and the other one was faster.
  let used = Error(held_call.Stored(approvals.AlreadyUsed))
  use <- bool.lazy_guard(outcome == used, send_reply.ready)
  case outcome {
    Ok(Nil) -> send_reply.ready()
    Error(failure) -> held_call.not_begun(context, call, failure)
  }
}

/// The yes for the list becomes one for each call. Stop cannot pass between the
/// lock of the claim and that.
fn give(
  context: Context,
  call: Call,
  request_id: String,
  rows: List(Row),
) -> Result(Nil, Failure) {
  let turn_id = call.grant.turn_id
  use tx <- storage.transaction(context.db, fn(failure) {
    held_call.Stored(send_record.unavailable(failure))
  })
  use _ <- result.try(
    sessions.lock_claim(tx, turn_id, call.grant.claim_number)
    |> result.map_error(held_call.Claim),
  )
  let calls =
    list.map(rows, fn(row) {
      let id = send_record.request_id(turn_id, row_id(call, row.number))
      #(id, row.tool, row.arguments)
    })
  approvals.use_for_list(
    tx,
    request_id,
    turn_id,
    call.tool,
    call.arguments,
    calls,
  )
  |> result.map_error(held_call.Stored)
}
