//// What a send leaves in the action log, and its result. Never the text or the
//// result: the digest that names the send is enough.

import approvals
import audit
import gleam/dict
import gleam/option.{Some}
import gleam/result
import hub/context.{type Context}
import storage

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
  use tx <- storage.transaction(context.db, unavailable)
  use _ <- result.try(approvals.store_result(tx, turn_id, call_id, value))
  audit.record_action(tx, entry) |> result.map_error(unavailable)
}

pub fn unavailable(failure: storage.Failure) -> approvals.Refusal {
  case failure {
    storage.Unavailable -> approvals.TryAgain
    storage.Constraint(name:) -> approvals.Failed(name)
    storage.Defect(detail:) -> approvals.Failed(detail)
  }
}
