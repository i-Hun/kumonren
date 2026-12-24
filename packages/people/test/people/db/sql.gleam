//// This module contains the code to run the sql queries defined in
//// `./test/people/db/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// As if the session of this digest had begun, was last used and was confirmed so
/// many seconds ago.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn age_session(
  db: pog.Connection,
  arg_1: String,
  arg_2: Float,
  arg_3: Float,
  arg_4: Float,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- As if the session of this digest had begun, was last used and was confirmed so
-- many seconds ago.
update people.browser_session
set
  started_at = clock_timestamp() - make_interval(secs => $2),
  seen_at = clock_timestamp() - make_interval(secs => $3),
  confirmed_at = clock_timestamp() - make_interval(secs => $4)
where id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.float(arg_2))
  |> pog.parameter(pog.float(arg_3))
  |> pog.parameter(pog.float(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `age_word` query
/// defined in `./test/people/db/sql/age_word.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn age_word(
  db: pog.Connection,
  arg_1: String,
  arg_2: Float,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update people.person
set confirmed_at = clock_timestamp() - make_interval(secs => $2)
where id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.float(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `count_sessions` query
/// defined in `./test/people/db/sql/count_sessions.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CountSessionsRow {
  CountSessionsRow(sessions: Int)
}

/// Runs the `count_sessions` query
/// defined in `./test/people/db/sql/count_sessions.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn count_sessions(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(CountSessionsRow), pog.QueryError) {
  let decoder = {
    use sessions <- decode.field(0, decode.int)
    decode.success(CountSessionsRow(sessions:))
  }

  "select count(*)::integer as sessions
from people.browser_session
where person_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A request that began to ask the provider so many seconds ago and died.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn keep_asking(
  db: pog.Connection,
  arg_1: String,
  arg_2: Float,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A request that began to ask the provider so many seconds ago and died.
update people.browser_session
set asking_since = clock_timestamp() - make_interval(secs => $2)
where id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.float(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_row` query
/// defined in `./test/people/db/sql/read_row.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadRowRow {
  ReadRowRow(content: String)
}

/// The whole row as text, to look for a secret in it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_row(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadRowRow), pog.QueryError) {
  let decoder = {
    use content <- decode.field(0, decode.string)
    decode.success(ReadRowRow(content:))
  }

  "-- The whole row as text, to look for a secret in it.
select s::text as content from people.browser_session s where id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `save_person_before_admission` query
/// defined in `./test/people/db/sql/save_person_before_admission.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SavePersonBeforeAdmissionRow {
  SavePersonBeforeAdmissionRow(id: String, name: String)
}

/// How a hub from before the column `admitted_at` writes a person. It runs next to
/// this one during an update.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn save_person_before_admission(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
) -> Result(pog.Returned(SavePersonBeforeAdmissionRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    decode.success(SavePersonBeforeAdmissionRow(id:, name:))
  }

  "-- How a hub from before the column `admitted_at` writes a person. It runs next to
-- this one during an update.
insert into people.person (id, issuer, subject, name, confirmed_at)
values ($1, $2, $3, $4, clock_timestamp())
on conflict (issuer, subject) do update
set
  name = excluded.name,
  confirmed_at = clock_timestamp()
where people.person.disabled_at is null
returning id, name;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
