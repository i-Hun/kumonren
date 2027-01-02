//// This module contains the code to run the sql queries defined in
//// `./src/autonomy/write/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `count_other_tools` query
/// defined in `./src/autonomy/write/sql/count_other_tools.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CountOtherToolsRow {
  CountOtherToolsRow(rules: Int)
}

/// How many rules this person has for tools other than this one.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn count_other_tools(
  db: pog.Connection,
  person: String,
  arg_2: String,
) -> Result(pog.Returned(CountOtherToolsRow), pog.QueryError) {
  let decoder = {
    use rules <- decode.field(0, decode.int)
    decode.success(CountOtherToolsRow(rules:))
  }

  "-- How many rules this person has for tools other than this one.
select count(*) as rules
from autonomy.tool_rule
where person = $1 and tool <> $2;
"
  |> pog.query
  |> pog.parameter(pog.text(person))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `drop_conversation` query
/// defined in `./src/autonomy/write/sql/drop_conversation.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_conversation(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from autonomy.conversation where session_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `drop_difference` query
/// defined in `./src/autonomy/write/sql/drop_difference.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_difference(
  db: pog.Connection,
  person: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from autonomy.difference where person = $1 and aspect = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(person))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `drop_differences` query
/// defined in `./src/autonomy/write/sql/drop_differences.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_differences(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from autonomy.difference where person = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// What the person wants to be asked about stays when they change the mode.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_freeing_differences(
  db: pog.Connection,
  person: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- What the person wants to be asked about stays when they change the mode.
delete from autonomy.difference where person = $1 and value = 'agent';
"
  |> pog.query
  |> pog.parameter(pog.text(person))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `drop_freeing_tools` query
/// defined in `./src/autonomy/write/sql/drop_freeing_tools.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_freeing_tools(
  db: pog.Connection,
  person: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from autonomy.tool_rule where person = $1 and value = 'agent';
"
  |> pog.query
  |> pog.parameter(pog.text(person))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `drop_tool` query
/// defined in `./src/autonomy/write/sql/drop_tool.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_tool(
  db: pog.Connection,
  person: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from autonomy.tool_rule where person = $1 and tool = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(person))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_person` query
/// defined in `./src/autonomy/write/sql/lock_person.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockPersonRow {
  LockPersonRow(mode: String)
}

/// The mode of this person, empty when they chose none, with their row locked
/// until the transaction ends.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_person(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(LockPersonRow), pog.QueryError) {
  let decoder = {
    use mode <- decode.field(0, decode.string)
    decode.success(LockPersonRow(mode:))
  }

  "-- The mode of this person, empty when they chose none, with their row locked
-- until the transaction ends.
insert into autonomy.person (person)
values ($1)
on conflict (person) do update set mode = autonomy.person.mode
returning coalesce(mode, '') as mode;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A message of the person has set a mode in this conversation.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_used(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A message of the person has set a mode in this conversation.
insert into autonomy.change (person, session_id, used_sequence)
values ($1, $2, $3)
on conflict (person, session_id) do update
set used_sequence = greatest(autonomy.change.used_sequence, excluded.used_sequence);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The person has changed this in the web UI. An empty session is their settings.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_web(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The person has changed this in the web UI. An empty session is their settings.
insert into autonomy.change (person, session_id, web_at)
values ($1, $2, clock_timestamp())
on conflict (person, session_id) do update set web_at = excluded.web_at;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `put_conversation` query
/// defined in `./src/autonomy/write/sql/put_conversation.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn put_conversation(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into autonomy.conversation (session_id, person, mode, quote)
values ($1, $2, $3, nullif($4::text, ''))
on conflict (session_id) do update
set person = excluded.person, mode = excluded.mode, quote = excluded.quote;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `put_difference` query
/// defined in `./src/autonomy/write/sql/put_difference.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn put_difference(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into autonomy.difference (person, aspect, value)
values ($1, $2, $3)
on conflict (person, aspect) do update set value = excluded.value;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `put_tool` query
/// defined in `./src/autonomy/write/sql/put_tool.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn put_tool(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into autonomy.tool_rule (person, tool, value)
values ($1, $2, $3)
on conflict (person, tool) do update set value = excluded.value;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `set_mode` query
/// defined in `./src/autonomy/write/sql/set_mode.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_mode(
  db: pog.Connection,
  arg_1: String,
  mode: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update autonomy.person set mode = $2 where person = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(mode))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
