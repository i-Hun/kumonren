//// This module contains the code to run the sql queries defined in
//// `./src/skill_hub/erase/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// The cards of these texts, unless a proposal still shows one.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_cards(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The cards of these texts, unless a proposal still shows one.
delete from skill_hub.card c
where c.sha256 = any($1::text[])
  and not exists (
    select 1 from skill_hub.proposal p where p.sha256 = c.sha256
  );
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `erase_records` query
/// defined in `./src/skill_hub/erase/sql/erase_records.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type EraseRecordsRow {
  EraseRecordsRow(sha256: String)
}

/// The proposals, shares, retirements, imports and curator records of one scope.
/// Names the digests of the proposed texts.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_records(
  db: pog.Connection,
  scope: String,
) -> Result(pog.Returned(EraseRecordsRow), pog.QueryError) {
  let decoder = {
    use sha256 <- decode.field(0, decode.string)
    decode.success(EraseRecordsRow(sha256:))
  }

  "-- The proposals, shares, retirements, imports and curator records of one scope.
-- Names the digests of the proposed texts.
with shares as (
  delete from skill_hub.access where scope = $1
),
retirements as (
  delete from skill_hub.agent_retirement where scope = $1
),
package_skills as (
  delete from skill_hub.package_skill where scope = $1
),
packages as (
  delete from skill_hub.package where scope = $1
),
archived as (
  delete from skill_hub.archive where scope = $1
),
uses as (
  delete from skill_hub.skill_use where scope = $1
),
exclusions as (
  delete from skill_hub.curator_exclusion where scope = $1
),
settings as (
  delete from skill_hub.curator_setting
  where owner = regexp_replace($1, '^personal/', 'person/')
),
runs as (
  delete from skill_hub.curator_run where scope = $1
)
delete from skill_hub.proposal
where scope = $1 or from_scope = $1
returning sha256;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
