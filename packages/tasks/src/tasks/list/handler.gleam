//// Slice: read the tasks of one board.

import gleam/result
import pog.{type Connection} as _
import tasks/checks
import tasks/domain
import tasks/failure
import tasks/list/postgres

/// A board that nobody has used is empty, not an error.
pub fn handle(
  database: Connection,
  board_id: String,
  full full: Bool,
) -> Result(List(domain.Task), failure.Error) {
  use _ <- result.try(
    checks.check_identifier(board_id, "board_id")
    |> result.map_error(failure.Refused),
  )
  postgres.list(database, board_id, full)
}
