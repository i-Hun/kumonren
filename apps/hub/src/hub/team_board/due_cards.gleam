//// Which running cards of the agent the periodic pass opens. A card whose turn
//// works and whose lease is long is left alone: there can be many.

import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/context.{type Context}
import hub/team_board/shared
import session_activity.{Done, Failed, Running, Stopped, Stopping, Waiting}
import task_assignments
import tasks

/// The board and the task of each, in two queries however many cards run.
pub fn read(
  context: Context,
  store: tasks.Store,
) -> Result(List(#(String, String)), tasks.Refusal) {
  use found <- result.try(task_assignments.running(
    store,
    assignee: shared.agent,
    lease_seconds: shared.lease_seconds,
    goals: False,
  ))
  let turns = list.filter_map(found, fn(card) { option.to_result(card.2, Nil) })
  use phases <- result.map(
    session_activity.phases(context.database, turns)
    |> result.map_error(tasks.failure),
  )
  use #(board_id, task_id, turn) <- list.filter_map(found)
  let phase =
    option.then(turn, fn(id) { dict.get(phases, id) |> option.from_result })
  case phase {
    Some(Running) | Some(Waiting) | Some(Stopping) -> Error(Nil)
    Some(Stopped) | Some(Done) | Some(Failed) | None -> Ok(#(board_id, task_id))
  }
}
