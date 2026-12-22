//// This module contains the code to run the sql queries defined in
//// `./src/sessions/fail_turn/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `lock_turn` query
/// defined in `./src/sessions/fail_turn/sql/lock_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockTurnRow {
  LockTurnRow(
    turn_id: String,
    session_id: String,
    state: String,
    claim_key: Option(String),
    failure_code: Option(String),
  )
}

/// Locks the turn row until commit.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_turn(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(LockTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use session_id <- decode.field(1, decode.string)
    use state <- decode.field(2, decode.string)
    use claim_key <- decode.field(3, decode.optional(decode.string))
    use failure_code <- decode.field(4, decode.optional(decode.string))
    decode.success(LockTurnRow(
      turn_id:,
      session_id:,
      state:,
      claim_key:,
      failure_code:,
    ))
  }

  "-- Locks the turn row until commit.
select turn_id, session_id, state, claim_key, failure_code
from sessions.turn
where turn_id = $1
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Marks the turn failed with its code.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_failed(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Marks the turn failed with its code.
update sessions.turn
set state = 'failed', failure_code = $2, finished_at = clock_timestamp()
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_answer` query
/// defined in `./src/sessions/fail_turn/sql/read_answer.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadAnswerRow {
  ReadAnswerRow(answer: String, private_draft: String)
}

/// The answer and draft of the turn, read after its lock.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_answer(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadAnswerRow), pog.QueryError) {
  let decoder = {
    use answer <- decode.field(0, decode.string)
    use private_draft <- decode.field(1, decode.string)
    decode.success(ReadAnswerRow(answer:, private_draft:))
  }

  "-- The answer and draft of the turn, read after its lock.
select body as answer, private_draft
from sessions.answer
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
