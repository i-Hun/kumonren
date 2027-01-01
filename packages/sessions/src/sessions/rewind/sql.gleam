//// This module contains the code to run the sql queries defined in
//// `./src/sessions/rewind/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `busy` query
/// defined in `./src/sessions/rewind/sql/busy.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type BusyRow {
  BusyRow(busy: Bool)
}

/// A turn goes on, or a message waits for its turn.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn busy(
  db: pog.Connection,
  t_session_id: String,
) -> Result(pog.Returned(BusyRow), pog.QueryError) {
  let decoder = {
    use busy <- decode.field(0, decode.bool)
    decode.success(BusyRow(busy:))
  }

  "-- A turn goes on, or a message waits for its turn.
select exists (
  select 1 from sessions.turn t where t.session_id = $1 and t.state = 'running'
) or exists (
  select 1 from sessions.message m
  where m.session_id = $1 and m.delivery = 'next'
    and not exists (
      select 1 from sessions.turn t
      where t.session_id = m.session_id and t.message_sequence = m.sequence
    )
) as busy;
"
  |> pog.query
  |> pog.parameter(pog.text(t_session_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `compact` query
/// defined in `./src/sessions/rewind/sql/compact.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CompactRow {
  CompactRow(session_id: String)
}

/// Ask for a summary through the last finished exchange, unless one covers it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn compact(
  db: pog.Connection,
  m_session_id: String,
) -> Result(pog.Returned(CompactRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(CompactRow(session_id:))
  }

  "-- Ask for a summary through the last finished exchange, unless one covers it.
update sessions.session s set compact_sequence = latest.message_sequence
from (
  select m.sequence as message_sequence, coalesce(m.position, m.sequence) as slot
  from sessions.message m
  left join sessions.turn t on m.session_id = t.session_id and m.sequence = t.message_sequence
  where m.session_id = $1 and (m.delivery = 'copied' or (t.state <> 'running' and t.undone_by is null))
  order by slot desc
  limit 1
) latest
where s.session_id = $1 and not exists (
  select 1 from sessions.summary
  join sessions.message cut on cut.session_id = summary.session_id and cut.sequence = summary.through_sequence
  left join sessions.turn covered on covered.session_id = summary.session_id
    and covered.message_sequence = summary.through_sequence
  join sessions.turn writer on writer.turn_id = summary.writer_id and writer.state = 'done'
  where summary.session_id = $1 and coalesce(cut.position, cut.sequence) >= latest.slot
    and (cut.delivery = 'copied' or (covered.state <> 'running' and covered.undone_by is null))
)
returning s.session_id;
"
  |> pog.query
  |> pog.parameter(pog.text(m_session_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The summary that a person asked for could not be made.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_compaction(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The summary that a person asked for could not be made.
update sessions.session set compact_sequence = null
where session_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_session` query
/// defined in `./src/sessions/rewind/sql/lock_session.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockSessionRow {
  LockSessionRow(session_id: String)
}

/// Accepting a message updates this row, so nothing new arrives meanwhile.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_session(
  db: pog.Connection,
  session_id: String,
) -> Result(pog.Returned(LockSessionRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(LockSessionRow(session_id:))
  }

  "-- Accepting a message updates this row, so nothing new arrives meanwhile.
select session_id
from sessions.session
where session_id = $1
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Take back an undo whose retry was refused.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn restore(
  db: pog.Connection,
  session_id: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Take back an undo whose retry was refused.
update sessions.turn set undone_by = null
where session_id = $1 and undone_by = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `undo` query
/// defined in `./src/sessions/rewind/sql/undo.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type UndoRow {
  UndoRow(turn_id: String)
}

/// The last turn that a person opened, and every turn after it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn undo(
  db: pog.Connection,
  t_session_id: String,
  undone_by: String,
) -> Result(pog.Returned(UndoRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(UndoRow(turn_id:))
  }

  "-- The last turn that a person opened, and every turn after it.
with target as (
  select coalesce(m.position, m.sequence) as slot
  from sessions.turn t
  join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
  where t.session_id = $1 and t.undone_by is null and not m.automated
  order by slot desc
  limit 1
)
update sessions.turn t set undone_by = $2
from sessions.message m, target
where t.session_id = $1 and t.undone_by is null
  and m.session_id = t.session_id and m.sequence = t.message_sequence
  and coalesce(m.position, m.sequence) >= target.slot
returning t.turn_id;
"
  |> pog.query
  |> pog.parameter(pog.text(t_session_id))
  |> pog.parameter(pog.text(undone_by))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `undone` query
/// defined in `./src/sessions/rewind/sql/undone.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type UndoneRow {
  UndoneRow(body: String, corrections: List(String))
}

/// The message of the earliest turn that the command with this key removed.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn undone(
  db: pog.Connection,
  t_session_id: String,
  t_undone_by: String,
) -> Result(pog.Returned(UndoneRow), pog.QueryError) {
  let decoder = {
    use body <- decode.field(0, decode.string)
    use corrections <- decode.field(1, decode.list(decode.string))
    decode.success(UndoneRow(body:, corrections:))
  }

  "-- The message of the earliest turn that the command with this key removed.
select m.body,
       array(
         select c.body from sessions.message c
         where c.target_turn_id = t.turn_id and c.journal_key is not null
           and not c.turn_only and not c.automated
         order by coalesce(c.position, c.sequence)
       ) as corrections
from sessions.turn t
join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.session_id = $1 and t.undone_by = $2
order by coalesce(m.position, m.sequence)
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(t_session_id))
  |> pog.parameter(pog.text(t_undone_by))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
