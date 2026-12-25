//// Ends the keys of a person who is shut out, by the command and by the API
//// (ADR-0065). Letting the person in again brings none back.

import api_keys
import audit
import gleam/list
import gleam/option.{Some}
import gleam/result
import hub/record
import pog
import storage
import webhooks

/// Revocation, switching off notifications and recording the action go together.
pub type Unrevoked {
  Keys(api_keys.Trouble)
  NotStored(storage.Failure)
}

/// In the transaction that shuts the person out. `by` is who the log names.
pub fn revoke_of(
  tx: pog.Connection,
  person_id: String,
  by by: audit.Actor,
) -> Result(Nil, Unrevoked) {
  use revoked <- result.try(
    api_keys.revoke_of(tx, owner: api_keys.Person(person_id))
    |> result.map_error(Keys),
  )
  use id <- list.try_each(revoked)
  use Nil <- result.try(
    webhooks.turn_off(tx, key_id: id) |> result.map_error(NotStored),
  )
  let entry =
    record.action(
      by,
      Some(person_id),
      "key.revoked",
      "key/" <> id,
      audit.Allowed,
    )
  audit.record_action(tx, entry) |> result.map_error(NotStored)
}
