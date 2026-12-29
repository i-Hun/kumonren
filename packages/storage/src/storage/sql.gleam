//// This module contains the code to run the sql queries defined in
//// `./src/storage/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Set before the first read, never on the pool session itself.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_snapshot(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Set before the first read, never on the pool session itself.
set transaction isolation level repeatable read, read only;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The part belongs to the transaction from now on.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn release_savepoint(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The part belongs to the transaction from now on.
release savepoint part;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Undoes the part, also after a failed statement, and keeps the transaction.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn rollback_to_savepoint(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Undoes the part, also after a failed statement, and keeps the transaction.
rollback to savepoint part;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The start of a part of an open transaction. Parts may nest: each of the two
/// statements below names the newest one.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn savepoint(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The start of a part of an open transaction. Parts may nest: each of the two
-- statements below names the newest one.
savepoint part;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
