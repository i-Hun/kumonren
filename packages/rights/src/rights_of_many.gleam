//// Public entry for the owners of many conversations and the scopes of many
//// people, each in one query. Nobody's right to ask is checked.

import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import rights/domain
import rights/list_roles/postgres as list_roles
import rights/list_scopes/postgres as list_scopes
import rights/list_sessions/postgres as list_sessions

/// The rights could not be read now.
pub type Unread {
  Unread
}

/// The person and the team scope of each session, none for a personal one. A
/// session that nobody started here belongs to `otherwise`.
pub fn owners(
  database: pog.Connection,
  sessions sessions: List(String),
  otherwise otherwise: String,
) -> Result(Dict(String, #(String, Option(String))), Unread) {
  use found <- result.map(
    list_sessions.owners(database, sessions, otherwise)
    |> result.replace_error(Unread),
  )
  dict.from_list({
    use #(session, person, scope) <- list.map(found)
    let team = case scope {
      "" -> None
      _ -> Some(scope)
    }
    #(session, #(person, team))
  })
}

/// What `rights.scopes` answers for `Use`, for each of these people.
pub fn scopes(
  database: pog.Connection,
  people people: List(String),
) -> Result(Dict(String, List(String)), Unread) {
  use held <- result.map(
    list_scopes.held_by_people(database, people)
    |> result.replace_error(Unread),
  )
  dict.from_list({
    use person <- list.map(people)
    let held = dict.get(held, person) |> result.unwrap([])
    #(
      person,
      domain.scopes(person, held, domain.Use) |> list.map(domain.scope_to_text),
    )
  })
}

/// Who may write now in the scope `team/NAME`: its members and leads.
pub fn writers(
  database: pog.Connection,
  team team: String,
) -> Result(List(String), Unread) {
  list_roles.writers(database, team) |> result.replace_error(Unread)
}
