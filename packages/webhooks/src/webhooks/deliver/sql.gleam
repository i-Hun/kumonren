//// This module contains the code to run the sql queries defined in
//// `./src/webhooks/deliver/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `find_notice` query
/// defined in `./src/webhooks/deliver/sql/find_notice.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindNoticeRow {
  FindNoticeRow(
    turn_id: Option(String),
    conversation: Option(String),
    team: Option(String),
    task_id: Option(String),
    revision: Option(Int),
    state: String,
    created_at: String,
    url: Option(String),
    salt: Option(String),
    sent_at: Int,
    standing: String,
  )
}

/// A notice with its address, and whether it may be sent now. The database keeps
/// the time, for all hubs the same.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_notice(
  db: pog.Connection,
  n_key_id: String,
  arg_2: Int,
) -> Result(pog.Returned(FindNoticeRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.optional(decode.string))
    use conversation <- decode.field(1, decode.optional(decode.string))
    use team <- decode.field(2, decode.optional(decode.string))
    use task_id <- decode.field(3, decode.optional(decode.string))
    use revision <- decode.field(4, decode.optional(decode.int))
    use state <- decode.field(5, decode.string)
    use created_at <- decode.field(6, decode.string)
    use url <- decode.field(7, decode.optional(decode.string))
    use salt <- decode.field(8, decode.optional(decode.string))
    use sent_at <- decode.field(9, decode.int)
    use standing <- decode.field(10, decode.string)
    decode.success(FindNoticeRow(
      turn_id:,
      conversation:,
      team:,
      task_id:,
      revision:,
      state:,
      created_at:,
      url:,
      salt:,
      sent_at:,
      standing:,
    ))
  }

  "-- A notice with its address, and whether it may be sent now. The database keeps
-- the time, for all hubs the same.
select
  n.turn_id,
  n.conversation,
  n.team,
  n.task_id,
  n.revision,
  n.state,
  to_char(n.created_at at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') as created_at,
  a.url,
  a.salt,
  extract(epoch from now())::bigint as sent_at,
  case
    when n.delivered_at is not null then 'delivered'
    when n.created_at < now() - interval '1 day' then 'missed'
    when a.url is null or a.paused_until > now() then 'held'
    else 'due'
  end as standing
from webhooks.notice n
join webhooks.address a on a.key_id = n.key_id
where n.key_id = $1 and n.number = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(n_key_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The program has the notice, so its address works.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn keep_delivered(
  db: pog.Connection,
  key_id: String,
  number: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The program has the notice, so its address works.
with delivered as (
  update webhooks.notice
  set delivered_at = now()
  where key_id = $1 and number = $2
  returning key_id
)
update webhooks.address a
set failing_since = null, paused_until = null
from delivered d
where a.key_id = d.key_id and a.failing_since is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(key_id))
  |> pog.parameter(pog.int(number))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The longer an address has been failing, the longer nothing is sent to it: from
/// five seconds to five minutes. So one that is down does not hold up the others.
/// The salt says that it is still the address that failed.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn keep_failed(
  db: pog.Connection,
  key_id: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The longer an address has been failing, the longer nothing is sent to it: from
-- five seconds to five minutes. So one that is down does not hold up the others.
-- The salt says that it is still the address that failed.
update webhooks.address
set
  failing_since = coalesce(failing_since, now()),
  paused_until = now() + least(
    greatest(now() - failing_since, interval '5 seconds'),
    interval '5 minutes'
  )
where key_id = $1 and salt = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(key_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
