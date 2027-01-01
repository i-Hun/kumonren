//// This module contains the code to run the sql queries defined in
//// `./test/triggers/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// Move the request outside the rolling limit without waiting a day.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn age_wake(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Move the request outside the rolling limit without waiting a day.
update triggers.wake
set created_at = created_at - interval '25 hours'
where id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `kept_texts` query
/// defined in `./test/triggers/sql/kept_texts.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type KeptTextsRow {
  KeptTextsRow(
    name: String,
    prompt: String,
    script: String,
    stop_condition: String,
    removed: Bool,
  )
}

/// What the database still holds of a trigger, also of a removed one. An empty
/// text stands for none.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn kept_texts(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(KeptTextsRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    use prompt <- decode.field(1, decode.string)
    use script <- decode.field(2, decode.string)
    use stop_condition <- decode.field(3, decode.string)
    use removed <- decode.field(4, decode.bool)
    decode.success(KeptTextsRow(
      name:,
      prompt:,
      script:,
      stop_condition:,
      removed:,
    ))
  }

  "-- What the database still holds of a trigger, also of a removed one. An empty
-- text stands for none.
select t.name, t.prompt, coalesce(t.script, '') as script,
  coalesce(l.stop_condition, '') as stop_condition,
  t.removed_at is not null as removed
from triggers.trigger t left join triggers.conversation_loop l on l.trigger_id = t.id
where t.id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `waiting_on_us` query
/// defined in `./test/triggers/sql/waiting_on_us.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WaitingOnUsRow {
  WaitingOnUsRow(pid: Int)
}

/// Observe the other transaction at our lock before committing this one.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn waiting_on_us(
  db: pog.Connection,
) -> Result(pog.Returned(WaitingOnUsRow), pog.QueryError) {
  let decoder = {
    use pid <- decode.field(0, decode.int)
    decode.success(WaitingOnUsRow(pid:))
  }

  "-- Observe the other transaction at our lock before committing this one.
select pid from pg_stat_get_activity(null)
where pg_backend_pid() = any(pg_blocking_pids(pid))
limit 1;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `wake_delivery` query
/// defined in `./test/triggers/sql/wake_delivery.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WakeDeliveryRow {
  WakeDeliveryRow(message: Option(String), outcome: Option(String))
}

/// What remains on disk after the hub finishes a delivery.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn wake_delivery(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(WakeDeliveryRow), pog.QueryError) {
  let decoder = {
    use message <- decode.field(0, decode.optional(decode.string))
    use outcome <- decode.field(1, decode.optional(decode.string))
    decode.success(WakeDeliveryRow(message:, outcome:))
  }

  "-- What remains on disk after the hub finishes a delivery.
select message, outcome from triggers.wake where id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
