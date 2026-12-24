//// This module contains the code to run the sql queries defined in
//// `./src/memory/index_store/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// Runs the `change_all` query
/// defined in `./src/memory/index_store/sql/change_all.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn change_all(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into memory.index_change (record_id)
select record_id from memory.record
on conflict (record_id) do update set version = default, refused = false;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A record that changed again has another version and stays.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn delete_changes(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: List(Int),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A record that changed again has another version and stays.
delete from memory.index_change as change
using unnest($1::text[], $2::bigint[]) as done (record_id, version)
where change.record_id = done.record_id and change.version = done.version;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.int(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `empty_vectors` query
/// defined in `./src/memory/index_store/sql/empty_vectors.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn empty_vectors(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from memory.vector;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `finish_build` query
/// defined in `./src/memory/index_store/sql/finish_build.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FinishBuildRow {
  FinishBuildRow(records: Int)
}

/// Runs the `finish_build` query
/// defined in `./src/memory/index_store/sql/finish_build.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn finish_build(
  db: pog.Connection,
  lease_holder: String,
  engine: String,
) -> Result(pog.Returned(FinishBuildRow), pog.QueryError) {
  let decoder = {
    use records <- decode.field(0, decode.int)
    decode.success(FinishBuildRow(records:))
  }

  "update memory.index_state
set stage = 'ready'
where lease_holder = $1 and engine = $2 and stage = 'filling'
returning (select count(*) from memory.record) as records;
"
  |> pog.query
  |> pog.parameter(pog.text(lease_holder))
  |> pog.parameter(pog.text(engine))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `forget` query
/// defined in `./src/memory/index_store/sql/forget.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget(db: pog.Connection) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update memory.index_state set engine = null, stage = 'empty';
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_changes` query
/// defined in `./src/memory/index_store/sql/read_changes.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadChangesRow {
  ReadChangesRow(
    record_id: String,
    version: Int,
    person: Option(String),
    team: Option(String),
    text: Option(String),
  )
}

/// Changes with the records as they are now: first those of deleted records,
/// however long others wait, then the oldest. A deleted record has no text. One
/// statement, so a version and its text belong together.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_changes(
  db: pog.Connection,
  arg_1: Int,
) -> Result(pog.Returned(ReadChangesRow), pog.QueryError) {
  let decoder = {
    use record_id <- decode.field(0, decode.string)
    use version <- decode.field(1, decode.int)
    use person <- decode.field(2, decode.optional(decode.string))
    use team <- decode.field(3, decode.optional(decode.string))
    use text <- decode.field(4, decode.optional(decode.string))
    decode.success(ReadChangesRow(record_id:, version:, person:, team:, text:))
  }

  "-- Changes with the records as they are now: first those of deleted records,
-- however long others wait, then the oldest. A deleted record has no text. One
-- statement, so a version and its text belong together.
select change.record_id, change.version, record.person, record.team, record.text
from memory.index_change as change
left join memory.record as record on record.record_id = change.record_id
where not change.refused
order by record.record_id is not null, change.version
limit $1;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A record that changed again is another question to the engine.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn refuse_change(
  db: pog.Connection,
  record_id: String,
  arg_2: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A record that changed again is another question to the engine.
update memory.index_change set refused = true
where record_id = $1 and version = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(record_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `release_lease` query
/// defined in `./src/memory/index_store/sql/release_lease.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn release_lease(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update memory.index_state
set lease_holder = null, lease_until = null
where lease_holder = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `renew_lease` query
/// defined in `./src/memory/index_store/sql/renew_lease.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn renew_lease(
  db: pog.Connection,
  arg_1: String,
  arg_2: Float,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update memory.index_state
set lease_until = clock_timestamp() + make_interval(secs => $2)
where lease_holder = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.float(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `start_build` query
/// defined in `./src/memory/index_store/sql/start_build.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn start_build(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update memory.index_state
set engine = $2, stage = 'empty'
where lease_holder = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `start_filling` query
/// defined in `./src/memory/index_store/sql/start_filling.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn start_filling(
  db: pog.Connection,
  lease_holder: String,
  engine: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update memory.index_state
set stage = 'filling'
where lease_holder = $1 and engine = $2 and stage = 'empty';
"
  |> pog.query
  |> pog.parameter(pog.text(lease_holder))
  |> pog.parameter(pog.text(engine))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `take_lease` query
/// defined in `./src/memory/index_store/sql/take_lease.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TakeLeaseRow {
  TakeLeaseRow(engine: Option(String), stage: String)
}

/// Runs the `take_lease` query
/// defined in `./src/memory/index_store/sql/take_lease.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take_lease(
  db: pog.Connection,
  arg_1: String,
  arg_2: Float,
) -> Result(pog.Returned(TakeLeaseRow), pog.QueryError) {
  let decoder = {
    use engine <- decode.field(0, decode.optional(decode.string))
    use stage <- decode.field(1, decode.string)
    decode.success(TakeLeaseRow(engine:, stage:))
  }

  "update memory.index_state
set lease_holder = $1,
  lease_until = clock_timestamp() + make_interval(secs => $2)
where lease_until is null or lease_until < clock_timestamp()
returning engine, stage;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.float(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
