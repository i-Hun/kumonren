//// Slice: which teams a person may manage, and whether they may create one.

import gleam/list
import gleam/result
import rights/domain
import rights/ports

/// The person who asks about themselves.
pub type Command {
  Command(person: String)
}

/// Whether the person may create a team.
pub type TeamCreation {
  Permitted
  NotPermitted
}

/// What the person may manage at this moment.
pub type Managed {
  Managed(team_creation: TeamCreation, teams: List(domain.Scope))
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
    team_creation: case domain.administers(held) {
      Ok(Nil) -> Permitted
      Error(_) -> NotPermitted
    },
    teams: list.filter(teams, fn(team) {
      domain.manages(held, team, presence: domain.Exists) == Ok(Nil)
    }),
  )
}

/// How the company is managed, for whoever may read it.
pub type Review {
  Review(company: Bool, operates: Bool, teams: List(domain.Scope))
}

/// An administrator, an operator and an auditor read every team, a lead only
/// their own.
pub fn review(
  store: ports.Store,
  command: Command,
) -> Result(Review, ports.StoreError) {
  let Command(person:) = command
  use _ <- result.try(
    domain.check_person(person, "person") |> result.map_error(ports.Refused),
  )
  use held <- result.try(store.held(person))
  use teams <- result.map(store.list_teams())
  Review(
    company: domain.reviews(held),
    operates: domain.operates(held) == Ok(Nil),
    teams: list.filter(teams, fn(team) {
      domain.sees_roles(held, team, presence: domain.Exists) == Ok(Nil)
    }),
  )
}
