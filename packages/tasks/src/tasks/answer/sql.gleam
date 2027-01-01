//// This module contains the code to run the sql queries defined in
//// `./src/tasks/answer/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Runs the `record_answer` query
/// defined in `./src/tasks/answer/sql/record_answer.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn record_answer(
  db: pog.Connection,
  task_id: String,
  arg_2: Int,
  owner_answer: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update tasks.claim
set owner_answer = $3
where task_id = $1 and claim_no = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(owner_answer))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A card that a person took over from a stopped review goes on: the agents
/// check its next result again.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn restore_review(
  db: pog.Connection,
  task_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A card that a person took over from a stopped review goes on: the agents
-- check its next result again.
update tasks.task set agent_review = true, review_stop = null,
  person_checks = false
where task_id = $1 and not agent_review and review_stop is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `set_note` query
/// defined in `./src/tasks/answer/sql/set_note.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_note(
  db: pog.Connection,
  task_id: String,
  arg_2: Int,
  note: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update tasks.claim
set note = $3
where task_id = $1 and claim_no = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(note))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `verified_submission` query
/// defined in `./src/tasks/answer/sql/verified_submission.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type VerifiedSubmissionRow {
  VerifiedSubmissionRow(verified: Bool)
}

/// The hub checked the answers of these exact openings. Match the evidence
/// under the card lock before freeing children or recording acceptance.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn verified_submission(
  db: pog.Connection,
  t_ask_id: String,
  t_claim_no: Int,
  t_body: String,
  c_result: String,
  arg_5: String,
  arg_6: String,
) -> Result(pog.Returned(VerifiedSubmissionRow), pog.QueryError) {
  let decoder = {
    use verified <- decode.field(0, decode.bool)
    decode.success(VerifiedSubmissionRow(verified:))
  }

  "-- The hub checked the answers of these exact openings. Match the evidence
-- under the card lock before freeing children or recording acceptance.
select exists (
  select 1 from tasks.task t join tasks.claim c using (task_id)
  where t.task_id = $1 and t.claim_no = $2 and c.claim_no = t.claim_no
    and t.body = $3 and c.result = $4
    and c.verification_turn is not distinct from nullif($5::text, '')
    and c.review_turn is not distinct from nullif($6::text, '')
    and (c.verification_turn is not null) = (t.review_class in ('result', 'change'))
    and (c.review_turn is not null) = (t.review_class in ('legacy', 'change'))
) as verified;
"
  |> pog.query
  |> pog.parameter(pog.text(t_ask_id))
  |> pog.parameter(pog.int(t_claim_no))
  |> pog.parameter(pog.text(t_body))
  |> pog.parameter(pog.text(c_result))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
