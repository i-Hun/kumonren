//// This module contains the code to run the sql queries defined in
//// `./src/registry/erase/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `erase_scope` query
/// defined in `./src/registry/erase/sql/erase_scope.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type EraseScopeRow {
  EraseScopeRow(sha256: String)
}

/// Everything in one scope. Names the digests of the texts that were there.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_scope(
  db: pog.Connection,
  scope: String,
) -> Result(pog.Returned(EraseScopeRow), pog.QueryError) {
  let decoder = {
    use sha256 <- decode.field(0, decode.string)
    decode.success(EraseScopeRow(sha256:))
  }

  "-- Everything in one scope. Names the digests of the texts that were there.
with labels as (
  delete from registry.resource_label where scope = $1
),
resources as (
  delete from registry.resource where scope = $1
)
delete from registry.resource_version
where scope = $1
returning sha256;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `unused_digests` query
/// defined in `./src/registry/erase/sql/unused_digests.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type UnusedDigestsRow {
  UnusedDigestsRow(digest: String)
}

/// Which of these texts no version has any more.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn unused_digests(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(UnusedDigestsRow), pog.QueryError) {
  let decoder = {
    use digest <- decode.field(0, decode.string)
    decode.success(UnusedDigestsRow(digest:))
  }

  "-- Which of these texts no version has any more.
select given.digest::text as digest
from unnest($1::text[]) as given (digest)
where not exists (
  select 1 from registry.resource_version v where v.sha256 = given.digest
);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
