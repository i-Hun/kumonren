//// The action log entry of what the hub does to a sandbox without being asked.

import audit
import gleam/option.{Some}
import gleam/result
import gleam/string
import hub/person_answers
import hub/record
import pog
import rights
import storage

/// For the owner of the session of the turn.
pub fn done(
  transaction: pog.Connection,
  name: String,
  session_id: String,
  turn_id: String,
) -> Result(Nil, storage.Failure) {
  use owner <- result.try(
    rights.session_owner(rights.in_transaction(transaction), session_id:)
    |> person_answers.or_local
    |> result.map_error(fn(refusal) {
      case refusal {
        rights.TryAgain -> storage.Unavailable
        rights.Invalid(_)
        | rights.NotFound
        | rights.Denied
        | rights.TeamExists
        | rights.RoleChanged
        | rights.LastAdministrator
        | rights.AdministratorExists
        | rights.Failed(_) -> storage.Defect(string.inspect(refusal))
      }
    }),
  )
  audit.record_action(
    transaction,
    record.action(
      audit.Installation,
      Some(owner),
      name,
      "turn/" <> turn_id,
      audit.Done,
    ),
  )
}
