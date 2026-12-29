//// This module contains the code to run the sql queries defined in
//// `./src/registry/save_draft/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// The first draft creates the record. Two first drafts at the same moment
/// wait here for each other.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_resource(
  db: pog.Connection,
  any: String,
  arg_2: String,
  arg_3: String,
  arg_4: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The first draft creates the record. Two first drafts at the same moment
-- wait here for each other.
insert into registry.resource (scope, kind, name)
select $1::text, $2::text, $3::text
where $1 = any($4)
on conflict (scope, kind, name) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(any))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Starts the next version as a draft.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_draft(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: Int,
  arg_5: String,
  arg_6: String,
  arg_7: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Starts the next version as a draft.
insert into registry.resource_version (
  scope,
  kind,
  name,
  version,
  body,
  sha256,
  author,
  changed_by
)
values ($1, $2, $3, $4, $5, $6, $7, $7);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.int(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The rules decided already; the state here only protects the row from a
/// defect in them.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn replace_draft(
  db: pog.Connection,
  scope: String,
  kind: String,
  name: String,
  version: Int,
  arg_5: String,
  arg_6: String,
  arg_7: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The rules decided already; the state here only protects the row from a
-- defect in them.
update registry.resource_version
set
  body = $5,
  sha256 = $6,
  author = $7,
  changed_by = $7,
  changed_at = clock_timestamp()
where scope = $1 and kind = $2 and name = $3 and version = $4
  and state = 'draft';
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(kind))
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.int(version))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
