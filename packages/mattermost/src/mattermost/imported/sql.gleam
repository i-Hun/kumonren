//// This module contains the code to run the sql queries defined in
//// `./src/mattermost/imported/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Runs the `insert_link` query
/// defined in `./src/mattermost/imported/sql/insert_link.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_link(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into mattermost.account (surface, mattermost_user_id, person_id)
values ($1, $2, $3);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `links_of` query
/// defined in `./src/mattermost/imported/sql/links_of.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LinksOfRow {
  LinksOfRow(
    person_of_account: String,
    account_of_person: String,
    imported_before: Bool,
  )
}

/// Whom the account $1 and the person $2 are linked to now on
/// the chat $3, and whether this link came from an import before.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn links_of(
  db: pog.Connection,
  mattermost_user_id: String,
  person_id: String,
  surface: String,
) -> Result(pog.Returned(LinksOfRow), pog.QueryError) {
  let decoder = {
    use person_of_account <- decode.field(0, decode.string)
    use account_of_person <- decode.field(1, decode.string)
    use imported_before <- decode.field(2, decode.bool)
    decode.success(LinksOfRow(
      person_of_account:,
      account_of_person:,
      imported_before:,
    ))
  }

  "-- Whom the account $1 and the person $2 are linked to now on
-- the chat $3, and whether this link came from an import before.
select
  coalesce((
    select person_id from mattermost.account
    where surface = $3 and mattermost_user_id = $1
  ), '') as person_of_account,
  coalesce((
    select mattermost_user_id from mattermost.account
    where surface = $3 and person_id = $2
  ), '') as account_of_person,
  exists (
    select 1 from mattermost.imported_account
    where surface = $3 and mattermost_user_id = $1 and person_id = $2
  ) as imported_before;
"
  |> pog.query
  |> pog.parameter(pog.text(mattermost_user_id))
  |> pog.parameter(pog.text(person_id))
  |> pog.parameter(pog.text(surface))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// No post written before now, plus the overlap $1 of the reader, is read, by the
/// clock of the database. The floor never goes back.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_from_now(
  db: pog.Connection,
  arg_1: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- No post written before now, plus the overlap $1 of the reader, is read, by the
-- clock of the database. The floor never goes back.
insert into mattermost.restored (floor_ms)
values ((extract(epoch from clock_timestamp()) * 1000)::bigint + $1)
on conflict (only_row)
do update set floor_ms = greatest(mattermost.restored.floor_ms, excluded.floor_ms);
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `remember_link` query
/// defined in `./src/mattermost/imported/sql/remember_link.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn remember_link(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into mattermost.imported_account (surface, mattermost_user_id, person_id)
values ($1, $2, $3)
on conflict do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
