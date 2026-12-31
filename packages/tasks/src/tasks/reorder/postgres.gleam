//// PostgreSQL adapter of the reorder slice.

import audit
import gleam/list
import gleam/result
import pog
import tasks/domain
import tasks/failure
import tasks/persistence
import tasks/postgres as shared
import tasks/reorder/request
import tasks/reorder/sql

/// Check the receipt after taking the board lock and before looking at the
/// current column: a later move must not invalidate a retry.
pub fn reorder(
  database: pog.Connection,
  journal: persistence.Journal,
  request: request.Reorder,
) -> Result(domain.Step, failure.Error) {
  use transaction <- shared.transaction(database)
  use _ <- result.try(shared.lock_board(transaction, request.board_id))
  use earlier <- result.try(
    shared.query(sql.read_request(
      transaction,
      request.board_id,
      request.request_key,
    )),
  )
  case earlier.rows {
    [] -> place(transaction, journal, request)
    [row] ->
      case
        row.task_id == request.task_id
        && row.column_name == request.column
        && row.anchor == request.anchor
        && row.side == request.side
      {
        True -> Ok(domain.AlreadyDone)
        False -> Error(failure.Refused(domain.IdReused))
      }
    _ -> Error(failure.Defect(detail: "expected at most one reorder request"))
  }
}

fn place(
  transaction: pog.Connection,
  journal: persistence.Journal,
  request: request.Reorder,
) -> Result(domain.Step, failure.Error) {
  let request.Reorder(
    board_id:,
    task_id:,
    column:,
    anchor:,
    side:,
    request_key:,
  ) = request
  let statuses = case column {
    "todo" -> ["todo", "ready"]
    _ -> [column]
  }
  use cards <- result.try(
    shared.query(sql.lock_cards(transaction, board_id, task_id, anchor)),
  )
  use _ <- result.try(case cards.rows {
    [task, neighbor] ->
      case
        list.contains(statuses, task.status)
        && list.contains(statuses, neighbor.status)
      {
        True -> Ok(Nil)
        False -> Error(failure.Refused(domain.NotAllowed))
      }
    _ -> Error(failure.Refused(domain.UnknownTask))
  })
  let offset = case side == "before" {
    True -> -1
    False -> 1
  }
  use _ <- result.try(
    shared.query(sql.place_card(
      transaction,
      board_id,
      statuses,
      task_id,
      anchor,
      offset,
    )),
  )
  use _ <- result.try(
    shared.changed(sql.save_request(
      transaction,
      board_id,
      request_key,
      task_id,
      column,
      anchor,
      side,
    )),
  )
  use _ <- result.map(
    shared.record_facts(
      transaction,
      journal,
      "task.reorder",
      board_id,
      task_id,
      [
        #("column", audit.Code(column)),
        #("anchor", audit.Code(anchor)),
        #("side", audit.Code(side)),
      ],
    ),
  )
  domain.Apply
}
