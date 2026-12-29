//// This module contains the code to run the sql queries defined in
//// `./src/tasks/create/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `count_tasks` query
/// defined in `./src/tasks/create/sql/count_tasks.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CountTasksRow {
  CountTasksRow(found: Int)
}

/// Runs the `count_tasks` query
/// defined in `./src/tasks/create/sql/count_tasks.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn count_tasks(
  db: pog.Connection,
  board_id: String,
  arg_2: List(String),
) -> Result(pog.Returned(CountTasksRow), pog.QueryError) {
  let decoder = {
    use found <- decode.field(0, decode.int)
    decode.success(CountTasksRow(found:))
  }

  "select count(*)::int as found
from tasks.task
where board_id = $1 and task_id = any($2::text[]);
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `insert_parents` query
/// defined in `./src/tasks/create/sql/insert_parents.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_parents(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into tasks.link (parent_id, child_id, board_id)
select parent.id, $1, $2
from unnest($3::text[]) as parent (id);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The same task id at the same moment waits here and then inserts nothing; the
/// caller compares it with the stored row. An empty assignee stands for nobody.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_task(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: Bool,
  arg_6: List(String),
  arg_7: String,
  arg_8: String,
  arg_9: String,
  arg_10: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The same task id at the same moment waits here and then inserts nothing; the
-- caller compares it with the stored row. An empty assignee stands for nobody.
insert into tasks.task (
  task_id, board_id, title, body, review_required, created_parents, status,
  assignee, created_assignee, created_review_required,
  card_model, created_model, chat_model, priority, created_priority
)
values (
  $1, $2, $3, $4, $5, $6, 'todo', nullif($7, ''), nullif($7, ''), $5,
  nullif($8, ''), nullif($8, ''), nullif($9, ''), $10, $10
)
on conflict (task_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.bool(arg_5))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.parameter(pog.text(arg_8))
  |> pog.parameter(pog.text(arg_9))
  |> pog.parameter(pog.int(arg_10))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
