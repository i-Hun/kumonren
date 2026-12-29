//// This module contains the code to run the sql queries defined in
//// `./src/registry/version_snapshot/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Also exclude writes directly to the versions table without blocking reads.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_resource_versions(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Also exclude writes directly to the versions table without blocking reads.
lock table registry.resource_version in share row exclusive mode nowait;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Normal registry writes (including label moves) lock the resource row first.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_resources(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Normal registry writes (including label moves) lock the resource row first.
lock table registry.resource in exclusive mode nowait;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `published_skill_bodies` query
/// defined in `./src/registry/version_snapshot/sql/published_skill_bodies.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PublishedSkillBodiesRow {
  PublishedSkillBodiesRow(body: String)
}

/// Digest identity deduplicates the same body across versions and scopes.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn published_skill_bodies(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(PublishedSkillBodiesRow), pog.QueryError) {
  let decoder = {
    use body <- decode.field(0, decode.string)
    decode.success(PublishedSkillBodiesRow(body:))
  }

  "-- Digest identity deduplicates the same body across versions and scopes.
select distinct on (sha256) body
from registry.resource_version
where kind = 'skill' and state = 'published' and sha256 = any($1);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
