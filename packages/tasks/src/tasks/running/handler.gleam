//// Slice: find what one assignee runs, on every board.

import gleam/option.{type Option, Some}
import gleam/result
import pog.{type Connection} as _
import tasks/checks
import tasks/failure
import tasks/running/postgres

/// Board, task and turn ids of all boards, so the caller checks who may see them.
pub fn handle(
  database: Connection,
  assignee: String,
  lease_seconds: Int,
  goals: Bool,
) -> Result(List(#(String, String, Option(String))), failure.Error) {
  use _ <- result.try(
    checks.check_assignee(Some(assignee)) |> result.map_error(failure.Refused),
  )
  postgres.running(database, assignee, lease_seconds, goals)
}
