//// Without a provider the local user is the only person, so they are the
//// administrator.

import gleam/bool
import gleam/option.{None}
import hub/config.{type Config}
import people
import pog
import rights

pub fn appoint(
  database: pog.Connection,
  config: Config,
) -> Result(Nil, rights.Refusal) {
  use <- bool.guard(config.company != None, Ok(Nil))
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
