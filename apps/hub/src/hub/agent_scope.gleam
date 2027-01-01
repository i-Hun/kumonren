//// Catalogue scope names shared by intake and agent resolution.

import gleam/option.{type Option, None, Some}
import gleam/string

pub fn catalogue(scope: String) -> String {
  case scope {
    "person/" <> owner -> "personal/" <> owner
    _ -> scope
  }
}

pub fn is_personal(scope: String) -> Bool {
  string.starts_with(catalogue(scope), "personal/")
}

/// The address of the agent that answers where nobody chose another one, as
/// scope and name: `personal/ID` of a person, `team/NAME` of a team. The scope
/// of a published agent of theirs is that whole address, so the two never meet.
pub fn own(person: String, team: Option(String)) -> #(String, String) {
  case team {
    Some("team/" <> name) -> #(team_scope, name)
    // No other scope is of a team.
    Some(scope) -> #(team_scope, scope)
    None -> #(person_scope, person)
  }
}

pub const person_scope = "personal"

pub const team_scope = "team"
