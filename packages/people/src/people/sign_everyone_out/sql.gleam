//// This module contains the code to run the sql queries defined in
//// `./src/people/sign_everyone_out/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Runs the `end_every_session` query
/// defined in `./src/people/sign_everyone_out/sql/end_every_session.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn end_every_session(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from people.browser_session;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The token of a backup may be spent. That somebody withdrew theirs stays.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget_every_grant(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The token of a backup may be spent. That somebody withdrew theirs stays.
delete from people.background_grant where sealed is not null;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Nobody but the local user stays confirmed. The local user has no provider
/// that could vouch for them again.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn withdraw_every_word(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Nobody but the local user stays confirmed. The local user has no provider
-- that could vouch for them again.
update people.person
set confirmed_at = null
where id <> $1 and confirmed_at is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
