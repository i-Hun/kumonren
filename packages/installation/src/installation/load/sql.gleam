//// This module contains the code to run the sql queries defined in
//// `./src/installation/load/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// The newest release that the hub has seen.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn keep_latest(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The newest release that the hub has seen.
update installation.state set latest = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `latest` query
/// defined in `./src/installation/load/sql/latest.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LatestRow {
  LatestRow(latest: String)
}

/// The newest release that the hub has seen, empty until it has.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn latest(
  db: pog.Connection,
) -> Result(pog.Returned(LatestRow), pog.QueryError) {
  let decoder = {
    use latest <- decode.field(0, decode.string)
    decode.success(LatestRow(latest:))
  }

  "-- The newest release that the hub has seen, empty until it has.
select latest from installation.state;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The hub has started with this revision.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_applied(
  db: pog.Connection,
  arg_1: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The hub has started with this revision.
update installation.state set applied = $1;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `revision` query
/// defined in `./src/installation/load/sql/revision.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RevisionRow {
  RevisionRow(revision: Int, applied: Int)
}

/// The revision of now and the one that the hub read at its last start.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn revision(
  db: pog.Connection,
) -> Result(pog.Returned(RevisionRow), pog.QueryError) {
  let decoder = {
    use revision <- decode.field(0, decode.int)
    use applied <- decode.field(1, decode.int)
    decode.success(RevisionRow(revision:, applied:))
  }

  "-- The revision of now and the one that the hub read at its last start.
select revision, applied from installation.state;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `settings` query
/// defined in `./src/installation/load/sql/settings.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SettingsRow {
  SettingsRow(name: String, value: String, sealed: Bool)
}

/// Runs the `settings` query
/// defined in `./src/installation/load/sql/settings.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn settings(
  db: pog.Connection,
) -> Result(pog.Returned(SettingsRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    use value <- decode.field(1, decode.string)
    use sealed <- decode.field(2, decode.bool)
    decode.success(SettingsRow(name:, value:, sealed:))
  }

  "select name, value, sealed from installation.setting order by name;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
