//// This module contains the code to run the sql queries defined in
//// `./src/erasure/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Runs the `disk_removed` query
/// defined in `./src/erasure/sql/disk_removed.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn disk_removed(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update erasure.tombstone
set disks = array_remove(disks, $1::text)
where $1::text = any(disks);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `is_applied` query
/// defined in `./src/erasure/sql/is_applied.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type IsAppliedRow {
  IsAppliedRow(subject: String)
}

/// Whether this database holds that erasure or a later one of the same subject.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn is_applied(
  db: pog.Connection,
  kind: String,
  subject: String,
  arg_3: Int,
) -> Result(pog.Returned(IsAppliedRow), pog.QueryError) {
  let decoder = {
    use subject <- decode.field(0, decode.string)
    decode.success(IsAppliedRow(subject:))
  }

  "-- Whether this database holds that erasure or a later one of the same subject.
select subject
from erasure.tombstone
where kind = $1 and subject = $2 and erased_at >= $3;
"
  |> pog.query
  |> pog.parameter(pog.text(kind))
  |> pog.parameter(pog.text(subject))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `last_erased` query
/// defined in `./src/erasure/sql/last_erased.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LastErasedRow {
  LastErasedRow(erased_at: Int)
}

/// Runs the `last_erased` query
/// defined in `./src/erasure/sql/last_erased.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn last_erased(
  db: pog.Connection,
  kind: String,
  arg_2: String,
) -> Result(pog.Returned(LastErasedRow), pog.QueryError) {
  let decoder = {
    use erased_at <- decode.field(0, decode.int)
    decode.success(LastErasedRow(erased_at:))
  }

  "select erased_at from erasure.tombstone where kind = $1 and subject = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(kind))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_tombstones` query
/// defined in `./src/erasure/sql/list_tombstones.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListTombstonesRow {
  ListTombstonesRow(kind: String, subject: String, erased_at: Int)
}

/// All of them, for the file that a restore reads.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_tombstones(
  db: pog.Connection,
) -> Result(pog.Returned(ListTombstonesRow), pog.QueryError) {
  let decoder = {
    use kind <- decode.field(0, decode.string)
    use subject <- decode.field(1, decode.string)
    use erased_at <- decode.field(2, decode.int)
    decode.success(ListTombstonesRow(kind:, subject:, erased_at:))
  }

  "-- All of them, for the file that a restore reads.
select kind, subject, erased_at
from erasure.tombstone
order by erased_at, kind, subject;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `pending_disks` query
/// defined in `./src/erasure/sql/pending_disks.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PendingDisksRow {
  PendingDisksRow(disk: String)
}

/// The disks that are still to be removed.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn pending_disks(
  db: pog.Connection,
) -> Result(pog.Returned(PendingDisksRow), pog.QueryError) {
  let decoder = {
    use disk <- decode.field(0, decode.string)
    decode.success(PendingDisksRow(disk:))
  }

  "-- The disks that are still to be removed.
select distinct disk::text as disk
from erasure.tombstone, unnest(disks) as disk;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// One row for each subject. A later erasure moves its time on and adds disks.
/// A time of 0 is now.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn record(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
  arg_4: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- One row for each subject. A later erasure moves its time on and adds disks.
-- A time of 0 is now.
insert into erasure.tombstone as t (kind, subject, erased_at, disks)
values (
  $1,
  $2,
  coalesce(
    nullif($3::bigint, 0),
    (extract(epoch from clock_timestamp()) * 1000000)::bigint
  ),
  $4::text[]
)
on conflict (kind, subject) do update
set erased_at = greatest(t.erased_at, excluded.erased_at),
  disks = array(select distinct unnest(t.disks || excluded.disks));
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
