//// Slice: the conversation that a person calls by this name.

import gleam/option.{type Option, None, Some}
import gleam/result
import pog.{type Connection} as _
import rights/domain
import rights/find_session/postgres
import rights/ports

/// The person and the name that they gave the conversation.
pub type Command {
  /// `team` is the name of the team, none for a personal conversation.
  Command(person: String, name: String, team: Option(String))
}

/// Never starts a conversation. A name that somebody else uses is `NotFound`
/// too.
pub fn handle(
  database: Connection,
  command: Command,
) -> Result(String, ports.StoreError) {
  let Command(person:, name:, team:) = command
  use _ <- result.try(
    domain.check_person(person, "person")
    |> result.try(fn(_) { domain.check_session(name, "name") })
    |> result.map_error(ports.Refused),
  )
  use team <- result.try(case team {
    None -> Ok(None)
    Some(team) ->
      domain.team(team)
      |> result.map(fn(scope) { Some(domain.scope_to_text(scope)) })
      |> result.map_error(ports.Refused)
  })
  postgres.find(database, person, name, team)
}
