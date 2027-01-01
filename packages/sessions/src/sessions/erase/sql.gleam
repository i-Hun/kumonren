//// This module contains the code to run the sql queries defined in
//// `./src/sessions/erase/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `all_conversations` query
/// defined in `./src/sessions/erase/sql/all_conversations.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AllConversationsRow {
  AllConversationsRow(session_id: String)
}

/// Every conversation that has a row here.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn all_conversations(
  db: pog.Connection,
) -> Result(pog.Returned(AllConversationsRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(AllConversationsRow(session_id:))
  }

  "-- Every conversation that has a row here.
select session_id
from sessions.session
order by session_id;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `erase` query
/// defined in `./src/sessions/erase/sql/erase.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type EraseRow {
  EraseRow(turn_id: String, disk: String)
}

/// Everything of these conversations in one statement, so that the keys between
/// messages and turns are checked at its end. Names each turn and, if its own
/// sandbox was not removed yet, that sandbox.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(EraseRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use disk <- decode.field(1, decode.string)
    decode.success(EraseRow(turn_id:, disk:))
  }

  "-- Everything of these conversations in one statement, so that the keys between
-- messages and turns are checked at its end. Names each turn and, if its own
-- sandbox was not removed yet, that sandbox.
with turns as (
  select turn_id from sessions.turn where session_id = any($1::text[])
),
answers as (
  delete from sessions.answer where turn_id in (select turn_id from turns)
),
claims as (
  delete from sessions.claim_request where turn_id in (select turn_id from turns)
),
operations as (
  delete from sessions.sandbox_operation
  where turn_id in (select turn_id from turns)
),
summaries as (
  delete from sessions.summary where session_id = any($1::text[])
),
messages as (
  delete from sessions.message where session_id = any($1::text[])
),
conversations as (
  delete from sessions.session where session_id = any($1::text[])
)
delete from sessions.turn
where session_id = any($1::text[])
returning turn_id, coalesce(
  case
    when sandbox_name = sessions.turn_sandbox(turn_id)
      and sandbox_removed_at is null
    then sandbox_name
  end,
  ''
) as disk;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `erase_corrections` query
/// defined in `./src/sessions/erase/sql/erase_corrections.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type EraseCorrectionsRow {
  EraseCorrectionsRow(turn_id: Option(String))
}

/// Never erase the other member's opening, answer, or unrelated messages.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_corrections(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: List(Int),
) -> Result(pog.Returned(EraseCorrectionsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.optional(decode.string))
    decode.success(EraseCorrectionsRow(turn_id:))
  }

  "-- Never erase the other member's opening, answer, or unrelated messages.
with removed as (
  delete from sessions.message m using unnest($1::text[], $2::bigint[]) as sent(session_id, sequence)
  where m.session_id = sent.session_id and m.sequence = sent.sequence
    and m.request_key like 'task-comment/%'
  returning m.session_id, m.target_turn_id, m.journal_key
), summaries as (
  delete from sessions.summary where session_id in (
    select session_id from removed where journal_key is not null
  )
)
select distinct target_turn_id as turn_id from removed where journal_key is not null;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.int(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `known` query
/// defined in `./src/sessions/erase/sql/known.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type KnownRow {
  KnownRow(session_id: String)
}

/// Which of these conversations have a row here.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn known(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(KnownRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(KnownRow(session_id:))
  }

  "-- Which of these conversations have a row here.
select session_id
from sessions.session
where session_id = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_erased` query
/// defined in `./src/sessions/erase/sql/lock_erased.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockErasedRow {
  LockErasedRow(session_id: String)
}

/// Holds the conversations, so that no message or turn comes while they are erased.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_erased(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(LockErasedRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(LockErasedRow(session_id:))
  }

  "-- Holds the conversations, so that no message or turn comes while they are erased.
select session_id
from sessions.session
where session_id = any($1::text[])
order by session_id
for update;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `quiet` query
/// defined in `./src/sessions/erase/sql/quiet.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type QuietRow {
  QuietRow(session_id: String)
}

/// Conversations without a message or an answer for this many days. The newest
/// message rules out most of the others through one step in the index, so the
/// whole history is read only of those that are about to go.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn quiet(
  db: pog.Connection,
  arg_1: Int,
  arg_2: Int,
) -> Result(pog.Returned(QuietRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(QuietRow(session_id:))
  }

  "-- Conversations without a message or an answer for this many days. The newest
-- message rules out most of the others through one step in the index, so the
-- whole history is read only of those that are about to go.
select s.session_id
from sessions.session s
where s.created_at < clock_timestamp() - $1::int * interval '1 day'
  and not exists (
    select 1 from sessions.turn t
    where t.session_id = s.session_id and t.state = 'running'
  )
  and case
    when (
      select m.created_at from sessions.message m
      where m.session_id = s.session_id
      order by m.sequence desc limit 1
    ) >= clock_timestamp() - $1::int * interval '1 day' then false
    else greatest(
      s.created_at,
      (select max(m.created_at) from sessions.message m
        where m.session_id = s.session_id),
      (select max(t.finished_at) from sessions.turn t
        where t.session_id = s.session_id)
    ) < clock_timestamp() - $1::int * interval '1 day'
  end
order by s.session_id
limit $2;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `unfinished` query
/// defined in `./src/sessions/erase/sql/unfinished.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type UnfinishedRow {
  UnfinishedRow(turn_id: String, session_id: String, running: Bool)
}

/// Turns that still run, and ended ones with a sandbox operation that is open.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn unfinished(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(UnfinishedRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use session_id <- decode.field(1, decode.string)
    use running <- decode.field(2, decode.bool)
    decode.success(UnfinishedRow(turn_id:, session_id:, running:))
  }

  "-- Turns that still run, and ended ones with a sandbox operation that is open.
select t.turn_id, t.session_id, t.state = 'running' as running
from sessions.turn t
where t.session_id = any($1::text[])
  and (
    t.state = 'running'
    or exists (
      select 1 from sessions.sandbox_operation o
      where o.turn_id = t.turn_id and o.finished_at is null
    )
  )
order by t.turn_id;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
