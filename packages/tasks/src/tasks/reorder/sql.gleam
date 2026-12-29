//// This module contains the code to run the sql queries defined in
//// `./src/tasks/reorder/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `lock_cards` query
/// defined in `./src/tasks/reorder/sql/lock_cards.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockCardsRow {
  LockCardsRow(status: String)
}

/// Claims, releases and cancellations lock only a card. FOR UPDATE waits for
/// them and returns the latest committed status before we read the column.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_cards(
  db: pog.Connection,
  board_id: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(LockCardsRow), pog.QueryError) {
  let decoder = {
    use status <- decode.field(0, decode.string)
    decode.success(LockCardsRow(status:))
  }

  "-- Claims, releases and cancellations lock only a card. FOR UPDATE waits for
-- them and returns the latest committed status before we read the column.
select case when board_id like 'person/%' and assignee = 'draft'
  and status in ('todo', 'ready') then 'draft' else status end as status
from tasks.task
where board_id = $1 and task_id in ($2, $3)
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Take the column in list order. Give the moved card its anchor's sort key,
/// breaking the tie with -1 (before) or 1 (after), and compact the ranks.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn place_card(
  db: pog.Connection,
  board_id: String,
  arg_2: List(String),
  task_id: String,
  arg_4: String,
  arg_5: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Take the column in list order. Give the moved card its anchor's sort key,
-- breaking the tie with -1 (before) or 1 (after), and compact the ranks.
with ordered as (
  select task_id, row_number() over (
    order by board_position,
      case when status not in ('done', 'cancelled') then created_at end,
      created_at desc, task_id
  ) as ordinal
  from tasks.task
  where board_id = $1 and (case when board_id like 'person/%' and assignee = 'draft'
    and status in ('todo', 'ready') then 'draft' else status end) = any($2::text[])
), placed as (
  select task_id, row_number() over (
    order by case when task_id = $3 then
      (select ordinal from ordered where task_id = $4)
    else ordinal end,
    case when task_id = $3 then $5::int else 0 end
  ) as position
  from ordered
)
update tasks.task as card
set board_position = placed.position
from placed
where card.task_id = placed.task_id
  and (case when card.board_id like 'person/%' and card.assignee = 'draft'
    and card.status in ('todo', 'ready') then 'draft' else card.status end) = any($2::text[])
  and card.board_position is distinct from placed.position;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.int(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_request` query
/// defined in `./src/tasks/reorder/sql/read_request.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadRequestRow {
  ReadRequestRow(
    task_id: String,
    column_name: String,
    anchor: String,
    side: String,
  )
}

/// Runs the `read_request` query
/// defined in `./src/tasks/reorder/sql/read_request.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_request(
  db: pog.Connection,
  board_id: String,
  arg_2: String,
) -> Result(pog.Returned(ReadRequestRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    use column_name <- decode.field(1, decode.string)
    use anchor <- decode.field(2, decode.string)
    use side <- decode.field(3, decode.string)
    decode.success(ReadRequestRow(task_id:, column_name:, anchor:, side:))
  }

  "select task_id, column_name, anchor, side
from tasks.reorder_request
where board_id = $1 and request_key = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `save_request` query
/// defined in `./src/tasks/reorder/sql/save_request.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn save_request(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into tasks.reorder_request (
  board_id, request_key, task_id, column_name, anchor, side
) values ($1, $2, $3, $4, $5, $6);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
