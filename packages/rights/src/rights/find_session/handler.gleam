//// Slice: the conversation that a person calls by this name.

import gleam/option.{type Option, None, Some}
import gleam/result
import rights/domain
import rights/ports

pub type Command {
  /// `team` is the name of the team, none for a personal conversation.
  Command(person: String, name: String, team: Option(String))
}

pub fn handle(
  store: ports.Store,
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
  store.find_session(person, name, team)
}
