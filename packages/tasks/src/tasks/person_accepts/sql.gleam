//// This module contains the code to run the sql queries defined in
//// `./src/tasks/person_accepts/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// The reviewers have approved this submission; a person decides about it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn leave_to_person(
  db: pog.Connection,
  board_id: String,
  task_id: String,
  claim_no: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The reviewers have approved this submission; a person decides about it.
update tasks.task
set agent_review = false, review_class = 'legacy', person_checks = true
where board_id = $1 and task_id = $2 and claim_no = $3 and status = 'review'
  and agent_review and review_stop is null;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(claim_no))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// As the choice of a person when the card is made: it stays with the card.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn require_person(
  db: pog.Connection,
  board_id: String,
  task_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- As the choice of a person when the card is made: it stays with the card.
update tasks.task
set review_required = true, person_checks = true,
  created_review_required = coalesce(created_review_required, review_required)
where board_id = $1 and task_id = $2 and assignee = 'agent' and not agent_review
  and status in ('todo', 'ready', 'running', 'blocked');
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.text(task_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
