//// This module contains the code to run the sql queries defined in
//// `./src/triggers/fire/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// Runs the `add_run` query
/// defined in `./src/triggers/fire/sql/add_run.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_run(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
  arg_3: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into triggers.run (trigger_id, slot, planned_at)
values ($1, $2, to_timestamp($3::bigint))
on conflict (trigger_id, slot) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The next start, or none with a time of 0.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn move_on(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
  arg_3: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The next start, or none with a time of 0.
update triggers.trigger
set next_at = to_timestamp(nullif($2::bigint, 0)), next_wall = nullif($3::bigint, 0)
where id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `take_due` query
/// defined in `./src/triggers/fire/sql/take_due.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TakeDueRow {
  TakeDueRow(
    id: String,
    cron: String,
    zone: String,
    next_at: Int,
    next_wall: Option(Int),
  )
}

/// Locks the due triggers that no other hub holds, and leaves the rest to it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take_due(
  db: pog.Connection,
  arg_1: Int,
) -> Result(pog.Returned(TakeDueRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use cron <- decode.field(1, decode.string)
    use zone <- decode.field(2, decode.string)
    use next_at <- decode.field(3, decode.int)
    use next_wall <- decode.field(4, decode.optional(decode.int))
    decode.success(TakeDueRow(id:, cron:, zone:, next_at:, next_wall:))
  }

  "-- Locks the due triggers that no other hub holds, and leaves the rest to it.
select
  id,
  coalesce(cron, '') as cron,
  coalesce(zone, '') as zone,
  extract(epoch from next_at)::bigint as next_at,
  next_wall
from triggers.trigger
where removed_at is null and not paused and next_at <= to_timestamp($1::bigint)
order by next_at
limit 100
for update skip locked;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
