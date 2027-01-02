//// This module contains the code to run the sql queries defined in
//// `./src/autonomy/ceiling/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `all_ceilings` query
/// defined in `./src/autonomy/ceiling/sql/all_ceilings.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AllCeilingsRow {
  AllCeilingsRow(board: String, task: String, level: String)
}

/// Runs the `all_ceilings` query
/// defined in `./src/autonomy/ceiling/sql/all_ceilings.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn all_ceilings(
  db: pog.Connection,
) -> Result(pog.Returned(AllCeilingsRow), pog.QueryError) {
  let decoder = {
    use board <- decode.field(0, decode.string)
    use task <- decode.field(1, decode.string)
    use level <- decode.field(2, decode.string)
    decode.success(AllCeilingsRow(board:, task:, level:))
  }

  "select board, task, level from autonomy.ceiling order by board, task;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `ceilings_of_board` query
/// defined in `./src/autonomy/ceiling/sql/ceilings_of_board.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CeilingsOfBoardRow {
  CeilingsOfBoardRow(task: String, level: String)
}

/// Runs the `ceilings_of_board` query
/// defined in `./src/autonomy/ceiling/sql/ceilings_of_board.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn ceilings_of_board(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(CeilingsOfBoardRow), pog.QueryError) {
  let decoder = {
    use task <- decode.field(0, decode.string)
    use level <- decode.field(1, decode.string)
    decode.success(CeilingsOfBoardRow(task:, level:))
  }

  "select task, level from autonomy.ceiling where board = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `drop_ceiling` query
/// defined in `./src/autonomy/ceiling/sql/drop_ceiling.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_ceiling(
  db: pog.Connection,
  board: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from autonomy.ceiling where board = $1 and task = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(board))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `drop_unasked_team` query
/// defined in `./src/autonomy/ceiling/sql/drop_unasked_team.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_unasked_team(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from autonomy.unasked_team where team = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A restore asks again: a lead may have taken the permission back since.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_unasked_teams(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A restore asks again: a lead may have taken the permission back since.
delete from autonomy.unasked_team;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `hold_ceilings` query
/// defined in `./src/autonomy/ceiling/sql/hold_ceilings.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HoldCeilingsRow {
  HoldCeilingsRow(locked: Bool)
}

/// Keeps the limits of the board as they are until the transaction ends.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold_ceilings(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(HoldCeilingsRow), pog.QueryError) {
  let decoder = {
    use locked <- decode.field(0, decode.bool)
    decode.success(HoldCeilingsRow(locked:))
  }

  "-- Keeps the limits of the board as they are until the transaction ends.
select true as locked
from pg_advisory_xact_lock_shared(hashtextextended('autonomy.ceiling:' || $1::text, 0));
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `is_unasked_team` query
/// defined in `./src/autonomy/ceiling/sql/is_unasked_team.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type IsUnaskedTeamRow {
  IsUnaskedTeamRow(team: String)
}

/// Runs the `is_unasked_team` query
/// defined in `./src/autonomy/ceiling/sql/is_unasked_team.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn is_unasked_team(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(IsUnaskedTeamRow), pog.QueryError) {
  let decoder = {
    use team <- decode.field(0, decode.string)
    decode.success(IsUnaskedTeamRow(team:))
  }

  "select team from autonomy.unasked_team where team = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_ceilings` query
/// defined in `./src/autonomy/ceiling/sql/lock_ceilings.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockCeilingsRow {
  LockCeilingsRow(locked: Bool)
}

/// A change waits for the decisions in flight that read the limits of the board.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_ceilings(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(LockCeilingsRow), pog.QueryError) {
  let decoder = {
    use locked <- decode.field(0, decode.bool)
    decode.success(LockCeilingsRow(locked:))
  }

  "-- A change waits for the decisions in flight that read the limits of the board.
select true as locked
from pg_advisory_xact_lock(hashtextextended('autonomy.ceiling:' || $1::text, 0));
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `put_ceiling` query
/// defined in `./src/autonomy/ceiling/sql/put_ceiling.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn put_ceiling(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into autonomy.ceiling (board, task, level) values ($1, $2, $3)
on conflict (board, task) do update set level = excluded.level;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `put_unasked_team` query
/// defined in `./src/autonomy/ceiling/sql/put_unasked_team.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn put_unasked_team(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into autonomy.unasked_team (team) values ($1) on conflict (team) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `unasked_teams` query
/// defined in `./src/autonomy/ceiling/sql/unasked_teams.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type UnaskedTeamsRow {
  UnaskedTeamsRow(team: String)
}

/// Runs the `unasked_teams` query
/// defined in `./src/autonomy/ceiling/sql/unasked_teams.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn unasked_teams(
  db: pog.Connection,
) -> Result(pog.Returned(UnaskedTeamsRow), pog.QueryError) {
  let decoder = {
    use team <- decode.field(0, decode.string)
    decode.success(UnaskedTeamsRow(team:))
  }

  "select team from autonomy.unasked_team;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
