//// Slice: find what one assignee runs, on every board.

import gleam/option.{Some}
import gleam/result
import tasks/checks
import tasks/ports

/// Board and task ids of all boards, so the caller checks who may see them.
pub fn handle(
  store: ports.Store,
  assignee: String,
) -> Result(List(#(String, String)), ports.StoreError) {
  use _ <- result.try(
    checks.check_assignee(Some(assignee)) |> result.map_error(ports.Refused),
  )
  store.running(assignee)
}
