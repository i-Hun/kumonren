//// This module contains the code to run the sql queries defined in
//// `./src/sessions/claim_turn/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `find_claimed_turn` query
/// defined in `./src/sessions/claim_turn/sql/find_claimed_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindClaimedTurnRow {
  FindClaimedTurnRow(
    turn_id: String,
    session_id: String,
    state: String,
    claim_key: Option(String),
    failure_code: Option(String),
    question: String,
    answer: Option(String),
    private_draft: Option(String),
  )
}

/// The turn already claimed with this key, if any.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_claimed_turn(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(FindClaimedTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use session_id <- decode.field(1, decode.string)
    use state <- decode.field(2, decode.string)
    use claim_key <- decode.field(3, decode.optional(decode.string))
    use failure_code <- decode.field(4, decode.optional(decode.string))
    use question <- decode.field(5, decode.string)
    use answer <- decode.field(6, decode.optional(decode.string))
    use private_draft <- decode.field(7, decode.optional(decode.string))
    decode.success(FindClaimedTurnRow(
      turn_id:,
      session_id:,
      state:,
      claim_key:,
      failure_code:,
      question:,
      answer:,
      private_draft:,
    ))
  }

  "-- The turn already claimed with this key, if any.
select
  t.turn_id,
  t.session_id,
  t.state,
  t.claim_key,
  t.failure_code,
  m.body as question,
  a.body as answer,
  a.private_draft
from sessions.turn t
join sessions.message m
  on m.session_id = t.session_id and m.sequence = t.message_sequence
left join sessions.answer a on a.turn_id = t.turn_id
where t.claim_key = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Gives the waiting turn to the claiming engine.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_claim_key(
  db: pog.Connection,
  arg_1: String,
  claim_key: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Gives the waiting turn to the claiming engine.
update sessions.turn
set claim_key = $2
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(claim_key))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `take_waiting_turn` query
/// defined in `./src/sessions/claim_turn/sql/take_waiting_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TakeWaitingTurnRow {
  TakeWaitingTurnRow(
    turn_id: String,
    session_id: String,
    state: String,
    claim_key: Option(String),
    failure_code: Option(String),
    question: String,
    answer: Option(String),
    private_draft: Option(String),
  )
}

/// The oldest waiting turn, locked for the claiming engine.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take_waiting_turn(
  db: pog.Connection,
) -> Result(pog.Returned(TakeWaitingTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use session_id <- decode.field(1, decode.string)
    use state <- decode.field(2, decode.string)
    use claim_key <- decode.field(3, decode.optional(decode.string))
    use failure_code <- decode.field(4, decode.optional(decode.string))
    use question <- decode.field(5, decode.string)
    use answer <- decode.field(6, decode.optional(decode.string))
    use private_draft <- decode.field(7, decode.optional(decode.string))
    decode.success(TakeWaitingTurnRow(
      turn_id:,
      session_id:,
      state:,
      claim_key:,
      failure_code:,
      question:,
      answer:,
      private_draft:,
    ))
  }

  "-- The oldest waiting turn, locked for the claiming engine.
select
  t.turn_id,
  t.session_id,
  t.state,
  t.claim_key,
  t.failure_code,
  m.body as question,
  a.body as answer,
  a.private_draft
from sessions.turn t
join sessions.message m
  on m.session_id = t.session_id and m.sequence = t.message_sequence
left join sessions.answer a on a.turn_id = t.turn_id
where t.state = 'running' and t.claim_key is null
order by t.created_at, t.turn_id
limit 1
for update of t skip locked;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
