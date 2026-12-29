//// This module contains the code to run the sql queries defined in
//// `./src/tasks/outcomes/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `list_completions` query
/// defined in `./src/tasks/outcomes/sql/list_completions.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListCompletionsRow {
  ListCompletionsRow(
    task_id: String,
    seconds: Int,
    claim_no: Int,
    worker_id: String,
    owner_answer: String,
    model: String,
    verification_turn: String,
    review_turn: String,
    is_cycle: Bool,
    cycle_no: Int,
    session_id: String,
    message_sequence: Int,
    turn_id: String,
  )
}

/// A single snapshot. Read claims and cycles separately so that several cycles
/// of one claim never multiply its answer. Newest first within each task so
/// that its final claim opens the group.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_completions(
  db: pog.Connection,
  task_board_id: String,
  arg_2: String,
) -> Result(pog.Returned(ListCompletionsRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    use seconds <- decode.field(1, decode.int)
    use claim_no <- decode.field(2, decode.int)
    use worker_id <- decode.field(3, decode.string)
    use owner_answer <- decode.field(4, decode.string)
    use model <- decode.field(5, decode.string)
    use verification_turn <- decode.field(6, decode.string)
    use review_turn <- decode.field(7, decode.string)
    use is_cycle <- decode.field(8, decode.bool)
    use cycle_no <- decode.field(9, decode.int)
    use session_id <- decode.field(10, decode.string)
    use message_sequence <- decode.field(11, decode.int)
    use turn_id <- decode.field(12, decode.string)
    decode.success(ListCompletionsRow(
      task_id:,
      seconds:,
      claim_no:,
      worker_id:,
      owner_answer:,
      model:,
      verification_turn:,
      review_turn:,
      is_cycle:,
      cycle_no:,
      session_id:,
      message_sequence:,
      turn_id:,
    ))
  }

  "-- A single snapshot. Read claims and cycles separately so that several cycles
-- of one claim never multiply its answer. Newest first within each task so
-- that its final claim opens the group.
with period as (
  select ($2::text || '-01')::date::timestamp as first_day
), completed as (
  select task.task_id, task.claim_no,
    floor(extract(epoch from task.completed_at - task.created_at))::bigint as seconds
  from tasks.task as task
  join tasks.claim as last_claim
    on last_claim.task_id = task.task_id and last_claim.claim_no = task.claim_no
  cross join period
  where task.board_id = $1 and task.status = 'done'
    and task.completed_at >= period.first_day at time zone 'UTC'
    and task.completed_at < (period.first_day + interval '1 month') at time zone 'UTC'
    and last_claim.outcome = 'finished'
    -- The importer closes already completed cards under the card id itself.
    and not (task.task_id like 'import-%' and last_claim.claim_key = task.task_id)
)
select c.task_id, c.seconds, claim.claim_no, claim.worker_id,
  coalesce(claim.owner_answer, '') as owner_answer, coalesce(claim.model, '') as model,
  coalesce(claim.verification_turn, '') as verification_turn,
  coalesce(claim.review_turn, '') as review_turn, false as is_cycle,
  0 as cycle_no, '' as session_id, 0 as message_sequence, '' as turn_id
from completed as c
join tasks.claim as claim on claim.task_id = c.task_id and claim.claim_no <= c.claim_no
union all
select c.task_id, c.seconds, cycle.claim_no, '', '', '', '', '', true,
  cycle.cycle_no, cycle.session_id,
  coalesce(cycle.message_sequence, 0), coalesce(cycle.turn_id, '')
from completed as c
join tasks.cycle as cycle on cycle.task_id = c.task_id and cycle.claim_no <= c.claim_no
order by task_id desc, is_cycle, claim_no desc, cycle_no desc;
"
  |> pog.query
  |> pog.parameter(pog.text(task_board_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
