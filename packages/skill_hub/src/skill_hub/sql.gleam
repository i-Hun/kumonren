//// This module contains the code to run the sql queries defined in
//// `./src/skill_hub/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `find_cards` query
/// defined in `./src/skill_hub/sql/find_cards.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindCardsRow {
  FindCardsRow(sha256: String, name: String, description: String, agent: Bool)
}

/// The cards of those texts that passed the check.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_cards(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(FindCardsRow), pog.QueryError) {
  let decoder = {
    use sha256 <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use description <- decode.field(2, decode.string)
    use agent <- decode.field(3, decode.bool)
    decode.success(FindCardsRow(sha256:, name:, description:, agent:))
  }

  "-- The cards of those texts that passed the check.
select sha256, name, description, agent
from skill_hub.card
where sha256 = any($1);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_proposal` query
/// defined in `./src/skill_hub/sql/find_proposal.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindProposalRow {
  FindProposalRow(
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
    body: String,
  )
}

/// One proposal with its text, for the same people as in the list.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_proposal(
  db: pog.Connection,
  p_id: String,
  arg_2: List(String),
  arg_3: List(String),
) -> Result(pog.Returned(FindProposalRow), pog.QueryError) {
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
    use body <- decode.field(12, decode.string)
    decode.success(FindProposalRow(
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
      body:,
    ))
  }

  "-- One proposal with its text, for the same people as in the list.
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
  p.decided_by,
  p.body
from skill_hub.proposal p
where p.id = $1
  and (
    p.scope = any($2)
    or (
      p.from_scope = any($2)
      and (
        p.scope = any($3)
        or (p.scope, p.name) in (
          select s.scope, s.name
          from skill_hub.shared s
          where s.with_scope = any($3)
        )
      )
    )
  );
"
  |> pog.query
  |> pog.parameter(pog.text(p_id))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_shared` query
/// defined in `./src/skill_hub/sql/list_shared.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListSharedRow {
  ListSharedRow(scope: String, name: String, archived: Bool)
}

/// Skills of other scopes that one of these scopes may use now, and, marked,
/// the archived ones among all that these scopes may use. One statement, because
/// every list asks. Squirrel takes a column of a view for one that may be null,
/// so the names come from the table.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_shared(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(ListSharedRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use archived <- decode.field(2, decode.bool)
    decode.success(ListSharedRow(scope:, name:, archived:))
  }

  "-- Skills of other scopes that one of these scopes may use now, and, marked,
-- the archived ones among all that these scopes may use. One statement, because
-- every list asks. Squirrel takes a column of a view for one that may be null,
-- so the names come from the table.
with shared as (
  select distinct a.scope, a.name
  from skill_hub.access a
  join skill_hub.shared s
    on s.scope = a.scope and s.name = a.name and s.with_scope = a.with_scope
  where s.with_scope = any($1)
),
latest as (
  select distinct on (scope, name) scope, name, archived
  from skill_hub.archive
  where scope = any($1) or scope in (select scope from shared)
  order by scope, name, change desc
)
select scope, name, false as archived from shared
union all
select scope, name, true as archived from latest where archived;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_agent` query
/// defined in `./src/skill_hub/sql/lock_agent.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockAgentRow {
  LockAgentRow(locked: Bool)
}

/// Separate statement: after waiting, read the decision in a fresh snapshot.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_agent(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(LockAgentRow), pog.QueryError) {
  let decoder = {
    use locked <- decode.field(0, decode.bool)
    decode.success(LockAgentRow(locked:))
  }

  "-- Separate statement: after waiting, read the decision in a fresh snapshot.
select true as locked from pg_advisory_xact_lock(
  hashtextextended('skill_hub.agent:' || $1::text || '/' || $2::text, 0)
);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
