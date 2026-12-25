//// This module contains the code to run the sql queries defined in
//// `./src/triggers/calendar/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `instant` query
/// defined in `./src/triggers/calendar/sql/instant.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type InstantRow {
  InstantRow(seconds: Int)
}

/// When the clock of the zone shows this wall time, both in seconds since 1970.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn instant(
  db: pog.Connection,
  arg_1: Int,
  arg_2: String,
) -> Result(pog.Returned(InstantRow), pog.QueryError) {
  let decoder = {
    use seconds <- decode.field(0, decode.int)
    decode.success(InstantRow(seconds:))
  }

  "-- When the clock of the zone shows this wall time, both in seconds since 1970.
select extract(epoch from (
  (to_timestamp($1::bigint) at time zone 'UTC') at time zone $2::text
))::bigint as seconds;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `known_zone` query
/// defined in `./src/triggers/calendar/sql/known_zone.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type KnownZoneRow {
  KnownZoneRow(known: Bool)
}

/// Whether PostgreSQL knows the zone by this name.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn known_zone(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(KnownZoneRow), pog.QueryError) {
  let decoder = {
    use known <- decode.field(0, decode.bool)
    decode.success(KnownZoneRow(known:))
  }

  "-- Whether PostgreSQL knows the zone by this name.
select exists(select 1 from pg_timezone_names() where name = $1) as known;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `wall` query
/// defined in `./src/triggers/calendar/sql/wall.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WallRow {
  WallRow(seconds: Int)
}

/// What the clock of the zone shows at this instant, both in seconds since 1970.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn wall(
  db: pog.Connection,
  arg_1: Int,
  arg_2: String,
) -> Result(pog.Returned(WallRow), pog.QueryError) {
  let decoder = {
    use seconds <- decode.field(0, decode.int)
    decode.success(WallRow(seconds:))
  }

  "-- What the clock of the zone shows at this instant, both in seconds since 1970.
select extract(epoch from (to_timestamp($1::bigint) at time zone $2::text))::bigint as seconds;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
