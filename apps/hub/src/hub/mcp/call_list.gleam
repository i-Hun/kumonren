//// One yes for a list of calls. The person sees every call of the list that
//// needs a yes, and a yes for the list becomes a yes for each of them. From
//// there on each is a call like any other: checked again, sent at most once and
//// recorded. Which calls need a yes is written down when the list first comes.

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
import hub/mcp/free_call
import hub/reply
import hub/send_record
import hub/send_reply
import mcp_calls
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

const changed_text =
  "not done: the file has changed since this list first came, and some of its calls may have been made. Check what happened before you make a new list"

/// The id of a call of the list, as the engine makes it.
pub fn row_id(call: Call, number: Int) -> String {
  call.id <> "/" <> int.to_string(number)
}

/// Goes on with a list that came before, whatever its tools ask now.
pub fn settled(
  context: Context,
  call: Call,
  rows: List(Row),
  otherwise: fn() -> Response,
) -> Response {
  let earlier =
    mcp_calls.find_call(
      context.db,
      turn_id: call.grant.turn_id,
      call_id: call.id,
      tool: call.tool,
      arguments: call.arguments,
    )
  case earlier {
    Ok(mcp_calls.New) -> otherwise()
    Ok(mcp_calls.Finished(result:)) -> {
      let numbers = string.split(result, ",")
      list.filter(rows, fn(row) {
        list.contains(numbers, int.to_string(row.number))
      })
      |> allow(context, call, _)
    }
    Ok(mcp_calls.Reused) ->
      held_call.refuse(context, call, "reused_call_id", changed_text)
    Ok(mcp_calls.Unfinished) | Ok(mcp_calls.TooMany) ->
      reply.defect("a list without its questions")
    Error(refusal) -> free_call.refused(refusal)
  }
}

/// Writes down which calls of a new list the person is asked about, and asks.
pub fn settle(
  context: Context,
  call: Call,
  rows: List(Row),
  asking: List(Row),
) -> Response {
  let Call(grant:, id: call_id, tool:, arguments:) = call
  let turn_id = grant.turn_id
  use <- all_seen(context, call, asking)
  let kept = {
    use tx <- storage.transaction(context.db, free_call.unstored)
    use earlier <- result.try(mcp_calls.start_call(
      tx,
      turn_id:,
      call_id:,
      tool:,
      arguments:,
      session_id: grant.session_id,
      address: None,
      limit: None,
    ))
    // The same list was sent twice to us, and the other one was faster.
    use <- bool.guard(earlier != mcp_calls.New, Ok(Nil))
    list.map(asking, fn(row) { int.to_string(row.number) })
    |> string.join(",")
    |> mcp_calls.finish_call(tx, turn_id:, call_id:, result: _)
  }
  case kept {
    Error(refusal) -> free_call.refused(refusal)
    Ok(Nil) -> {
      use <- settled(context, call, rows)
      reply.defect("a list without a record")
    }
  }
}

fn all_seen(
  context: Context,
  call: Call,
  rows: List(Row),
  next: fn() -> Response,
) -> Response {
  case list.find(rows, fn(row) { gateway.hides(row.arguments) }) {
    Error(Nil) -> next()
    Ok(row) ->
      held_call.refuse(
        context,
        call,
        "hidden_characters",
        "not done: call "
          <> int.to_string(row.number)
          <> " holds invisible or direction-changing characters, and the person could not see what they allow",
      )
  }
}

/// The tools in the text that the person sees.
pub fn tools(text: String) -> List(String) {
  string.split(text, "\n")
  |> list.filter_map(fn(line) {
    case string.split(line, " ") {
      [_, tool, ..] -> Ok(tool)
      _ -> Error(Nil)
    }
  })
  |> list.unique
}

/// Asks about the calls that need a yes, and answers `ready` when there is
/// nothing more to ask. The same list again gives the same answer.
fn allow(context: Context, call: Call, rows: List(Row)) -> Response {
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
    sessions.lock_claim(
      tx,
      call.grant.session_id,
      turn_id,
      call.grant.claim_number,
    )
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
