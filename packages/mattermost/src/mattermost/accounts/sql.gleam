//// This module contains the code to run the sql queries defined in
//// `./src/mattermost/accounts/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// One open code for each person.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_code(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- One open code for each person.
insert into mattermost.link_code (digest, person_id, expires_at)
values ($1, $2, clock_timestamp() + make_interval(secs => $3::int))
on conflict (person_id)
do update set digest = excluded.digest, expires_at = excluded.expires_at;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Link an account to a person.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_link(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Link an account to a person.
insert into mattermost.account (surface, mattermost_user_id, person_id)
values ($1, $2, $3);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The open code of a person, and codes that nobody can use any more.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_codes(
  db: pog.Connection,
  person_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The open code of a person, and codes that nobody can use any more.
delete from mattermost.link_code
where person_id = $1 or expires_at <= clock_timestamp();
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `person_of` query
/// defined in `./src/mattermost/accounts/sql/person_of.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PersonOfRow {
  PersonOfRow(person_id: String)
}

/// The person behind an account of a chat.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn person_of(
  db: pog.Connection,
  surface: String,
  arg_2: String,
) -> Result(pog.Returned(PersonOfRow), pog.QueryError) {
  let decoder = {
    use person_id <- decode.field(0, decode.string)
    decode.success(PersonOfRow(person_id:))
  }

  "-- The person behind an account of a chat.
select person_id from mattermost.account
where surface = $1 and mattermost_user_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(surface))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The old link of this person and of this account on this chat.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn remove_links(
  db: pog.Connection,
  surface: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The old link of this person and of this account on this chat.
delete from mattermost.account
where surface = $1 and (person_id = $2 or mattermost_user_id = $3);
"
  |> pog.query
  |> pog.parameter(pog.text(surface))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `take_code` query
/// defined in `./src/mattermost/accounts/sql/take_code.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TakeCodeRow {
  TakeCodeRow(person_id: String)
}

/// A code works once, until it expires.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take_code(
  db: pog.Connection,
  digest: String,
) -> Result(pog.Returned(TakeCodeRow), pog.QueryError) {
  let decoder = {
    use person_id <- decode.field(0, decode.string)
    decode.success(TakeCodeRow(person_id:))
  }

  "-- A code works once, until it expires.
delete from mattermost.link_code
where digest = $1 and expires_at > clock_timestamp()
returning person_id;
"
  |> pog.query
  |> pog.parameter(pog.text(digest))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
