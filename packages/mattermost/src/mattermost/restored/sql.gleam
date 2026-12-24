//// This module contains the code to run the sql queries defined in
//// `./src/mattermost/restored/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Nothing is delivered for a post from before the restore.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn close_posts(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Nothing is delivered for a post from before the restore.
update mattermost.post set done_at = clock_timestamp() where done_at is null;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `drop_every_code` query
/// defined in `./src/mattermost/restored/sql/drop_every_code.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_every_code(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from mattermost.link_code;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `mark_served` query
/// defined in `./src/mattermost/restored/sql/mark_served.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type MarkServedRow {
  MarkServedRow(floor_ms: Int)
}

/// Marks that the bot reads, and tells the floor of the restore.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_served(
  db: pog.Connection,
) -> Result(pog.Returned(MarkServedRow), pog.QueryError) {
  let decoder = {
    use floor_ms <- decode.field(0, decode.int)
    decode.success(MarkServedRow(floor_ms:))
  }

  "-- Marks that the bot reads, and tells the floor of the restore.
with marked as (
  update mattermost.restored set served = true where not served
)
select floor_ms from mattermost.restored;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Now plus the overlap of the poller, by the clock of the database.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_floor(
  db: pog.Connection,
  arg_1: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Now plus the overlap of the poller, by the clock of the database.
insert into mattermost.restored (floor_ms)
values ((extract(epoch from clock_timestamp()) * 1000)::bigint + $1)
on conflict (only_row) do update set floor_ms = excluded.floor_ms, served = false
where mattermost.restored.served;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
