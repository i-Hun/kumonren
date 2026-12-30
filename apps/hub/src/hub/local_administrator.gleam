//// Without a provider the local user is the only person, so they are the
//// administrator. With one they are none, but in an emergency.

import gleam/bool
import gleam/option.{None}
import hub/config.{type Config}
import hub/emergency
import people
import pog
import rights

pub fn appoint(
  database: pog.Connection,
  config: Config,
) -> Result(Nil, rights.Refusal) {
  use <- bool.lazy_guard(config.company != None, fn() {
    emergency.withdraw_left_over(database)
  })
  let person = people.local_user.id
  case rights.first_administrator(rights.postgres(database), person:) {
    // Whoever is one already has appointed others or not.
    Ok(_) | Error(rights.AdministratorExists) -> Ok(Nil)
    Error(rights.Invalid(_) as refusal)
    | Error(rights.NotFound as refusal)
    | Error(rights.Denied as refusal)
    | Error(rights.TeamExists as refusal)
    | Error(rights.RoleChanged as refusal)
    | Error(rights.LastAdministrator as refusal)
    | Error(rights.TryAgain as refusal)
    | Error(rights.Failed(_) as refusal) -> Error(refusal)
  }
}
