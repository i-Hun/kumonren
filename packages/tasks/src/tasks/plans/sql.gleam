//// This module contains the code to run the sql queries defined in
//// `./src/tasks/plans/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A part added to a project reports to the conversation of the project.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn copy_origin(
  db: pog.Connection,
  arg_1: String,
  task_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A part added to a project reports to the conversation of the project.
insert into tasks.origin (task_id, session_id, turn_id)
select $1, session_id, turn_id from tasks.origin where task_id = $2
on conflict (task_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(task_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `held_cards` query
/// defined in `./src/tasks/plans/sql/held_cards.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HeldCardsRow {
  HeldCardsRow(project_id: String, title: String, task_id: String)
}

/// Runs the `held_cards` query
/// defined in `./src/tasks/plans/sql/held_cards.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn held_cards(
  db: pog.Connection,
  t_board_id: String,
) -> Result(pog.Returned(HeldCardsRow), pog.QueryError) {
  let decoder = {
    use project_id <- decode.field(0, decode.string)
    use title <- decode.field(1, decode.string)
    use task_id <- decode.field(2, decode.string)
    decode.success(HeldCardsRow(project_id:, title:, task_id:))
  }

  "select p.project_id, left(project.title, 512) as title, p.task_id
from tasks.plan_card p
join tasks.task t on t.task_id = p.task_id
join tasks.task project on project.task_id = p.project_id
where t.board_id = $1 and p.held and t.status not in ('done', 'cancelled')
order by project.created_at, p.project_id, t.created_at, p.task_id;
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A repeat of the call that added the card changes nothing.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn join_plan(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Bool,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A repeat of the call that added the card changes nothing.
insert into tasks.plan_card (task_id, project_id, held)
values ($1, $2, $3)
on conflict (task_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.bool(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `membership` query
/// defined in `./src/tasks/plans/sql/membership.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type MembershipRow {
  MembershipRow(project_id: String, held: Bool)
}

/// Runs the `membership` query
/// defined in `./src/tasks/plans/sql/membership.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn membership(
  db: pog.Connection,
  t_board_id: String,
  arg_2: String,
) -> Result(pog.Returned(MembershipRow), pog.QueryError) {
  let decoder = {
    use project_id <- decode.field(0, decode.string)
    use held <- decode.field(1, decode.bool)
    decode.success(MembershipRow(project_id:, held:))
  }

  "select p.project_id, p.held
from tasks.plan_card p join tasks.task t on t.task_id = p.task_id
where t.board_id = $1 and p.task_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_ask` query
/// defined in `./src/tasks/plans/sql/read_ask.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadAskRow {
  ReadAskRow(ask: Bool)
}

/// Runs the `read_ask` query
/// defined in `./src/tasks/plans/sql/read_ask.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_ask(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadAskRow), pog.QueryError) {
  let decoder = {
    use ask <- decode.field(0, decode.bool)
    decode.success(ReadAskRow(ask:))
  }

  "select ask from tasks.board_plan where board_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `release_plan` query
/// defined in `./src/tasks/plans/sql/release_plan.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn release_plan(
  db: pog.Connection,
  t_board_id: String,
  p_roject_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update tasks.plan_card p set held = false
from tasks.task t
where t.task_id = p.task_id and t.board_id = $1 and p.project_id = $2 and p.held;
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.text(p_roject_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `set_ask` query
/// defined in `./src/tasks/plans/sql/set_ask.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_ask(
  db: pog.Connection,
  arg_1: String,
  arg_2: Bool,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into tasks.board_plan (board_id, ask) values ($1, $2)
on conflict (board_id) do update set ask = excluded.ask;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.bool(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
