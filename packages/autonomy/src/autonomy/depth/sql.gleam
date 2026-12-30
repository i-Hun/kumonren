//// This module contains the code to run the sql queries defined in
//// `./src/autonomy/depth/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `delegation_depth` query
/// defined in `./src/autonomy/depth/sql/delegation_depth.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type DelegationDepthRow {
  DelegationDepthRow(delegation_depth: Int)
}

/// Runs the `delegation_depth` query
/// defined in `./src/autonomy/depth/sql/delegation_depth.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn delegation_depth(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(DelegationDepthRow), pog.QueryError) {
  let decoder = {
    use delegation_depth <- decode.field(0, decode.int)
    decode.success(DelegationDepthRow(delegation_depth:))
  }

  "select delegation_depth from autonomy.person where person = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_delegation_depth` query
/// defined in `./src/autonomy/depth/sql/lock_delegation_depth.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockDelegationDepthRow {
  LockDelegationDepthRow(delegation_depth: Int)
}

/// The person may not lower the ceiling between this check and committing a split.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_delegation_depth(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(LockDelegationDepthRow), pog.QueryError) {
  let decoder = {
    use delegation_depth <- decode.field(0, decode.int)
    decode.success(LockDelegationDepthRow(delegation_depth:))
  }

  "-- The person may not lower the ceiling between this check and committing a split.
insert into autonomy.person (person) values ($1)
on conflict (person) do update set delegation_depth = autonomy.person.delegation_depth
returning delegation_depth;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `set_delegation_depth` query
/// defined in `./src/autonomy/depth/sql/set_delegation_depth.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_delegation_depth(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into autonomy.person (person, delegation_depth) values ($1, $2)
on conflict (person) do update set delegation_depth = excluded.delegation_depth;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
