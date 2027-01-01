//// This module contains the code to run the sql queries defined in
//// `./src/directory/settings/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// Runs the `add_key` query
/// defined in `./src/directory/settings/sql/add_key.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_key(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into directory.access_key (id, digest) values ($1, $2);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `drop_settings` query
/// defined in `./src/directory/settings/sql/drop_settings.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type DropSettingsRow {
  DropSettingsRow(revision: Int)
}

/// Runs the `drop_settings` query
/// defined in `./src/directory/settings/sql/drop_settings.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_settings(
  db: pog.Connection,
  revision: Int,
) -> Result(pog.Returned(DropSettingsRow), pog.QueryError) {
  let decoder = {
    use revision <- decode.field(0, decode.int)
    decode.success(DropSettingsRow(revision:))
  }

  "delete from directory.settings where revision = $1 returning revision;
"
  |> pog.query
  |> pog.parameter(pog.int(revision))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_keys` query
/// defined in `./src/directory/settings/sql/list_keys.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListKeysRow {
  ListKeysRow(id: String, digest: String, created_at: Timestamp)
}

/// Runs the `list_keys` query
/// defined in `./src/directory/settings/sql/list_keys.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_keys(
  db: pog.Connection,
) -> Result(pog.Returned(ListKeysRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use digest <- decode.field(1, decode.string)
    use created_at <- decode.field(2, pog.timestamp_decoder())
    decode.success(ListKeysRow(id:, digest:, created_at:))
  }

  "select id, digest, created_at at time zone 'utc' as created_at
from directory.access_key order by directory.access_key.created_at, id;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_settings` query
/// defined in `./src/directory/settings/sql/read_settings.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadSettingsRow {
  ReadSettingsRow(
    claim: String,
    role_groups: List(String),
    allowed_groups: List(String),
    revision: Int,
  )
}

/// Runs the `read_settings` query
/// defined in `./src/directory/settings/sql/read_settings.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_settings(
  db: pog.Connection,
) -> Result(pog.Returned(ReadSettingsRow), pog.QueryError) {
  let decoder = {
    use claim <- decode.field(0, decode.string)
    use role_groups <- decode.field(1, decode.list(decode.string))
    use allowed_groups <- decode.field(2, decode.list(decode.string))
    use revision <- decode.field(3, decode.int)
    decode.success(ReadSettingsRow(
      claim:,
      role_groups:,
      allowed_groups:,
      revision:,
    ))
  }

  "select claim, role_groups, allowed_groups, revision from directory.settings;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// One that was removed after the backup must not work again.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn remove_every_key(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- One that was removed after the backup must not work again.
delete from directory.access_key;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `remove_key` query
/// defined in `./src/directory/settings/sql/remove_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RemoveKeyRow {
  RemoveKeyRow(id: String)
}

/// Runs the `remove_key` query
/// defined in `./src/directory/settings/sql/remove_key.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn remove_key(
  db: pog.Connection,
  id: String,
) -> Result(pog.Returned(RemoveKeyRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(RemoveKeyRow(id:))
  }

  "delete from directory.access_key where id = $1 returning id;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `save_settings` query
/// defined in `./src/directory/settings/sql/save_settings.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SaveSettingsRow {
  SaveSettingsRow(revision: Int)
}

/// No row when somebody else was first: $1 is 0 for settings that are not there
/// yet, and the revision that was read otherwise.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn save_settings(
  db: pog.Connection,
  arg_1: Int,
  arg_2: String,
  arg_3: List(String),
  arg_4: List(String),
) -> Result(pog.Returned(SaveSettingsRow), pog.QueryError) {
  let decoder = {
    use revision <- decode.field(0, decode.int)
    decode.success(SaveSettingsRow(revision:))
  }

  "-- No row when somebody else was first: $1 is 0 for settings that are not there
-- yet, and the revision that was read otherwise.
insert into directory.settings (claim, role_groups, allowed_groups)
select $2, $3, $4
where $1::integer = 0
  or exists (select from directory.settings where revision = $1)
on conflict (only_row) do update set
  claim = excluded.claim, role_groups = excluded.role_groups,
  allowed_groups = excluded.allowed_groups,
  revision = nextval('directory.settings_revision'),
  changed_at = clock_timestamp()
where directory.settings.revision = $1
returning revision;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_3))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
