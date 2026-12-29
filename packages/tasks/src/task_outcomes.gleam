//// Completion journal for a board. The caller checks access and aggregates
//// these records; worker ids and cycle references are not public statistics.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import task_assignments
import tasks/codec
import tasks/goal_rules
import tasks/outcomes/sql

pub type Completion {
  Completion(
    task_id: String,
    seconds: Int,
    final: task_assignments.Attempted,
    earlier: List(task_assignments.Attempted),
    cycles: List(Cycle),
  )
}

pub type Cycle {
  Cycle(
    claim_no: Int,
    session_id: String,
    sequence: Option(Int),
    turn_id: Option(String),
  )
}

/// Tasks completed in the given UTC calendar month (`YYYY-MM`). Each task
/// carries its attempts and goal cycles oldest first, without results or notes.
pub fn read(
  database: pog.Connection,
  board_id: String,
  month: String,
) -> Result(List(Completion), storage.Failure) {
  use returned <- result.try(
    sql.list_completions(database, board_id, month)
    |> result.map_error(storage.failure),
  )
  list.try_fold(returned.rows, [], collect)
}

fn collect(
  completions: List(Completion),
  row: sql.ListCompletionsRow,
) -> Result(List(Completion), storage.Failure) {
  case completions {
    [task, ..rest] if task.task_id == row.task_id -> {
      use updated <- result.map(case row.is_cycle {
        True -> {
          let cycle =
            Cycle(
              claim_no: row.claim_no,
              session_id: row.session_id,
              sequence: goal_rules.positive(row.message_sequence),
              turn_id: goal_rules.present(row.turn_id),
            )
          Ok(Completion(..task, cycles: [cycle, ..task.cycles]))
        }
        False -> {
          use earlier <- result.map(attempt(row))
          Completion(..task, earlier: [earlier, ..task.earlier])
        }
      })
      [updated, ..rest]
    }
    _ -> {
      use final <- result.map(attempt(row))
      [Completion(row.task_id, row.seconds, final, [], []), ..completions]
    }
  }
}

fn attempt(
  row: sql.ListCompletionsRow,
) -> Result(task_assignments.Attempted, storage.Failure) {
  use answer <- result.map(case row.owner_answer {
    "" -> Ok(None)
    text ->
      codec.answer_from_text(text)
      |> result.map(fn(answer) { Some(task_assignments.answer(answer)) })
      |> result.replace_error(storage.Defect("unknown claim answer"))
  })
  task_assignments.Attempted(
    row.claim_no,
    row.worker_id,
    None,
    None,
    None,
    answer,
    goal_rules.present(row.model),
    goal_rules.present(row.verification_turn),
    goal_rules.present(row.review_turn),
  )
}
