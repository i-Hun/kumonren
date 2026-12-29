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
    card_model: Option(String),
    chat_model: Option(String),
    board_model: Option(String),
    model: Option(String),
    model_source: Option(String),
    comment_count: Int,
    review_required: Bool,
    status: String,
    claim_no: Int,
    lease_expired: Bool,
    assignee: Option(String),
    assignment_no: Int,
    block_reason: Option(String),
    block_note: Option(String),
    block_code: Option(String),
    parents: List(String),
    agent_review: Bool,
    priority: Int,
  )
}

/// The full board follows manual positions. The short list stays chronological.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_tasks(
  db: pog.Connection,
  task_board_id: String,
  arg_2: Bool,
) -> Result(pog.Returned(ListTasksRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    use title <- decode.field(1, decode.string)
    use body <- decode.field(2, decode.string)
    use card_model <- decode.field(3, decode.optional(decode.string))
    use chat_model <- decode.field(4, decode.optional(decode.string))
    use board_model <- decode.field(5, decode.optional(decode.string))
    use model <- decode.field(6, decode.optional(decode.string))
    use model_source <- decode.field(7, decode.optional(decode.string))
    use comment_count <- decode.field(8, decode.int)
    use review_required <- decode.field(9, decode.bool)
    use status <- decode.field(10, decode.string)
    use claim_no <- decode.field(11, decode.int)
    use lease_expired <- decode.field(12, decode.bool)
    use assignee <- decode.field(13, decode.optional(decode.string))
    use assignment_no <- decode.field(14, decode.int)
    use block_reason <- decode.field(15, decode.optional(decode.string))
    use block_note <- decode.field(16, decode.optional(decode.string))
    use block_code <- decode.field(17, decode.optional(decode.string))
    use parents <- decode.field(18, decode.list(decode.string))
    use agent_review <- decode.field(19, decode.bool)
    use priority <- decode.field(20, decode.int)
    decode.success(ListTasksRow(
      task_id:,
      title:,
      body:,
      card_model:,
      chat_model:,
      board_model:,
      model:,
      model_source:,
      comment_count:,
      review_required:,
      status:,
      claim_no:,
      lease_expired:,
      assignee:,
      assignment_no:,
      block_reason:,
      block_note:,
      block_code:,
      parents:,
      agent_review:,
      priority:,
    ))
  }

  "-- The full board follows manual positions. The short list stays chronological.
select
  task.task_id,
  task.title,
  task.body,
  task.card_model,
  task.chat_model,
  setting.model as board_model,
  claim.model,
  claim.model_source,
  (select count(*) from tasks.comment c where c.task_id = task.task_id) as comment_count,
  task.review_required,
  task.status,
  task.claim_no,
  coalesce(task.lease_until <= clock_timestamp(), false) as lease_expired,
  task.assignee,
  task.assignment_no,
  task.block_reason,
  task.block_note,
  task.block_code,
  array(
    select link.parent_id
    from tasks.link as link
    where link.child_id = task.task_id
    order by link.parent_id
  ) as parents,
  task.agent_review,
  task.priority
from tasks.task as task
left join tasks.board_model setting on setting.board_id = task.board_id
left join tasks.claim claim on claim.task_id = task.task_id and claim.claim_no = task.claim_no
where task.board_id = $1
order by
  task.status in ('done', 'cancelled'),
  case when $2::boolean then task.board_position end,
  case when task.status not in ('done', 'cancelled') then task.created_at end,
  task.created_at desc,
  task.task_id
limit case when not $2 then 100 end;
"
  |> pog.query
  |> pog.parameter(pog.text(task_board_id))
  |> pog.parameter(pog.bool(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
