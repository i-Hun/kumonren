//// This module contains the code to run the sql queries defined in
//// `./src/skill_hub/skill_state/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import gleam/time/timestamp.{type Timestamp}
import pog

/// Writes nothing when the skill is already in the wanted state.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_archive_change(
  db: pog.Connection,
  scope: String,
  name: String,
  arg_3: Bool,
  arg_4: String,
  arg_5: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Writes nothing when the skill is already in the wanted state.
with last as (
  select change, archived
  from skill_hub.archive
  where scope = $1 and name = $2
  order by change desc
  limit 1
)
insert into skill_hub.archive (scope, name, change, archived, run_id, changed_by)
select
  $1,
  $2,
  coalesce((select change from last), 0) + 1,
  $3::boolean,
  nullif($4::text, ''),
  $5
where coalesce((select archived from last), false) <> $3::boolean;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.bool(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `add_exclusion` query
/// defined in `./src/skill_hub/skill_state/sql/add_exclusion.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_exclusion(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into skill_hub.curator_exclusion (scope, name, excluded_by)
values ($1, $2, $3)
on conflict (scope, name) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `delete_exclusion` query
/// defined in `./src/skill_hub/skill_state/sql/delete_exclusion.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn delete_exclusion(
  db: pog.Connection,
  scope: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from skill_hub.curator_exclusion where scope = $1 and name = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_archived` query
/// defined in `./src/skill_hub/skill_state/sql/list_archived.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListArchivedRow {
  ListArchivedRow(
    scope: String,
    name: String,
    run_id: Option(String),
    changed_by: String,
    changed_at: Timestamp,
  )
}

/// The skills of these scopes that are archived now.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_archived(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(ListArchivedRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use run_id <- decode.field(2, decode.optional(decode.string))
    use changed_by <- decode.field(3, decode.string)
    use changed_at <- decode.field(4, pog.timestamp_decoder())
    decode.success(ListArchivedRow(
      scope:,
      name:,
      run_id:,
      changed_by:,
      changed_at:,
    ))
  }

  "-- The skills of these scopes that are archived now.
select scope, name, run_id, changed_by,
  changed_at at time zone 'utc' as changed_at
from (
  select distinct on (scope, name) *
  from skill_hub.archive
  where scope = any($1::text[])
  order by scope, name, change desc
) as last
where archived
order by scope, name;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_exclusions` query
/// defined in `./src/skill_hub/skill_state/sql/list_exclusions.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListExclusionsRow {
  ListExclusionsRow(scope: String, name: String)
}

/// Runs the `list_exclusions` query
/// defined in `./src/skill_hub/skill_state/sql/list_exclusions.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_exclusions(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(ListExclusionsRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    decode.success(ListExclusionsRow(scope:, name:))
  }

  "select scope, name
from skill_hub.curator_exclusion
where scope = any($1::text[])
order by scope, name;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_uses` query
/// defined in `./src/skill_hub/skill_state/sql/list_uses.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListUsesRow {
  ListUsesRow(scope: String, name: String, last_used_at: Timestamp, uses: Int)
}

/// Runs the `list_uses` query
/// defined in `./src/skill_hub/skill_state/sql/list_uses.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_uses(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(ListUsesRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use last_used_at <- decode.field(2, pog.timestamp_decoder())
    use uses <- decode.field(3, decode.int)
    decode.success(ListUsesRow(scope:, name:, last_used_at:, uses:))
  }

  "select scope, name, last_used_at at time zone 'utc' as last_used_at, uses
from skill_hub.skill_use
where scope = any($1::text[])
order by scope, name;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_archive` query
/// defined in `./src/skill_hub/skill_state/sql/lock_archive.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockArchiveRow {
  LockArchiveRow(locked: Bool)
}

/// Serializes archive and restore for this skill until the transaction ends.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_archive(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(LockArchiveRow), pog.QueryError) {
  let decoder = {
    use locked <- decode.field(0, decode.bool)
    decode.success(LockArchiveRow(locked:))
  }

  "-- Serializes archive and restore for this skill until the transaction ends.
select true as locked from pg_advisory_xact_lock(
  hashtextextended(jsonb_build_array('skill_hub.archive'::text, $1::text, $2::text)::text, 0)
);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_archive_state` query
/// defined in `./src/skill_hub/skill_state/sql/read_archive_state.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadArchiveStateRow {
  ReadArchiveStateRow(change: Int, archived: Bool)
}

/// The latest revision is the authoritative archive state.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_archive_state(
  db: pog.Connection,
  scope: String,
  name: String,
) -> Result(pog.Returned(ReadArchiveStateRow), pog.QueryError) {
  let decoder = {
    use change <- decode.field(0, decode.int)
    use archived <- decode.field(1, decode.bool)
    decode.success(ReadArchiveStateRow(change:, archived:))
  }

  "-- The latest revision is the authoritative archive state.
select change, archived
from skill_hub.archive
where scope = $1 and name = $2
order by change desc
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `record_use` query
/// defined in `./src/skill_hub/skill_state/sql/record_use.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn record_use(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into skill_hub.skill_use (scope, name)
values ($1, $2)
on conflict (scope, name) do update
set last_used_at = clock_timestamp(), uses = skill_hub.skill_use.uses + 1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `try_hold_archive` query
/// defined in `./src/skill_hub/skill_state/sql/try_hold_archive.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TryHoldArchiveRow {
  TryHoldArchiveRow(acquired: Bool)
}

/// The archive/restore lock, held for a publication decision without waiting.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn try_hold_archive(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(TryHoldArchiveRow), pog.QueryError) {
  let decoder = {
    use acquired <- decode.field(0, decode.bool)
    decode.success(TryHoldArchiveRow(acquired:))
  }

  "-- The archive/restore lock, held for a publication decision without waiting.
select pg_try_advisory_xact_lock_shared(
  hashtextextended(jsonb_build_array('skill_hub.archive'::text, $1::text, $2::text)::text, 0)
) as acquired;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
