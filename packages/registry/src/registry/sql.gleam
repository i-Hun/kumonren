//// This module contains the code to run the sql queries defined in
//// `./src/registry/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `hold_resource` query
/// defined in `./src/registry/sql/hold_resource.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HoldResourceRow {
  HoldResourceRow(name: String)
}

/// The same row used for version and label writes. Do not wait behind a writer.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold_resource(
  db: pog.Connection,
  scope: String,
  kind: String,
  name: String,
) -> Result(pog.Returned(HoldResourceRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    decode.success(HoldResourceRow(name:))
  }

  "-- The same row used for version and label writes. Do not wait behind a writer.
select name from registry.resource
where scope = $1 and kind = $2 and name = $3
for share nowait;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(kind))
  |> pog.parameter(pog.text(name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_versions` query
/// defined in `./src/registry/sql/list_versions.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListVersionsRow {
  ListVersionsRow(
    version: Int,
    state: String,
    sha256: String,
    author: String,
    changed_by: String,
    changed_at: Timestamp,
  )
}

/// After a lock this is its own statement, so that it sees what was written
/// while the lock was awaited. Squirrel has no timestamptz, hence the cast.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_versions(
  db: pog.Connection,
  scope: String,
  kind: String,
  name: String,
  arg_4: List(String),
) -> Result(pog.Returned(ListVersionsRow), pog.QueryError) {
  let decoder = {
    use version <- decode.field(0, decode.int)
    use state <- decode.field(1, decode.string)
    use sha256 <- decode.field(2, decode.string)
    use author <- decode.field(3, decode.string)
    use changed_by <- decode.field(4, decode.string)
    use changed_at <- decode.field(5, pog.timestamp_decoder())
    decode.success(ListVersionsRow(
      version:,
      state:,
      sha256:,
      author:,
      changed_by:,
      changed_at:,
    ))
  }

  "-- After a lock this is its own statement, so that it sees what was written
-- while the lock was awaited. Squirrel has no timestamptz, hence the cast.
select
  version,
  state,
  sha256,
  author,
  changed_by,
  changed_at at time zone 'utc' as changed_at
from registry.resource_version
where scope = $1 and kind = $2 and name = $3 and scope = any($4)
order by version;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(kind))
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_resource` query
/// defined in `./src/registry/sql/lock_resource.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockResourceRow {
  LockResourceRow(name: String)
}

/// The row lock orders every change of one record. Only its owner's scope opens
/// it: for anyone else there is no row, as if the record did not exist.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_resource(
  db: pog.Connection,
  scope: String,
  kind: String,
  name: String,
  arg_4: List(String),
) -> Result(pog.Returned(LockResourceRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    decode.success(LockResourceRow(name:))
  }

  "-- The row lock orders every change of one record. Only its owner's scope opens
-- it: for anyone else there is no row, as if the record did not exist.
select name
from registry.resource
where scope = $1 and kind = $2 and name = $3 and scope = any($4)
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(kind))
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `resource_id` query
/// defined in `./src/registry/sql/resource_id.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ResourceIdRow {
  ResourceIdRow(resource_id: Int)
}

/// The immutable identity of this lifetime of the record.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn resource_id(
  db: pog.Connection,
  scope: String,
  kind: String,
  name: String,
  arg_4: List(String),
) -> Result(pog.Returned(ResourceIdRow), pog.QueryError) {
  let decoder = {
    use resource_id <- decode.field(0, decode.int)
    decode.success(ResourceIdRow(resource_id:))
  }

  "-- The immutable identity of this lifetime of the record.
select resource_id
from registry.resource
where scope = $1 and kind = $2 and name = $3 and scope = any($4);
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(kind))
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
