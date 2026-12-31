//// Slice: a person starts a conversation, or goes on with one of theirs.

import gleam/option.{type Option, None, Some}
import gleam/result
import pog.{type Connection} as _
import rights/domain
import rights/open_session/postgres
import rights/ports

/// `new_id` is used only when the person has no conversation of this name.
pub type Command {
  /// `team` is the name of the team, none for a personal conversation.
  Command(person: String, name: String, new_id: String, team: Option(String))
}

/// A repeat gives the same session, also with another `new_id`.
pub fn handle(
  database: Connection,
  command: Command,
) -> Result(String, ports.StoreError) {
  use new <- result.try(checked(command) |> result.map_error(ports.Refused))
  postgres.open(database, new)
}

fn checked(command: Command) -> Result(ports.NewSession, domain.Refusal) {
  let Command(person:, name:, new_id:, team:) = command
  use _ <- result.try(domain.check_person(person, "person"))
  use team <- result.try(case team {
    None -> Ok(None)
    Some(team) ->
      domain.team(team)
      |> result.map(fn(scope) { Some(domain.scope_to_text(scope)) })
  })
  use _ <- result.try(domain.check_session(name, "name"))
  use _ <- result.map(domain.check_session(new_id, "new_id"))
  ports.NewSession(person:, name:, id: new_id, team:)
}
