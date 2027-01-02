//// Who is and who was in a team, for the people of this team.

import gleam/list
import gleam/result
import pog
import rights/list_members/handler
import rights/ports

pub type Member {
  Member(
    person: String,
    /// False for somebody who left: the work of the team still names them.
    current: Bool,
  )
}

pub type Refusal {
  /// There is no such team, or the reader is not in it.
  NotFound
  TryAgain
  Failed(detail: String)
}

pub fn read(
  database: pog.Connection,
  team team: String,
  reader reader: String,
) -> Result(List(Member), Refusal) {
  handler.handle(database, handler.Command(team:, reader:))
  |> result.map(list.map(_, fn(member) { Member(member.0, member.1) }))
  |> result.map_error(fn(error) {
    case error {
      ports.Refused(_) -> NotFound
      ports.StoreUnavailable -> TryAgain
      ports.StoreDefect(detail:) -> Failed(detail:)
    }
  })
}
