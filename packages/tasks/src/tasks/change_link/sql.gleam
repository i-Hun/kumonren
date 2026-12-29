//// This module contains the code to run the sql queries defined in
//// `./src/tasks/change_link/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Runs the `delete_link` query
/// defined in `./src/tasks/change_link/sql/delete_link.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn delete_link(
  db: pog.Connection,
  parent_id: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from tasks.link
where parent_id = $1 and child_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(parent_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_cycle` query
/// defined in `./src/tasks/change_link/sql/find_cycle.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindCycleRow {
  FindCycleRow(cycle: Bool)
}

/// Whether $2 is $1 or a task that $1 waits for, directly or not.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_cycle(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(FindCycleRow), pog.QueryError) {
  let decoder = {
    use cycle <- decode.field(0, decode.bool)
    decode.success(FindCycleRow(cycle:))
  }

  "-- Whether $2 is $1 or a task that $1 waits for, directly or not.
with recursive ancestor (task_id) as (
  select $1::text
  union
  select link.parent_id
  from tasks.link as link
  join ancestor on link.child_id = ancestor.task_id
)
select exists (select 1 from ancestor where task_id = $2) as cycle;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `insert_link` query
/// defined in `./src/tasks/change_link/sql/insert_link.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_link(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into tasks.link (parent_id, child_id, board_id)
values ($1, $2, $3);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `member_edge` query
/// defined in `./src/tasks/change_link/sql/member_edge.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type MemberEdgeRow {
  MemberEdgeRow(member: Bool)
}

/// Whether the child is a project and the parent one of its parts that is not
/// cancelled. Such a link lasts as long as the part does.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn member_edge(
  db: pog.Connection,
  p_task_id: String,
  p_roject_id: String,
) -> Result(pog.Returned(MemberEdgeRow), pog.QueryError) {
  let decoder = {
    use member <- decode.field(0, decode.bool)
    decode.success(MemberEdgeRow(member:))
  }

  "-- Whether the child is a project and the parent one of its parts that is not
-- cancelled. Such a link lasts as long as the part does.
select exists(
  select 1 from tasks.plan_card p join tasks.task t on t.task_id = p.task_id
  where p.task_id = $1 and p.project_id = $2 and p.task_id <> p.project_id
    and t.status <> 'cancelled'
) as member;
"
  |> pog.query
  |> pog.parameter(pog.text(p_task_id))
  |> pog.parameter(pog.text(p_roject_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
