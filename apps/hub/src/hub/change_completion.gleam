//// Completes a standing change from the answers that the turn got for exactly
//// the hub's own two reads. Nothing in the operation comes from the model or
//// the engine.

import change_github
import change_standing
import gleam/option.{Some}
import gleam/result
import hub/change_readback.{type Failure}
import mcp_hub
import pog
import task_changes.{type Binding}

/// What the engine has to read before the hub can complete the change.
pub fn reads(change: Binding) -> List(String) {
  case change.operation, change.standing {
    "", Some(standing) ->
      case change_standing.read(standing) {
        Ok(spec) -> [
          change_standing.tip(spec, spec.base),
          change_standing.tip(spec, branch(change.task)),
        ]
        Error(_) -> []
      }
    _, _ -> []
  }
}

/// `calls` are the ids of the reads of the base and of the task branch.
pub fn operation(
  db: pog.Connection,
  turn: String,
  task: String,
  standing: String,
  calls: #(String, String),
  route: fn(String) -> Result(String, mcp_hub.CallerRefusal),
) -> Result(String, Failure) {
  use spec <- result.try(
    change_standing.read(standing)
    |> result.replace_error(change_readback.Broken),
  )
  let read = fn(id, ref) {
    use answer <- result.try(change_readback.recorded(
      db,
      turn,
      id,
      change_standing.tip(spec, ref),
      route,
    ))
    change_standing.tip_sha(spec, answer)
    |> result.replace_error(change_readback.Denied)
  }
  use start <- result.try(read(calls.0, spec.base))
  use head <- result.try(read(calls.1, branch(task)))
  let operation = change_standing.completed(spec, start, head)
  // The branch has to hold a commit of its own.
  change_github.pin(task, operation)
  |> result.replace(operation)
  |> result.replace_error(change_readback.Denied)
}

fn branch(task: String) -> String {
  change_github.branch_prefix <> change_github.task_key(task)
}
