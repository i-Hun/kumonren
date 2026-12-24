//// This module contains the code to run the sql queries defined in
//// `./src/tasks/assign/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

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
