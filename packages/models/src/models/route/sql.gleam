//// This module contains the code to run the sql queries defined in
//// `./src/models/route/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// The later reset wins; a shorter ask cannot shorten a known one.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn cool(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The later reset wins; a shorter ask cannot shorten a known one.
insert into models.cooldown (quota, until_at)
values ($1, clock_timestamp() + $2::int * interval '1 millisecond')
on conflict (quota) do update
set until_at = greatest(models.cooldown.until_at, excluded.until_at);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `cooled` query
/// defined in `./src/models/route/sql/cooled.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CooledRow {
  CooledRow(cooled: Bool)
}

/// Whether one of these keys has cooled since it last answered.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn cooled(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(CooledRow), pog.QueryError) {
  let decoder = {
    use cooled <- decode.field(0, decode.bool)
    decode.success(CooledRow(cooled:))
  }

  "-- Whether one of these keys has cooled since it last answered.
select exists (
  select 1 from models.cooldown where quota = any($1)
) as cooled;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `cooling` query
/// defined in `./src/models/route/sql/cooling.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CoolingRow {
  CoolingRow(until_at: String, left_ms: Int)
}

/// The latest reset among these keys that is still ahead.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn cooling(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(CoolingRow), pog.QueryError) {
  let decoder = {
    use until_at <- decode.field(0, decode.string)
    use left_ms <- decode.field(1, decode.int)
    decode.success(CoolingRow(until_at:, left_ms:))
  }

  "-- The latest reset among these keys that is still ahead.
select
  to_char(max(until_at) at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS.MS\"Z\"') as until_at,
  (ceil(extract(epoch from max(until_at) - clock_timestamp()) * 1000))::bigint as left_ms
from models.cooldown
where quota = any($1) and until_at > clock_timestamp()
having count(*) > 0;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `end_money_waits` query
/// defined in `./src/models/route/sql/end_money_waits.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type EndMoneyWaitsRow {
  EndMoneyWaitsRow(turn_id: String)
}

/// A limit has changed: the turns that sleep without money look again now.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn end_money_waits(
  db: pog.Connection,
) -> Result(pog.Returned(EndMoneyWaitsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(EndMoneyWaitsRow(turn_id:))
  }

  "-- A limit has changed: the turns that sleep without money look again now.
update models.park set until_at = clock_timestamp(), resumes = 0
where for_money and until_at > clock_timestamp()
returning turn_id;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `forget_marks` query
/// defined in `./src/models/route/sql/forget_marks.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ForgetMarksRow {
  ForgetMarksRow(forgotten: Int)
}

/// The marks of requests that nobody repeats any more.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget_marks(
  db: pog.Connection,
  arg_1: Int,
) -> Result(pog.Returned(ForgetMarksRow), pog.QueryError) {
  let decoder = {
    use forgotten <- decode.field(0, decode.int)
    decode.success(ForgetMarksRow(forgotten:))
  }

  "-- The marks of requests that nobody repeats any more.
with skips as (
  delete from models.route_skip
  where created_at < clock_timestamp() - $1::int * interval '1 second'
  returning 1
),
sends as (
  delete from models.refused_send
  where created_at < clock_timestamp() - $1::int * interval '1 second'
  returning 1
)
select (select count(*) from skips) + (select count(*) from sends) as forgotten;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `is_refused` query
/// defined in `./src/models/route/sql/is_refused.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type IsRefusedRow {
  IsRefusedRow(request_id: String)
}

/// Runs the `is_refused` query
/// defined in `./src/models/route/sql/is_refused.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn is_refused(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(IsRefusedRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    decode.success(IsRefusedRow(request_id:))
  }

  "select request_id from models.refused_send where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `mark_refused` query
/// defined in `./src/models/route/sql/mark_refused.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_refused(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into models.refused_send (request_id) values ($1)
on conflict do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `money_wait` query
/// defined in `./src/models/route/sql/money_wait.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type MoneyWaitRow {
  MoneyWaitRow(until_at: String)
}

/// When the first of these turns looks for money again.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn money_wait(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(MoneyWaitRow), pog.QueryError) {
  let decoder = {
    use until_at <- decode.field(0, decode.string)
    decode.success(MoneyWaitRow(until_at:))
  }

  "-- When the first of these turns looks for money again.
select to_char(until_at at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS.MS\"Z\"') as until_at
from models.park
where turn_id = any($1::text[]) and for_money and until_at > clock_timestamp()
order by models.park.until_at
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `park` query
/// defined in `./src/models/route/sql/park.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ParkRow {
  ParkRow(resumes: Int)
}

/// Runs the `park` query
/// defined in `./src/models/route/sql/park.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn park(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
) -> Result(pog.Returned(ParkRow), pog.QueryError) {
  let decoder = {
    use resumes <- decode.field(0, decode.int)
    decode.success(ParkRow(resumes:))
  }

  "insert into models.park (turn_id, until_at, resumes)
values ($1, clock_timestamp() + $2::int * interval '1 millisecond', 1)
on conflict (turn_id) do update
set until_at = excluded.until_at,
  -- A repeat of the same request before the reset is no further resume, and a
  -- sleep without money was none.
  resumes = case when models.park.for_money then 1 else models.park.resumes
    + case when models.park.until_at <= clock_timestamp() then 1 else 0 end end,
  for_money = false
returning resumes;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A sleep until the limits of a day start over at the latest. Money may be back
/// earlier, when another request cost less than it held, so the turn looks in
/// between, after pauses that grow as long as each look finds none.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn park_for_money(
  db: pog.Connection,
  turn_id: String,
  arg_2: List(Int),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A sleep until the limits of a day start over at the latest. Money may be back
-- earlier, when another request cost less than it held, so the turn looks in
-- between, after pauses that grow as long as each look finds none.
with looks as (
  select coalesce((
    select least(resumes, cardinality($2::int[]) - 1) + 1 from models.park
    where turn_id = $1 and for_money
      and until_at > clock_timestamp() - interval '10 minutes'
  ), 1) as number
)
insert into models.park (turn_id, until_at, resumes, for_money)
select $1, least(
    clock_timestamp() + ($2::int[])[number] * interval '1 second',
    (date_trunc('day', clock_timestamp() at time zone 'UTC') + interval '1 day 1 second')
      at time zone 'UTC'
  ), number, true
from looks
on conflict (turn_id) do update
set until_at = excluded.until_at, resumes = excluded.resumes, for_money = true;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.array(fn(value) { pog.int(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `parked` query
/// defined in `./src/models/route/sql/parked.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ParkedRow {
  ParkedRow(until_at: String)
}

/// Runs the `parked` query
/// defined in `./src/models/route/sql/parked.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn parked(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(ParkedRow), pog.QueryError) {
  let decoder = {
    use until_at <- decode.field(0, decode.string)
    decode.success(ParkedRow(until_at:))
  }

  "select to_char(until_at at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS.MS\"Z\"') as until_at
from models.park
where turn_id = $1 and until_at > clock_timestamp();
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_skips` query
/// defined in `./src/models/route/sql/read_skips.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadSkipsRow {
  ReadSkipsRow(
    request_id: String,
    route: String,
    position: Int,
    reason: String,
    until_at: String,
  )
}

/// Runs the `read_skips` query
/// defined in `./src/models/route/sql/read_skips.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_skips(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(ReadSkipsRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    use route <- decode.field(1, decode.string)
    use position <- decode.field(2, decode.int)
    use reason <- decode.field(3, decode.string)
    use until_at <- decode.field(4, decode.string)
    decode.success(ReadSkipsRow(
      request_id:,
      route:,
      position:,
      reason:,
      until_at:,
    ))
  }

  "select request_id, route, position, reason,
  coalesce(to_char(until_at at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS.MS\"Z\"'), '') as until_at
from models.route_skip
where request_id = any($1)
order by request_id, position;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `skip` query
/// defined in `./src/models/route/sql/skip.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn skip(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
  arg_4: String,
  arg_5: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into models.route_skip (request_id, route, position, reason, until_at)
values ($1, $2, $3, $4, nullif($5, '')::text::timestamptz)
on conflict (request_id, route) do update
set reason = excluded.reason, until_at = excluded.until_at;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `soonest` query
/// defined in `./src/models/route/sql/soonest.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SoonestRow {
  SoonestRow(quota: String)
}

/// The keys that were refused since they last answered, the earliest reset first.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn soonest(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(SoonestRow), pog.QueryError) {
  let decoder = {
    use quota <- decode.field(0, decode.string)
    decode.success(SoonestRow(quota:))
  }

  "-- The keys that were refused since they last answered, the earliest reset first.
select quota from models.cooldown
where quota = any($1)
order by until_at, quota;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `touched` query
/// defined in `./src/models/route/sql/touched.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TouchedRow {
  TouchedRow(touched: Bool)
}

/// Whether a chain has passed over a route of the request or had a send refused.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn touched(
  db: pog.Connection,
  arg_1: String,
  arg_2: List(String),
) -> Result(pog.Returned(TouchedRow), pog.QueryError) {
  let decoder = {
    use touched <- decode.field(0, decode.bool)
    decode.success(TouchedRow(touched:))
  }

  "-- Whether a chain has passed over a route of the request or had a send refused.
select
  exists(select 1 from models.route_skip where request_id = $1)
  or exists(select 1 from models.refused_send where request_id = any($2))
    as touched;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `unpark` query
/// defined in `./src/models/route/sql/unpark.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn unpark(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from models.park where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A route answered. A reset still ahead belongs to a newer refusal.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn warmed(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A route answered. A reset still ahead belongs to a newer refusal.
delete from models.cooldown
where quota = any($1) and until_at <= clock_timestamp();
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
