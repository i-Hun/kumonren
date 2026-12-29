//// Slice: place one card next to another without changing either status.

import gleam/bool
import gleam/result
import tasks/checks
import tasks/domain
import tasks/ports

pub fn handle(
  store: ports.Store,
  request: ports.Reorder,
) -> Result(domain.Step, ports.StoreError) {
  use _ <- result.try(validate(request) |> result.map_error(ports.Refused))
  store.reorder(request)
}

fn validate(request: ports.Reorder) -> Result(Nil, domain.Refusal) {
  use _ <- result.try(checks.check_task(request.board_id, request.task_id))
  use _ <- result.try(checks.check_identifier(request.anchor, "anchor"))
  use _ <- result.try(checks.check_identifier(
    request.request_key,
    "request_key",
  ))
  use <- bool.guard(
    when: request.task_id == request.anchor,
    return: Error(domain.Invalid("anchor")),
  )
  case request.column {
    "draft"
    | "todo"
    | "running"
    | "blocked"
    | "review"
    | "done"
    | "cancelled" ->
      case request.side {
        "before" | "after" -> Ok(Nil)
        _ -> Error(domain.Invalid("side"))
      }
    _ -> Error(domain.Invalid("column"))
  }
}
