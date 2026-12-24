//// This module contains the code to run the sql queries defined in
//// `./src/tasks/list/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `list_tasks` query
/// defined in `./src/tasks/list/sql/list_tasks.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListTasksRow {
  ListTasksRow(
    task_id: String,
    title: String,
    body: String,
    review_required: Bool,
    status: String,
    claim_no: Int,
    assignee: Option(String),
    assignment_no: Int,
    block_reason: Option(String),
    block_note: Option(String),
    parents: List(String),
  )
}

/// The tasks of one board: unfinished ones first, in the order of creation, then
/// done and cancelled ones, newest first. At most 100 rows.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_tasks(
  db: pog.Connection,
  task_board_id: String,
) -> Result(pog.Returned(ListTasksRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    use title <- decode.field(1, decode.string)
    use body <- decode.field(2, decode.string)
    use review_required <- decode.field(3, decode.bool)
    use status <- decode.field(4, decode.string)
    use claim_no <- decode.field(5, decode.int)
    use assignee <- decode.field(6, decode.optional(decode.string))
    use assignment_no <- decode.field(7, decode.int)
    use block_reason <- decode.field(8, decode.optional(decode.string))
    use block_note <- decode.field(9, decode.optional(decode.string))
    use parents <- decode.field(10, decode.list(decode.string))
    decode.success(ListTasksRow(
      task_id:,
      title:,
      body:,
      review_required:,
      status:,
      claim_no:,
      assignee:,
      assignment_no:,
      block_reason:,
      block_note:,
      parents:,
    ))
  }

  "-- The tasks of one board: unfinished ones first, in the order of creation, then
-- done and cancelled ones, newest first. At most 100 rows.
select
  task.task_id,
  task.title,
  task.body,
  task.review_required,
  task.status,
  task.claim_no,
  task.assignee,
  task.assignment_no,
  task.block_reason,
  task.block_note,
  array(
    select link.parent_id
    from tasks.link as link
    where link.child_id = task.task_id
    order by link.parent_id
  ) as parents
from tasks.task as task
where task.board_id = $1
order by
  task.status in ('done', 'cancelled'),
  case when task.status not in ('done', 'cancelled') then task.created_at end,
  task.created_at desc,
  task.task_id
limit 100;
"
  |> pog.query
  |> pog.parameter(pog.text(task_board_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
