//// Slice: which teams a person may manage, and whether they may create one.

import gleam/list
import gleam/result
import rights/domain
import rights/ports

pub type Command {
  Command(person: String)
}

pub type Managed {
  /// The teams by name, without `team/`.
  Managed(creates_teams: Bool, teams: List(String))
}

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
    creates_teams: domain.administers(held) == Ok(Nil),
    teams: list.filter_map(teams, fn(team) {
      case team, domain.manages(held, team, known: True) {
        domain.Team(name:), Ok(Nil) -> Ok(name)
        domain.Team(_), Error(_) | domain.Personal(_), _ | domain.Company, _ ->
          Error(Nil)
      }
    }),
  )
}
