//// Shut-out by command, administrator or directory ends program keys and
//// machine registrations. Letting the person in again brings none back.

import api_keys
import audit
import gleam/dict
import gleam/list
import gleam/option.{Some}
import gleam/result
import pog
import session_machines
import storage
import webhooks

/// Revocation, switching off notifications and recording the action go together.
pub type Unrevoked {
  Keys(api_keys.Trouble)
  NotStored(storage.Failure)
}

/// In the transaction that shuts the person out. `by` is who the log names.
pub fn revoke_of(
  transaction: pog.Connection,
  person_id: String,
  by by: audit.Actor,
) -> Result(Nil, Unrevoked) {
  use Nil <- result.try(
    session_machines.revoke_of(transaction, person_id)
    |> result.map_error(NotStored),
  )
  // Their own address too: nothing of theirs is told to a program any more.
  use Nil <- result.try(
    webhooks.turn_off(transaction, owner: webhooks.person_owner(person_id))
    |> result.map_error(NotStored),
  )
  use revoked <- result.try(
    api_keys.revoke_of(transaction, owner: api_keys.Person(person_id))
    |> result.map_error(Keys),
  )
  use id <- list.try_each(revoked)
  use Nil <- result.try(
    webhooks.turn_off(transaction, owner: id) |> result.map_error(NotStored),
  )
  // Not `record.action`: the context of the hub ends keys too, and that module
  // needs the context.
  let entry =
    audit.Action(
      actor: by,
      on_behalf_of: Some(person_id),
      name: "key.revoked",
      target: "key/" <> id,
      outcome: audit.Allowed,
      facts: dict.new(),
    )
  audit.record_action(transaction, entry) |> result.map_error(NotStored)
}
