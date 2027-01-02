//// Slice: the people of a team, for its members. The other people of the
//// company and the history of the roles stay with whoever manages the team.

import gleam/result
import pog.{type Connection} as _
import rights/domain
import rights/list_members/postgres
import rights/ports

/// `reader` is who asks, `team` the name without `team/`.
pub type Command {
  Command(team: String, reader: String)
}

/// The ids, each with whether the person is in the team now. Whoever is not in
/// it learns no more than that it may not exist.
pub fn handle(
  database: Connection,
  command: Command,
) -> Result(List(#(String, Bool)), ports.StoreError) {
  let Command(team:, reader:) = command
  use scope <- result.try(
    domain.team(team) |> result.replace_error(ports.Refused(domain.NotFound)),
  )
  use held <- result.try(postgres.held(database, reader))
  use Nil <- result.try(
    domain.allows(reader, held, scope, domain.Use)
    |> result.map_error(ports.Refused),
  )
  postgres.list(database, scope)
}
