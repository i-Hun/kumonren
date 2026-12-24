//// Slice: which teams a person may manage, and whether they may create one.

import gleam/list
import gleam/result
import rights/domain
import rights/ports

/// The person who asks about themselves.
pub type Command {
  Command(person: String)
}

/// What the person may manage at this moment.
pub type Managed {
  Managed(creates_teams: Bool, teams: List(domain.Scope))
}

/// An administrator gets every team, a lead only their own.
pub fn handle(
  store: ports.Store,
  command: Command,
) -> Result(Managed, ports.StoreError) {
  let Command(person:) = command
  use _ <- result.try(
    domain.check_person(person, "person") |> result.map_error(ports.Refused),
  )
  use held <- result.try(store.held(person))
  use teams <- result.map(store.list_teams())
  Managed(
    creates_teams: domain.creates_teams(held) == Ok(Nil),
    teams: list.filter(teams, fn(team) {
      domain.manages(held, team, known: True) == Ok(Nil)
    }),
  )
}
