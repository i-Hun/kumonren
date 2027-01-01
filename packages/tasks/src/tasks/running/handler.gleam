//// Slice: find what one assignee runs, on every board.

import gleam/option.{Some}
import gleam/result
import pog.{type Connection} as _
import tasks/checks
import tasks/failure
import tasks/running/postgres

/// Board and task ids of all boards, so the caller checks who may see them.
pub fn handle(
  database: Connection,
  assignee: String,
  goals: Bool,
) -> Result(List(#(String, String)), failure.Error) {
  use _ <- result.try(
    checks.check_assignee(Some(assignee)) |> result.map_error(failure.Refused),
  )
  postgres.running(database, assignee, goals)
}
