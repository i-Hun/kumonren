//// This module contains the code to run the sql queries defined in
//// `./src/objects/sweep/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `doom_strays` query
/// defined in `./src/objects/sweep/sql/doom_strays.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type DoomStraysRow {
  DoomStraysRow(name: String)
}

/// Ends the time of the strays that are older than `$1` seconds, and names the
/// ones of an earlier pass that did not come to its end. The oldest first; one
/// pass takes at most a thousand.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn doom_strays(
  db: pog.Connection,
  arg_1: Float,
) -> Result(pog.Returned(DoomStraysRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    decode.success(DoomStraysRow(name:))
  }

  "-- Ends the time of the strays that are older than `$1` seconds, and names the
-- ones of an earlier pass that did not come to its end. The oldest first; one
-- pass takes at most a thousand.
update objects.stray
set state = 'doomed'
where name in (
  select name
  from objects.stray
  where state = 'doomed' or since < clock_timestamp() - make_interval(secs => $1)
  order by since
  limit 1000
)
returning name;
"
  |> pog.query
  |> pog.parameter(pog.float(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The object is gone.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget_stray(
  db: pog.Connection,
  name: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The object is gone.
delete from objects.stray
where name = $1 and state = 'doomed';
"
  |> pog.query
  |> pog.parameter(pog.text(name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
