//// This module contains the code to run the sql queries defined in
//// `./src/tasks/attempts/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `list_attempts` query
/// defined in `./src/tasks/attempts/sql/list_attempts.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListAttemptsRow {
  ListAttemptsRow(
    claim_no: Option(Int),
    worker_id: Option(String),
    result: Option(String),
    note: Option(String),
    owner_answer: Option(String),
  )
}

/// No row: the board has no such task. A task without an attempt gives one row
/// without a claim.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_attempts(
  db: pog.Connection,
  task_board_id: String,
  task_id: String,
) -> Result(pog.Returned(ListAttemptsRow), pog.QueryError) {
  let decoder = {
    use claim_no <- decode.field(0, decode.optional(decode.int))
    use worker_id <- decode.field(1, decode.optional(decode.string))
    use result <- decode.field(2, decode.optional(decode.string))
    use note <- decode.field(3, decode.optional(decode.string))
    use owner_answer <- decode.field(4, decode.optional(decode.string))
    decode.success(ListAttemptsRow(
      claim_no:,
      worker_id:,
      result:,
      note:,
      owner_answer:,
    ))
  }

  "-- No row: the board has no such task. A task without an attempt gives one row
-- without a claim.
select
  claim.claim_no,
  claim.worker_id,
  claim.result,
  claim.note,
  claim.owner_answer
from tasks.task as task
left join tasks.claim as claim on claim.task_id = task.task_id
where task.board_id = $1 and task.task_id = $2
order by claim.claim_no;
"
  |> pog.query
  |> pog.parameter(pog.text(task_board_id))
  |> pog.parameter(pog.text(task_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
