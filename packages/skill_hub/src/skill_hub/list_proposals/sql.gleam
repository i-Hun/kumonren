//// This module contains the code to run the sql queries defined in
//// `./src/skill_hub/list_proposals/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `list_proposals` query
/// defined in `./src/skill_hub/list_proposals/sql/list_proposals.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListProposalsRow {
  ListProposalsRow(
    id: String,
    scope: String,
    name: String,
    from_scope: String,
    base: Int,
    sha256: String,
    note: String,
    proposed_by: String,
    proposed_at: Timestamp,
    version: Option(Int),
    answer: Option(String),
    decided_by: Option(String),
  )
}

/// Proposals to skills of the scopes $1, and those that these scopes sent while
/// one of the scopes $2 may still use the skill.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_proposals(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: List(String),
) -> Result(pog.Returned(ListProposalsRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use scope <- decode.field(1, decode.string)
    use name <- decode.field(2, decode.string)
    use from_scope <- decode.field(3, decode.string)
    use base <- decode.field(4, decode.int)
    use sha256 <- decode.field(5, decode.string)
    use note <- decode.field(6, decode.string)
    use proposed_by <- decode.field(7, decode.string)
    use proposed_at <- decode.field(8, pog.timestamp_decoder())
    use version <- decode.field(9, decode.optional(decode.int))
    use answer <- decode.field(10, decode.optional(decode.string))
    use decided_by <- decode.field(11, decode.optional(decode.string))
    decode.success(ListProposalsRow(
      id:,
      scope:,
      name:,
      from_scope:,
      base:,
      sha256:,
      note:,
      proposed_by:,
      proposed_at:,
      version:,
      answer:,
      decided_by:,
    ))
  }

  "-- Proposals to skills of the scopes $1, and those that these scopes sent while
-- one of the scopes $2 may still use the skill.
select
  p.id,
  p.scope,
  p.name,
  p.from_scope,
  p.base,
  p.sha256,
  p.note,
  p.proposed_by,
  p.proposed_at at time zone 'utc' as proposed_at,
  p.version,
  p.answer,
  p.decided_by
from skill_hub.proposal p
where p.scope = any($1)
  or (
    p.from_scope = any($1)
    and (
      p.scope = any($2)
      or (p.scope, p.name) in (
        select s.scope, s.name
        from skill_hub.shared s
        where s.with_scope = any($2)
      )
    )
  )
order by p.proposed_at, p.id;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
