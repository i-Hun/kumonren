//// Whether the output of a team may go to a thread destination now, for this
//// person. It is asked before the output is queued and before every call that
//// sends some of it.

import gleam/option.{type Option, None, Some}
import hub/context.{type Context}
import mattermost_destinations.{type Destination} as destinations
import rights

/// Nobody could say; it is worth another try.
pub type NotChecked {
  NotChecked
}

/// `None` when it may not: the destination is gone or of another team, or the
/// person is not active or not a member of the team.
pub fn allowed(
  context: Context,
  person_id person_id: String,
  team team: String,
  id id: String,
) -> Result(Option(Destination), NotChecked) {
  case destinations.find(context.database, id) {
    Error(_) -> Error(NotChecked)
    Ok(Some(destination)) if destination.team == team ->
      case context.is_active(person_id) {
        Error(_) -> Error(NotChecked)
        Ok(False) -> Ok(None)
        Ok(True) ->
          case context.conversations.may_use(person_id, "team/" <> team) {
            Ok(_) -> Ok(Some(destination))
            Error(rights.TryAgain) -> Error(NotChecked)
            Error(rights.NotFound)
            | Error(rights.Denied)
            | Error(rights.Invalid(..))
            | Error(rights.TeamExists)
            | Error(rights.RoleChanged)
            | Error(rights.LastAdministrator)
            | Error(rights.AdministratorExists)
            | Error(rights.Failed(..)) -> Ok(None)
          }
      }
    Ok(_) -> Ok(None)
  }
}
