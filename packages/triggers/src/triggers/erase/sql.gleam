//// This module contains the code to run the sql queries defined in
//// `./src/triggers/erase/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Unlike ordinary named schedules, a loop is bound to the erased session.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_loops(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Unlike ordinary named schedules, a loop is bound to the erased session.
with scrubbed as (
  update triggers.trigger t
  set removed_at = coalesce(t.removed_at, now()), next_at = null, next_wall = null,
    name = '', prompt = '', conversation = null
  from triggers.conversation_loop l
  where t.id = l.trigger_id and l.session_id = any($1::text[])
  returning t.id
), forgotten as (
  delete from triggers.conversation_loop l using scrubbed t
  where l.trigger_id = t.id returning l.trigger_id
)
delete from triggers.run r using forgotten l where r.trigger_id = l.trigger_id;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Everything that this person set to start, with its history.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_of_person(
  db: pog.Connection,
  t_person_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Everything that this person set to start, with its history.
with runs as (
  delete from triggers.run r using triggers.trigger t
  where r.trigger_id = t.id and t.person_id = $1
), loops as (
  delete from triggers.conversation_loop l using triggers.trigger t
  where l.trigger_id = t.id and t.person_id = $1
), wakes as (
  delete from triggers.wake where person_id = $1
)
delete from triggers.trigger where person_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(t_person_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// These conversations' wakes, run messages and the events behind them.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_run_texts(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- These conversations' wakes, run messages and the events behind them.
with wakes as (
  delete from triggers.wake where session_id = any($1::text[])
)
update triggers.run
set event = null, message = null
where session_id = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
