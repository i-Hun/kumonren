//// This module contains the code to run the sql queries defined in
//// `./src/tasks/attempts/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// Lock in session, card order. A person may have returned the submission
/// while the hub was opening its review. Roll back the message in that case.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn bind_review(
  db: pog.Connection,
  board_id: String,
  task_id: String,
  claim_no: Int,
  arg_4: String,
  review_turn: String,
  c_result: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Lock in session, card order. A person may have returned the submission
-- while the hub was opening its review. Roll back the message in that case.
with current_card as (
  select task_id, claim_no, review_class from tasks.task
  where board_id = $1 and task_id = $2 and claim_no = $3
    and status = 'review' and agent_review and review_stop is null
  for update
)
update tasks.claim c set review_session = $4, review_turn = $5
from current_card t where c.task_id = t.task_id and c.claim_no = t.claim_no
  and c.result = $6
  and (t.review_class = 'legacy' or (t.review_class = 'change' and c.verification_turn is not null))
  and (c.review_turn is null or (c.review_session = $4 and c.review_turn = $5));
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(claim_no))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(review_turn))
  |> pog.parameter(pog.text(c_result))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `bind_verification` query
/// defined in `./src/tasks/attempts/sql/bind_verification.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn bind_verification(
  db: pog.Connection,
  board_id: String,
  task_id: String,
  claim_no: Int,
  arg_4: String,
  verification_turn: String,
  c_result: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "with current_card as (
  select task_id, claim_no from tasks.task
  where board_id = $1 and task_id = $2 and claim_no = $3
    and status = 'review' and agent_review and review_stop is null
    and review_class in ('result', 'change')
  for update
)
update tasks.claim c set verification_session = $4, verification_turn = $5
from current_card t where c.task_id = t.task_id and c.claim_no = t.claim_no
  and c.result = $6 and c.review_turn is null
  and (c.verification_turn is null or (c.verification_session = $4 and c.verification_turn = $5));
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(claim_no))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(verification_turn))
  |> pog.parameter(pog.text(c_result))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Only in the transaction that created the task, never on replay.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn enable_review(
  db: pog.Connection,
  board_id: String,
  task_id: String,
  review_class: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Only in the transaction that created the task, never on replay.
update tasks.task set agent_review = true, review_class = $3
where board_id = $1 and task_id = $2 and claim_no = 0;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.text(review_class))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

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
    run_failure: Option(String),
    block_note: Option(String),
    notice_code: Option(String),
    owner_answer: Option(String),
    model: Option(String),
    verification_turn: Option(String),
    review_turn: Option(String),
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
    use run_failure <- decode.field(4, decode.optional(decode.string))
    use block_note <- decode.field(5, decode.optional(decode.string))
    use notice_code <- decode.field(6, decode.optional(decode.string))
    use owner_answer <- decode.field(7, decode.optional(decode.string))
    use model <- decode.field(8, decode.optional(decode.string))
    use verification_turn <- decode.field(9, decode.optional(decode.string))
    use review_turn <- decode.field(10, decode.optional(decode.string))
    decode.success(ListAttemptsRow(
      claim_no:,
      worker_id:,
      result:,
      note:,
      run_failure:,
      block_note:,
      notice_code:,
      owner_answer:,
      model:,
      verification_turn:,
      review_turn:,
    ))
  }

  "-- No row: the board has no such task. A task without an attempt gives one row
-- without a claim.
select
  claim.claim_no,
  claim.worker_id,
  claim.result,
  claim.note,
  claim.run_failure,
  claim.block_note,
  claim.notice_code,
  claim.owner_answer,
  claim.model,
  claim.verification_turn,
  claim.review_turn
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

/// A row you get from running the `pending_reviews` query
/// defined in `./src/tasks/attempts/sql/pending_reviews.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PendingReviewsRow {
  PendingReviewsRow(board_id: String, task_id: String)
}

/// A send-back is itself the durable request for the next start.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn pending_reviews(
  db: pog.Connection,
) -> Result(pog.Returned(PendingReviewsRow), pog.QueryError) {
  let decoder = {
    use board_id <- decode.field(0, decode.string)
    use task_id <- decode.field(1, decode.string)
    decode.success(PendingReviewsRow(board_id:, task_id:))
  }

  "-- A send-back is itself the durable request for the next start.
select t.board_id, t.task_id from tasks.task t
join tasks.claim c on c.task_id = t.task_id and c.claim_no = t.claim_no
where t.agent_review and t.review_stop is null and (
  t.status = 'review' or (t.status = 'ready' and c.owner_answer = 'sent_back')
  -- A failed personal attempt is retried by dispatch, within the same limits.
  or (t.status = 'ready' and t.board_id like 'person/%' and c.claim_no > 0)
)
order by t.task_id;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `review_state` query
/// defined in `./src/tasks/attempts/sql/review_state.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReviewStateRow {
  ReviewStateRow(
    review_stop: Option(String),
    review_class: String,
    change_operation: String,
    change_state: String,
    change_standing: String,
    review_session: Option(String),
    review_turn: Option(String),
    verification_session: Option(String),
    verification_turn: Option(String),
    turns: List(String),
    judges: Int,
  )
}

/// Count each turn once: the binding of a goal also names its latest cycle.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn review_state(
  db: pog.Connection,
  t_board_id: String,
  t_ask_id: String,
  t_claim_no: Int,
) -> Result(pog.Returned(ReviewStateRow), pog.QueryError) {
  let decoder = {
    use review_stop <- decode.field(0, decode.optional(decode.string))
    use review_class <- decode.field(1, decode.string)
    use change_operation <- decode.field(2, decode.string)
    use change_state <- decode.field(3, decode.string)
    use change_standing <- decode.field(4, decode.string)
    use review_session <- decode.field(5, decode.optional(decode.string))
    use review_turn <- decode.field(6, decode.optional(decode.string))
    use verification_session <- decode.field(7, decode.optional(decode.string))
    use verification_turn <- decode.field(8, decode.optional(decode.string))
    use turns <- decode.field(9, decode.list(decode.string))
    use judges <- decode.field(10, decode.int)
    decode.success(ReviewStateRow(
      review_stop:,
      review_class:,
      change_operation:,
      change_state:,
      change_standing:,
      review_session:,
      review_turn:,
      verification_session:,
      verification_turn:,
      turns:,
      judges:,
    ))
  }

  "-- Count each turn once: the binding of a goal also names its latest cycle.
select t.review_stop, t.review_class,
  coalesce(t.change_operation, '') as change_operation, t.change_state,
  coalesce(t.change_standing, '') as change_standing, c.review_session, c.review_turn,
  c.verification_session, c.verification_turn,
  array(
    select turn_id from tasks.thread_run where task_id = t.task_id
    union select review_turn from tasks.claim where task_id = t.task_id and review_turn is not null
    union select verification_turn from tasks.claim where task_id = t.task_id and verification_turn is not null
    union select turn_id from tasks.cycle where task_id = t.task_id and turn_id is not null
  ) as turns,
  coalesce((select sum(judge_cost_micro) from tasks.cycle where task_id = t.task_id), 0)::bigint as judges
from tasks.task t
left join tasks.claim c on c.task_id = t.task_id and c.claim_no = t.claim_no
-- A stopped review is still read after a person took the card over.
where t.board_id = $1 and t.task_id = $2 and t.claim_no = $3
  and (t.agent_review or t.review_stop is not null);
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.text(t_ask_id))
  |> pog.parameter(pog.int(t_claim_no))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The caller already holds the card lock. Leave a newly bound opening
/// pending so the next pass can stop it before recording the reason. With $10 a
/// result that waits for the review goes to a person: no agent will judge it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn stop_review(
  db: pog.Connection,
  t_board_id: String,
  t_ask_id: String,
  t_claim_no: Int,
  arg_4: String,
  t_status: String,
  arg_6: String,
  arg_7: String,
  arg_8: String,
  arg_9: String,
  arg_10: Bool,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The caller already holds the card lock. Leave a newly bound opening
-- pending so the next pass can stop it before recording the reason. With $10 a
-- result that waits for the review goes to a person: no agent will judge it.
update tasks.task t set review_stop = $4,
  agent_review = not ($10::boolean and t.status = 'review'),
  review_class = case when $10::boolean and t.status = 'review' then 'legacy' else t.review_class end,
  person_checks = t.person_checks or ($10::boolean and t.status = 'review')
from tasks.claim c
where t.board_id = $1 and t.task_id = $2 and t.claim_no = $3 and t.status = $5
  and t.agent_review and t.review_stop is null
  and c.task_id = t.task_id and c.claim_no = t.claim_no
  and c.verification_session is not distinct from nullif($6::text, '')
  and c.verification_turn is not distinct from nullif($7::text, '')
  and c.review_session is not distinct from nullif($8::text, '')
  and c.review_turn is not distinct from nullif($9::text, '');
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.text(t_ask_id))
  |> pog.parameter(pog.int(t_claim_no))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(t_status))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.parameter(pog.text(arg_8))
  |> pog.parameter(pog.text(arg_9))
  |> pog.parameter(pog.bool(arg_10))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
