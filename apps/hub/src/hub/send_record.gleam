//// What a send leaves in the action log, and its result. Never the text or the
//// result: the digest that names the send is enough.

import approvals
import audit
import gleam/bit_array
import gleam/crypto
import gleam/dict
import gleam/int
import gleam/option.{Some}
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context}
import hub/record
import identity
import storage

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
  use tx <- storage.transaction(context.db, unavailable)
  use _ <- result.try(approvals.store_result(tx, turn_id, call_id, value))
  audit.record_action(tx, entry) |> result.map_error(unavailable)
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
