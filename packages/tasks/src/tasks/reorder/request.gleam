import gleam/bool
import gleam/result
import tasks/checks
import tasks/domain

/// A relative position in the column that the caller saw.
pub type Reorder {
  Reorder(
    board_id: String,
    task_id: String,
    column: String,
    anchor: String,
    side: String,
    request_key: String,
  )
}

pub fn validate(request: Reorder) -> Result(Nil, domain.Refusal) {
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
