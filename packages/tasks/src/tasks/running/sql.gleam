//// This module contains the code to run the sql queries defined in
//// `./src/tasks/running/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `list_running` query
/// defined in `./src/tasks/running/sql/list_running.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListRunningRow {
  ListRunningRow(board_id: String, task_id: String)
}

/// The running tasks of one assignee on every board, oldest first.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_running(
  db: pog.Connection,
  assignee: String,
) -> Result(pog.Returned(ListRunningRow), pog.QueryError) {
  let decoder = {
    use board_id <- decode.field(0, decode.string)
    use task_id <- decode.field(1, decode.string)
    decode.success(ListRunningRow(board_id:, task_id:))
  }

  "-- The running tasks of one assignee on every board, oldest first.
select board_id, task_id
from tasks.task
where status = 'running' and assignee = $1
order by created_at, task_id
limit 100;
"
  |> pog.query
  |> pog.parameter(pog.text(assignee))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
