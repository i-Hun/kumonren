//// This module contains the code to run the sql queries defined in
//// `./src/history/record_event/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Moves the history to its newest event.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn advance_turn(
  db: pog.Connection,
  arg_1: String,
  last_sequence: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Moves the history to its newest event.
update history.turn
set last_sequence = $2
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(last_sequence))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_by_key` query
/// defined in `./src/history/record_event/sql/find_by_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindByKeyRow {
  FindByKeyRow(sequence: Int, kind: String, body: String)
}

/// The event stored earlier under this request key, if any.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_by_key(
  db: pog.Connection,
  turn_id: String,
  arg_2: String,
) -> Result(pog.Returned(FindByKeyRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    use kind <- decode.field(1, decode.string)
    use body <- decode.field(2, decode.string)
    decode.success(FindByKeyRow(sequence:, kind:, body:))
  }

  "-- The event stored earlier under this request key, if any.
select sequence, kind, body
from history.event
where turn_id = $1 and request_key = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Stores one event.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_event(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
  arg_3: String,
  arg_4: String,
  arg_5: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Stores one event.
insert into history.event (turn_id, sequence, request_key, kind, body)
values ($1, $2, $3, $4, $5);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_all` query
/// defined in `./src/history/record_event/sql/list_all.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListAllRow {
  ListAllRow(sequence: Int, kind: String, body: String)
}

/// Every event of the turn: a checkpoint is checked against all of them.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_all(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(ListAllRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    use kind <- decode.field(1, decode.string)
    use body <- decode.field(2, decode.string)
    decode.success(ListAllRow(sequence:, kind:, body:))
  }

  "-- Every event of the turn: a checkpoint is checked against all of them.
select sequence, kind, body
from history.event
where turn_id = $1
order by sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_from_last_reply` query
/// defined in `./src/history/record_event/sql/list_from_last_reply.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListFromLastReplyRow {
  ListFromLastReplyRow(sequence: Int, kind: String, body: String)
}

/// The last reply of the model and what followed it: enough to know which calls
/// are open.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_from_last_reply(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(ListFromLastReplyRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    use kind <- decode.field(1, decode.string)
    use body <- decode.field(2, decode.string)
    decode.success(ListFromLastReplyRow(sequence:, kind:, body:))
  }

  "-- The last reply of the model and what followed it: enough to know which calls
-- are open.
select sequence, kind, body
from history.event
where turn_id = $1
  and sequence >= (
    select coalesce(max(sequence), 1)
    from history.event
    where turn_id = $1 and kind = 'model_reply'
  )
order by sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_turn` query
/// defined in `./src/history/record_event/sql/lock_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockTurnRow {
  LockTurnRow(last_sequence: Int)
}

/// Creates the history on its first event and locks it until commit.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_turn(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(LockTurnRow), pog.QueryError) {
  let decoder = {
    use last_sequence <- decode.field(0, decode.int)
    decode.success(LockTurnRow(last_sequence:))
  }

  "-- Creates the history on its first event and locks it until commit.
insert into history.turn (turn_id)
values ($1)
on conflict (turn_id) do update set turn_id = excluded.turn_id
returning last_sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
