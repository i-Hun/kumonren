//// This module contains the code to run the sql queries defined in
//// `./src/sessions/complete_turn/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `find_pending` query
/// defined in `./src/sessions/complete_turn/sql/find_pending.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindPendingRow {
  FindPendingRow(sequence: Int)
}

/// The session and turn stay locked until the answer commits.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_pending(
  db: pog.Connection,
  target_turn_id: String,
) -> Result(pog.Returned(FindPendingRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    decode.success(FindPendingRow(sequence:))
  }

  "-- The session and turn stay locked until the answer commits.
select sequence from sessions.message
where target_turn_id = $1 and journal_key is null
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(target_turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `finish_turn` query
/// defined in `./src/sessions/complete_turn/sql/finish_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FinishTurnRow {
  FinishTurnRow(session_id: String)
}

/// Marks the turn done.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn finish_turn(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(FinishTurnRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(FinishTurnRow(session_id:))
  }

  "-- Marks the turn done.
update sessions.turn
set state = 'done', finished_at = clock_timestamp()
where turn_id = $1
returning session_id;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Stores the answer and the private draft of one turn.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_answer(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Stores the answer and the private draft of one turn.
insert into sessions.answer (turn_id, body, private_draft)
values ($1, $2, $3);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A finished turn publishes its summary. That meets a person's request to
/// compact, unless an exchange it asked for is still outside. Undo can hide
/// the summary later, but must not bring the request back.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn meet_compaction(
  db: pog.Connection,
  summary_writer_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A finished turn publishes its summary. That meets a person's request to
-- compact, unless an exchange it asked for is still outside. Undo can hide
-- the summary later, but must not bring the request back.
update sessions.session s set compact_sequence = null
from sessions.summary
join sessions.message cut on cut.session_id = summary.session_id and cut.sequence = summary.through_sequence
where summary.writer_id = $1 and s.session_id = summary.session_id
  and s.compact_sequence is not null and not exists (
    select 1 from sessions.message m
    left join sessions.turn t on m.session_id = t.session_id and m.sequence = t.message_sequence
    join sessions.message asked on asked.session_id = m.session_id and asked.sequence = s.compact_sequence
    where m.session_id = summary.session_id
      and (m.delivery = 'copied' or (t.state <> 'running' and t.undone_by is null))
      and coalesce(m.position, m.sequence) > coalesce(cut.position, cut.sequence)
      and coalesce(m.position, m.sequence) <= coalesce(asked.position, asked.sequence)
  );
"
  |> pog.query
  |> pog.parameter(pog.text(summary_writer_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
