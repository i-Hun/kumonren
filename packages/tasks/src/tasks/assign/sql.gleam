//// This module contains the code to run the sql queries defined in
//// `./src/tasks/assign/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Runs the `choose_person_check` query
/// defined in `./src/tasks/assign/sql/choose_person_check.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn choose_person_check(
  db: pog.Connection,
  board_id: String,
  task_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update tasks.task set person_checks = true
where board_id = $1 and task_id = $2 and review_required;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.text(task_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `person_checks` query
/// defined in `./src/tasks/assign/sql/person_checks.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PersonChecksRow {
  PersonChecksRow(person_checks: Bool)
}

/// Runs the `person_checks` query
/// defined in `./src/tasks/assign/sql/person_checks.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn person_checks(
  db: pog.Connection,
  board_id: String,
  arg_2: String,
) -> Result(pog.Returned(PersonChecksRow), pog.QueryError) {
  let decoder = {
    use person_checks <- decode.field(0, decode.bool)
    decode.success(PersonChecksRow(person_checks:))
  }

  "select person_checks from tasks.task where board_id = $1 and task_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// An empty assignee stands for nobody. The right side reads the row as it was, so
/// a row of an older hub keeps the review rule that it was created with.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_assignee(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Bool,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- An empty assignee stands for nobody. The right side reads the row as it was, so
-- a row of an older hub keeps the review rule that it was created with.
update tasks.task
set
  assignee = nullif($2, ''),
  board_position = case when board_id like 'person/%'
    and (assignee = 'draft' or $2 = 'draft') then null else board_position end,
  review_required = $3,
  created_review_required = coalesce(created_review_required, review_required),
  assignment_no = assignment_no + 1
where task_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.bool(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
