//// This module contains the code to run the sql queries defined in
//// `./src/tasks/disks/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `closed` query
/// defined in `./src/tasks/disks/sql/closed.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ClosedRow {
  ClosedRow(name: String, board_id: String, task_id: String)
}

/// The disks of cards that are closed and whose disk is still there.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn closed(
  db: pog.Connection,
) -> Result(pog.Returned(ClosedRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    use board_id <- decode.field(1, decode.string)
    use task_id <- decode.field(2, decode.string)
    decode.success(ClosedRow(name:, board_id:, task_id:))
  }

  "-- The disks of cards that are closed and whose disk is still there.
select d.name, d.board_id, d.task_id
from tasks.card_disk d
join tasks.task t on t.task_id = d.task_id and t.board_id = d.board_id
where t.status in ('done', 'cancelled')
order by d.name;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The disk is gone.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The disk is gone.
delete from tasks.card_disk where name = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A card has one disk for all its attempts, so a repeat changes nothing.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn keep(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A card has one disk for all its attempts, so a repeat changes nothing.
insert into tasks.card_disk (name, board_id, task_id)
values ($1, $2, $3)
on conflict do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `names` query
/// defined in `./src/tasks/disks/sql/names.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type NamesRow {
  NamesRow(name: String)
}

/// Every disk that a card has.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn names(
  db: pog.Connection,
) -> Result(pog.Returned(NamesRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    decode.success(NamesRow(name:))
  }

  "-- Every disk that a card has.
select name from tasks.card_disk order by name;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `on_board` query
/// defined in `./src/tasks/disks/sql/on_board.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OnBoardRow {
  OnBoardRow(name: String)
}

/// Whether this is the disk of a card of this board.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn on_board(
  db: pog.Connection,
  board_id: String,
  arg_2: String,
) -> Result(pog.Returned(OnBoardRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    decode.success(OnBoardRow(name:))
  }

  "-- Whether this is the disk of a card of this board.
select name from tasks.card_disk where board_id = $1 and name = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `take_board` query
/// defined in `./src/tasks/disks/sql/take_board.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TakeBoardRow {
  TakeBoardRow(name: String)
}

/// Every disk of a board, whose rows go with them: the person is erased.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take_board(
  db: pog.Connection,
  board_id: String,
) -> Result(pog.Returned(TakeBoardRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    decode.success(TakeBoardRow(name:))
  }

  "-- Every disk of a board, whose rows go with them: the person is erased.
delete from tasks.card_disk where board_id = $1 returning name;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
