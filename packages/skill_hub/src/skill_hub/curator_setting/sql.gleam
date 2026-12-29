//// This module contains the code to run the sql queries defined in
//// `./src/skill_hub/curator_setting/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `lock_rebuild_settings` query
/// defined in `./src/skill_hub/curator_setting/sql/lock_rebuild_settings.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockRebuildSettingsRow {
  LockRebuildSettingsRow(locked: Bool)
}

/// Hold both effective settings stable while a rewrite is written.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_rebuild_settings(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(LockRebuildSettingsRow), pog.QueryError) {
  let decoder = {
    use locked <- decode.field(0, decode.bool)
    decode.success(LockRebuildSettingsRow(locked:))
  }

  "-- Hold both effective settings stable while a rewrite is written.
select true as locked from
  pg_advisory_xact_lock_shared(hashtextextended('skill_hub.curator_setting:installation', 0)) as installation,
  pg_advisory_xact_lock_shared(hashtextextended('skill_hub.curator_setting:' || $1::text, 0)) as owner;"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_setting` query
/// defined in `./src/skill_hub/curator_setting/sql/lock_setting.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockSettingRow {
  LockSettingRow(locked: Bool)
}

/// Serialize changes, including the first write for an owner, against rebuilds.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_setting(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(LockSettingRow), pog.QueryError) {
  let decoder = {
    use locked <- decode.field(0, decode.bool)
    decode.success(LockSettingRow(locked:))
  }

  "-- Serialize changes, including the first write for an owner, against rebuilds.
select true as locked from pg_advisory_xact_lock(
  hashtextextended('skill_hub.curator_setting:' || $1::text, 0)
);"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_intervals` query
/// defined in `./src/skill_hub/curator_setting/sql/read_intervals.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadIntervalsRow {
  ReadIntervalsRow(owner: String, every_hours: Option(Int))
}

/// Runs the `read_intervals` query
/// defined in `./src/skill_hub/curator_setting/sql/read_intervals.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_intervals(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(ReadIntervalsRow), pog.QueryError) {
  let decoder = {
    use owner <- decode.field(0, decode.string)
    use every_hours <- decode.field(1, decode.optional(decode.int))
    decode.success(ReadIntervalsRow(owner:, every_hours:))
  }

  "select owner, every_hours
from skill_hub.curator_setting
where owner = any($1::text[]) and every_hours is not null;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_setting` query
/// defined in `./src/skill_hub/curator_setting/sql/read_setting.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadSettingRow {
  ReadSettingRow(
    curation: Int,
    merging: Int,
    rebuild: Int,
    limit_bytes: Int,
    target_bytes: Int,
    every_hours: Int,
    stale_days: Int,
    archive_days: Int,
    model: String,
    revision: String,
  )
}

/// A null field gives its sentinel: -1, or '-' for the model.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_setting(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadSettingRow), pog.QueryError) {
  let decoder = {
    use curation <- decode.field(0, decode.int)
    use merging <- decode.field(1, decode.int)
    use rebuild <- decode.field(2, decode.int)
    use limit_bytes <- decode.field(3, decode.int)
    use target_bytes <- decode.field(4, decode.int)
    use every_hours <- decode.field(5, decode.int)
    use stale_days <- decode.field(6, decode.int)
    use archive_days <- decode.field(7, decode.int)
    use model <- decode.field(8, decode.string)
    use revision <- decode.field(9, decode.string)
    decode.success(ReadSettingRow(
      curation:,
      merging:,
      rebuild:,
      limit_bytes:,
      target_bytes:,
      every_hours:,
      stale_days:,
      archive_days:,
      model:,
      revision:,
    ))
  }

  "-- A null field gives its sentinel: -1, or '-' for the model.
select
  coalesce(curation::int, -1) as curation,
  coalesce(merging::int, -1) as merging,
  coalesce(rebuild::int, -1) as rebuild,
  coalesce(limit_bytes, -1) as limit_bytes,
  coalesce(target_bytes, -1) as target_bytes,
  coalesce(every_hours, -1) as every_hours,
  coalesce(stale_days, -1) as stale_days,
  coalesce(archive_days, -1) as archive_days,
  coalesce(model, '-') as model,
  coalesce(extract(epoch from changed_at)::text, '') as revision
from skill_hub.curator_setting
where owner = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// -1, or '-' for the model, stores null.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn save_setting(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
  arg_3: Int,
  arg_4: Int,
  arg_5: Int,
  arg_6: Int,
  arg_7: Int,
  arg_8: Int,
  arg_9: Int,
  arg_10: String,
  arg_11: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- -1, or '-' for the model, stores null.
insert into skill_hub.curator_setting (
  owner, curation, merging, rebuild, limit_bytes, target_bytes, every_hours,
  stale_days, archive_days, model, changed_by
)
values (
  $1,
  nullif($2::int, -1)::int::boolean,
  nullif($3::int, -1)::int::boolean,
  nullif($4::int, -1)::int::boolean,
  nullif($5::int, -1),
  nullif($6::int, -1),
  nullif($7::int, -1),
  nullif($8::int, -1),
  nullif($9::int, -1),
  nullif($10::text, '-'),
  $11
)
on conflict (owner) do update set
  curation = excluded.curation,
  merging = excluded.merging,
  rebuild = excluded.rebuild,
  limit_bytes = excluded.limit_bytes,
  target_bytes = excluded.target_bytes,
  every_hours = excluded.every_hours,
  stale_days = excluded.stale_days,
  archive_days = excluded.archive_days,
  model = excluded.model,
  changed_by = excluded.changed_by,
  changed_at = clock_timestamp()
where (
  curator_setting.curation, curator_setting.merging, curator_setting.rebuild,
  curator_setting.limit_bytes, curator_setting.target_bytes, curator_setting.every_hours,
  curator_setting.stale_days, curator_setting.archive_days, curator_setting.model
) is distinct from (
  excluded.curation, excluded.merging, excluded.rebuild,
  excluded.limit_bytes, excluded.target_bytes, excluded.every_hours,
  excluded.stale_days, excluded.archive_days, excluded.model
);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.int(arg_4))
  |> pog.parameter(pog.int(arg_5))
  |> pog.parameter(pog.int(arg_6))
  |> pog.parameter(pog.int(arg_7))
  |> pog.parameter(pog.int(arg_8))
  |> pog.parameter(pog.int(arg_9))
  |> pog.parameter(pog.text(arg_10))
  |> pog.parameter(pog.text(arg_11))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
