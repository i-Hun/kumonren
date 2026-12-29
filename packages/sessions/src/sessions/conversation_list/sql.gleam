//// This module contains the code to run the sql queries defined in
//// `./src/sessions/conversation_list/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `list_page` query
/// defined in `./src/sessions/conversation_list/sql/list_page.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListPageRow {
  ListPageRow(
    session_id: String,
    title: Option(String),
    micros: Int,
    opening: String,
  )
}

/// `$1` relies on the unnamed statements of pgo: they are planned with its
/// value. A named one would read every session and need two queries instead.
///
/// One page of conversations by the time of the last message, newest first:
/// only the sessions $2, or with $1 every session except them. Only sessions
/// before the position $3, $4 are taken. The time is compared as the integer
/// that the caller gets. A removed conversation has no message after its
/// removal, and a session without a message is none. With $6 only those with a
/// turn that runs.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_page(
  db: pog.Connection,
  arg_1: Bool,
  arg_2: List(String),
  arg_3: Int,
  arg_4: String,
  arg_5: Int,
  arg_6: Bool,
) -> Result(pog.Returned(ListPageRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    use title <- decode.field(1, decode.optional(decode.string))
    use micros <- decode.field(2, decode.int)
    use opening <- decode.field(3, decode.string)
    decode.success(ListPageRow(session_id:, title:, micros:, opening:))
  }

  "-- `$1` relies on the unnamed statements of pgo: they are planned with its
-- value. A named one would read every session and need two queries instead.
--
-- One page of conversations by the time of the last message, newest first:
-- only the sessions $2, or with $1 every session except them. Only sessions
-- before the position $3, $4 are taken. The time is compared as the integer
-- that the caller gets. A removed conversation has no message after its
-- removal, and a session without a message is none. With $6 only those with a
-- turn that runs.
with page as (
  select s.session_id, s.title, t.micros
  from sessions.session s
  -- last_sequence stays allocated even if erasure deleted the last correction.
  cross join lateral (
    select (extract(epoch from m.created_at) * 1000000)::bigint as micros
    from sessions.message m
    where m.session_id = s.session_id and m.sequence > s.removed_through
    order by m.sequence desc
    limit 1
  ) t
  where s.last_sequence > s.removed_through
    and (($1::boolean and s.session_id <> all($2::text[]))
      or (not $1::boolean and s.session_id = any($2::text[])))
    and (t.micros, s.session_id) < ($3::bigint, $4::text)
    and (not $6::boolean or exists (
      select 1 from sessions.turn running
      where running.session_id = s.session_id and running.state = 'running'))
  order by t.micros desc, s.session_id desc
  limit $5
)
-- Of the first message only its beginning after blank characters is read: the
-- same characters as in `title.gleam`.
select page.session_id, page.title, page.micros,
  left(ltrim(opening.body, E' \\t\\n\\u000b\\f\\r\\u0085\\u00a0\\u1680\\u2000\\u2001\\u2002\\u2003\\u2004\\u2005\\u2006\\u2007\\u2008\\u2009\\u200a\\u200b\\u200e\\u200f\\u2028\\u2029\\u202a\\u202b\\u202c\\u202d\\u202e\\u202f\\u205f\\u2060\\u2066\\u2067\\u2068\\u2069\\u3000\\ufeff'), 1000) as opening
from page
join sessions.message opening
  on opening.session_id = page.session_id and opening.sequence = 1
order by page.micros desc, page.session_id desc;
"
  |> pog.query
  |> pog.parameter(pog.bool(arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.int(arg_5))
  |> pog.parameter(pog.bool(arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Hides the messages that are there. The row lock puts this before or after a
/// new message, never beside it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn remove(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Hides the messages that are there. The row lock puts this before or after a
-- new message, never beside it.
update sessions.session
set removed_through = last_sequence
where session_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// What the person calls the conversation.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn rename(
  db: pog.Connection,
  arg_1: String,
  title: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- What the person calls the conversation.
update sessions.session
set title = $2
where session_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(title))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
