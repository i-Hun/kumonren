//// What a send leaves in the action log, and its result. Never the text or the
//// result: the digest that names the send is enough.

import approvals
import audit
import gleam/bit_array
import gleam/crypto
import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import history
import hub/access
import hub/context.{type Context}
import hub/record
import hub/reply
import hub/send_reply
import identity
import pog
import sessions
import storage
import turn_progress
import wisp

/// The MCP gateway may be silent before it asks for permission. Reserve
/// this member's window before contacting it, without consuming the yes.
pub fn approved_mcp(
  db: pog.Connection,
  grant: identity.Grant,
  call_id: String,
  timeout_ms: Int,
  run: fn() -> wisp.Response,
) -> wisp.Response {
  let started = {
    use tx <- storage.transaction(db, fn(_) { sessions.TryAgain })
    use _ <- result.try(sessions.lock_claim(
      tx,
      grant.session_id,
      grant.turn_id,
      grant.claim_number,
    ))
    turn_progress.dispatch(tx, grant.turn_id, call_id, timeout_ms)
    |> result.replace_error(sessions.TryAgain)
  }
  case started {
    Error(reason) -> reply.refuse(reason)
    Ok(False) -> send_reply.unknown()
    Ok(True) -> {
      let response = run()
      returned(db, grant, call_id, "mcp")
      response
    }
  }
}

/// Only the original dispatch reaches here, after keeping its receipt.
/// A late reply still belongs to that receipt, not to a successor's clock.
pub fn returned(
  db: pog.Connection,
  grant: identity.Grant,
  call_id: String,
  step: String,
) -> Nil {
  let saved = {
    use tx <- storage.transaction(db, fn(failure) { failure })
    case
      sessions.lock_claim(
        tx,
        grant.session_id,
        grant.turn_id,
        grant.claim_number,
      )
    {
      Ok(_) -> {
        use seconds <- result.try(still_protected(tx, grant.turn_id))
        turn_progress.returned(tx, grant.turn_id, call_id, step, seconds)
      }
      Error(reason) ->
        Error(storage.Defect(
          "cannot checkpoint send: " <> string.inspect(reason),
        ))
    }
  }
  case saved {
    Ok(Nil) -> Nil
    Error(reason) -> wisp.log_warning(string.inspect(reason))
  }
}

/// One run of a `run_script` program: five minutes of work and one call.
pub fn script_seconds() -> Int {
  300 + context.mcp_timeout_ms / 1000
}

/// A program computes between its calls and writes nothing in the journal, so
/// each returned call gives a running one its time again.
fn still_protected(
  tx: pog.Connection,
  turn_id: String,
) -> Result(Int, storage.Failure) {
  use calls <- result.map(
    history.started_tools(tx, turn_id)
    |> result.map_error(fn(reason) {
      case reason == history.TryAgain {
        True -> storage.Unavailable
        False -> storage.Defect("unreadable tool journal")
      }
    }),
  )
  case list.any(calls, fn(call) { { call.0 }.name == "run_script" }) {
    True -> script_seconds()
    False -> 0
  }
}

/// The engine acts on behalf of the person. `name` is what became of the send.
pub fn entry(
  turn_id: String,
  send_id: String,
  owner: String,
  name: String,
  outcome: audit.Outcome,
) -> audit.Action {
  audit.Action(
    actor: audit.Engine,
    on_behalf_of: Some(owner),
    name:,
    target: send_id,
    outcome:,
    facts: dict.from_list([
      #("turn_id", audit.Code(turn_id)),
      #("send_id", audit.Code(send_id)),
    ]),
  )
}

/// The result and its entry, both or neither.
pub fn store_result(
  context: Context,
  turn_id: String,
  call_id: String,
  value: String,
  entry: audit.Action,
) -> Result(Nil, approvals.Refusal) {
  use transaction <- storage.transaction(context.database, unavailable)
  use _ <- result.try(approvals.store_result(
    transaction,
    turn_id,
    call_id,
    value,
  ))
  audit.record_action(transaction, entry) |> result.map_error(unavailable)
}

/// A failure of the database in the words of the approvals.
pub fn unavailable(failure: storage.Failure) -> approvals.Refusal {
  case failure {
    storage.Unavailable -> approvals.TryAgain
    storage.Constraint(name:) -> approvals.Failed(name)
    storage.Defect(detail:) -> approvals.Failed(detail)
  }
}

/// One question for one call: a digest of the turn and the call.
pub fn request_id(turn_id: String, call_id: String) -> String {
  // The length keeps two different pairs from giving the same text.
  let size = bit_array.byte_size(bit_array.from_string(turn_id))
  let parts = int.to_string(size) <> ":" <> turn_id <> call_id
  let hash = crypto.hash(crypto.Sha256, bit_array.from_string(parts))
  "send:" <> string.lowercase(bit_array.base16_encode(hash))
}

/// An id locates a receipt, but only its exact approved action may read it.
pub fn matches(
  context: Context,
  turn: String,
  call: String,
  send: approvals.Send,
  tool: String,
  arguments: String,
) -> Result(Bool, approvals.Refusal) {
  use question <- result.map(approvals.find_question(
    context.database,
    send.request_id,
  ))
  case question {
    Some(q) ->
      send.request_id == request_id(turn, call)
      && q.turn_id == turn
      && q.tool == tool
      && q.arguments == arguments
    None -> False
  }
}

/// A call that the hub does not send. `reason` is a fixed code.
pub fn refused(
  context: Context,
  grant: identity.Grant,
  call_id: String,
  reason: String,
) -> Nil {
  record.keep(
    context,
    audit.Action(
      actor: audit.Engine,
      on_behalf_of: option.from_result(access.owner(context, grant.session_id)),
      name: "send.refused",
      target: request_id(grant.turn_id, call_id),
      outcome: audit.Denied,
      facts: dict.from_list([
        #("turn_id", audit.Code(grant.turn_id)),
        #("reason", audit.Code(reason)),
      ]),
    ),
  )
}
