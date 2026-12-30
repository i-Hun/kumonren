//// Slice: an administrator creates a team. It is empty until somebody gets a
//// role in it.

import gleam/result
import rights/create_team/postgres
import rights/domain
import rights/ports
import rights/store

/// `team` is the name without `team/`.
pub type Command {
  Command(team: String, person: String)
}

/// The same person may repeat it; for anybody else the team exists already.
pub fn handle(
  store: store.Store,
  command: Command,
) -> Result(domain.Outcome, ports.StoreError) {
  use team <- result.try(checked(command) |> result.map_error(ports.Refused))
  case store {
    store.Pool(database) -> postgres.create(database, team, command.person)
    store.Within(transaction) ->
      postgres.create_in(transaction, team, command.person)
  }
}

fn checked(command: Command) -> Result(domain.Scope, domain.Refusal) {
  use _ <- result.try(domain.check_person(command.person, "person"))
  domain.team(command.team)
}
