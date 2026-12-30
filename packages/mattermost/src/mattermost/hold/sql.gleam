//// This module contains the code to run the sql queries defined in
//// `./src/mattermost/hold/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `hold` query
/// defined in `./src/mattermost/hold/sql/hold.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HoldRow {
  HoldRow(is_new: Bool, seconds: Int)
}

/// `is_new` is false when the bot said the same before: one statement decides it,
/// so nobody hears it twice. Another reason begins its own time.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: Int,
) -> Result(pog.Returned(HoldRow), pog.QueryError) {
  let decoder = {
    use is_new <- decode.field(0, decode.bool)
    use seconds <- decode.field(1, decode.int)
    decode.success(HoldRow(is_new:, seconds:))
  }

  "-- `is_new` is false when the bot said the same before: one statement decides it,
-- so nobody hears it twice. Another reason begins its own time.
insert into mattermost.hold as h (surface, channel_id, reason, seen_ms)
values ($1, $2, $3, $4)
on conflict (surface, channel_id) do update
set
  reason = excluded.reason,
  seen_ms = greatest(h.seen_ms, excluded.seen_ms),
  since = case
    when h.reason = excluded.reason then h.since
    else clock_timestamp()
  end
returning
  old.reason is distinct from new.reason as is_new,
  greatest(0, floor(extract(epoch from clock_timestamp() - new.since)))::integer
    as seconds;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.int(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_hold` query
/// defined in `./src/mattermost/hold/sql/read_hold.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadHoldRow {
  ReadHoldRow(for_sign_in: Bool, seen_ms: Int)
}

/// Runs the `read_hold` query
/// defined in `./src/mattermost/hold/sql/read_hold.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_hold(
  db: pog.Connection,
  surface: String,
  arg_2: String,
) -> Result(pog.Returned(ReadHoldRow), pog.QueryError) {
  let decoder = {
    use for_sign_in <- decode.field(0, decode.bool)
    use seen_ms <- decode.field(1, decode.int)
    decode.success(ReadHoldRow(for_sign_in:, seen_ms:))
  }

  "select reason = 'sign_in' as for_sign_in, seen_ms
from mattermost.hold
where surface = $1 and channel_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(surface))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `release` query
/// defined in `./src/mattermost/hold/sql/release.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn release(
  db: pog.Connection,
  surface: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from mattermost.hold where surface = $1 and channel_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(surface))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
