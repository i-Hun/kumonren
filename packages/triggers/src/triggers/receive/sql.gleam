//// This module contains the code to run the sql queries defined in
//// `./src/triggers/receive/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// The run of an event, unless the event was taken before. The receiver holds the
/// trigger, so two equal bodies cannot pass the look back together.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_event(
  db: pog.Connection,
  trigger_id: String,
  arg_2: Int,
  arg_3: Int,
  event: String,
  arg_5: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The run of an event, unless the event was taken before. The receiver holds the
-- trigger, so two equal bodies cannot pass the look back together.
insert into triggers.run (trigger_id, slot, planned_at, event)
select $1, $2, to_timestamp($3::bigint), $4
where not exists (
  select 1 from triggers.run
  where trigger_id = $1 and event = $4
    and planned_at > to_timestamp($3::bigint - $5::int)
    and $5::int > 0
)
on conflict (trigger_id, slot) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(trigger_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.text(event))
  |> pog.parameter(pog.int(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_hook` query
/// defined in `./src/triggers/receive/sql/find_hook.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindHookRow {
  FindHookRow(
    check_kind: Option(String),
    check_header: String,
    salt: Option(String),
    only_field: String,
    only_values: List(String),
    paused: Bool,
    waiting: Int,
  )
}

/// Hold the trigger through insertion. After waiting for a pause, PostgreSQL
/// returns the updated row so the receiver checks the new paused flag.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_hook(
  db: pog.Connection,
  t_id: String,
) -> Result(pog.Returned(FindHookRow), pog.QueryError) {
  let decoder = {
    use check_kind <- decode.field(0, decode.optional(decode.string))
    use check_header <- decode.field(1, decode.string)
    use salt <- decode.field(2, decode.optional(decode.string))
    use only_field <- decode.field(3, decode.string)
    use only_values <- decode.field(4, decode.list(decode.string))
    use paused <- decode.field(5, decode.bool)
    use waiting <- decode.field(6, decode.int)
    decode.success(FindHookRow(
      check_kind:,
      check_header:,
      salt:,
      only_field:,
      only_values:,
      paused:,
      waiting:,
    ))
  }

  "-- Hold the trigger through insertion. After waiting for a pause, PostgreSQL
-- returns the updated row so the receiver checks the new paused flag.
select
  t.check_kind,
  coalesce(t.check_header, '') as check_header,
  t.salt,
  coalesce(t.only_field, '') as only_field,
  coalesce(t.only_values, '{}') as only_values,
  t.paused,
  (
    select count(*) from triggers.run r
    where r.trigger_id = t.id and r.state = 'due'
  ) as waiting
from triggers.trigger t
where t.id = $1 and t.removed_at is null and t.check_kind is not null
for no key update of t;
"
  |> pog.query
  |> pog.parameter(pog.text(t_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
