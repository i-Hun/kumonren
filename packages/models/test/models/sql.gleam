//// This module contains the code to run the sql queries defined in
//// `./test/models/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Changes an answer. The trigger must refuse this.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn change_answer(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Changes an answer. The trigger must refuse this.
update models.answer
set output = output || 'x'
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `money_sleep` query
/// defined in `./test/models/sql/money_sleep.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type MoneySleepRow {
  MoneySleepRow(seconds: Int, today: Bool, left_of_day: Int)
}

/// How long a turn still sleeps, and whether that ends with this day of UTC.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn money_sleep(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(MoneySleepRow), pog.QueryError) {
  let decoder = {
    use seconds <- decode.field(0, decode.int)
    use today <- decode.field(1, decode.bool)
    use left_of_day <- decode.field(2, decode.int)
    decode.success(MoneySleepRow(seconds:, today:, left_of_day:))
  }

  "-- How long a turn still sleeps, and whether that ends with this day of UTC.
select
  ceil(extract(epoch from until_at - clock_timestamp()))::int as seconds,
  (until_at - interval '2 seconds' <
    (date_trunc('day', clock_timestamp() at time zone 'UTC') + interval '1 day')
    at time zone 'UTC') as today,
  ceil(extract(epoch from
    (date_trunc('day', clock_timestamp() at time zone 'UTC') + interval '1 day')
    at time zone 'UTC' - clock_timestamp()))::int as left_of_day
from models.park where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Truncates all answers. The trigger must refuse this.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn truncate_answers(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Truncates all answers. The trigger must refuse this.
truncate models.answer;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
