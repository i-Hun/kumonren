//// This module contains the code to run the sql queries defined in
//// `./src/usage/read_turn_used/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `largest_own_request` query
/// defined in `./src/usage/read_turn_used/sql/largest_own_request.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LargestOwnRequestRow {
  LargestOwnRequestRow(maximum_micro: Int)
}

/// Text keys identify their turn even on old reservations. Image keys stay
/// the same across billing changes, so ownership comes from the reservation.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn largest_own_request(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(LargestOwnRequestRow), pog.QueryError) {
  let decoder = {
    use maximum_micro <- decode.field(0, decode.int)
    decode.success(LargestOwnRequestRow(maximum_micro:))
  }

  "-- Text keys identify their turn even on old reservations. Image keys stay
-- the same across billing changes, so ownership comes from the reservation.
select coalesce(max(maximum_micro), 0)::bigint as maximum_micro
from usage.reservation
where turn_id = $1
  and not delegated
  and (starts_with(request_id, $1 || '/') or starts_with(request_id, 'image-'));
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_attempts` query
/// defined in `./src/usage/read_turn_used/sql/list_attempts.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListAttemptsRow {
  ListAttemptsRow(
    request_id: String,
    latency_or_missing: Int,
    cached_input_tokens: Option(Int),
    cost_micro: Option(Int),
  )
}

/// The charge time ends a measurement; the current clock never does.
/// Encode missing timestamps as -1 since zero milliseconds is a real duration.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_attempts(
  db: pog.Connection,
  r_turn_id: String,
  arg_2: String,
) -> Result(pog.Returned(ListAttemptsRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    use latency_or_missing <- decode.field(1, decode.int)
    use cached_input_tokens <- decode.field(2, decode.optional(decode.int))
    use cost_micro <- decode.field(3, decode.optional(decode.int))
    decode.success(ListAttemptsRow(
      request_id:,
      latency_or_missing:,
      cached_input_tokens:,
      cost_micro:,
    ))
  }

  "-- The charge time ends a measurement; the current clock never does.
-- Encode missing timestamps as -1 since zero milliseconds is a real duration.
select
  r.request_id,
  coalesce(floor(extract(epoch from c.created_at - r.sent_at) * 1000), -1)::bigint
    as latency_or_missing,
  c.cached_input_tokens,
  c.cost_micro
from usage.reservation r
left join usage.charge c on c.request_id = r.request_id
where r.turn_id = $1
  and (r.request_id = $2 or starts_with(r.request_id, $2 || '/'))
order by r.created_at, r.request_id;
"
  |> pog.query
  |> pog.parameter(pog.text(r_turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `sum_before_request` query
/// defined in `./src/usage/read_turn_used/sql/sum_before_request.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SumBeforeRequestRow {
  SumBeforeRequestRow(used_micro: Int, requests: Int)
}

/// Group by the boundary so a missing reservation returns no row, unlike
/// the first reservation of a turn, which has an empty prefix.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn sum_before_request(
  db: pog.Connection,
  boundary_turn_id: String,
  boundary_request_id: String,
) -> Result(pog.Returned(SumBeforeRequestRow), pog.QueryError) {
  let decoder = {
    use used_micro <- decode.field(0, decode.int)
    use requests <- decode.field(1, decode.int)
    decode.success(SumBeforeRequestRow(used_micro:, requests:))
  }

  "-- Group by the boundary so a missing reservation returns no row, unlike
-- the first reservation of a turn, which has an empty prefix.
select
  coalesce(
    sum(coalesce(c.cost_micro, r.maximum_micro))
      filter (where r.state <> 'released'), 0
  )::bigint as used_micro,
  count(r.request_id) as requests
from usage.reservation boundary
left join usage.reservation r
  on r.turn_id = boundary.turn_id
  and r.created_at < boundary.created_at
  and (r.state <> 'released' or r.sent_at is not null)
left join usage.charge c on c.request_id = r.request_id
where boundary.turn_id = $1 and boundary.request_id = $2
group by boundary.request_id;
"
  |> pog.query
  |> pog.parameter(pog.text(boundary_turn_id))
  |> pog.parameter(pog.text(boundary_request_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `sum_turn_used` query
/// defined in `./src/usage/read_turn_used/sql/sum_turn_used.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SumTurnUsedRow {
  SumTurnUsedRow(used_micro: Int, requests: Int)
}

/// What the turn holds without one request: money and requests, counted like the
/// limits of the turn. The hub sends a refused request again as `<id>/2`, so
/// those attempts are left out too: a repeat of the request gets the same
/// numbers.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn sum_turn_used(
  db: pog.Connection,
  r_turn_id: String,
  arg_2: String,
) -> Result(pog.Returned(SumTurnUsedRow), pog.QueryError) {
  let decoder = {
    use used_micro <- decode.field(0, decode.int)
    use requests <- decode.field(1, decode.int)
    decode.success(SumTurnUsedRow(used_micro:, requests:))
  }

  "-- What the turn holds without one request: money and requests, counted like the
-- limits of the turn. The hub sends a refused request again as `<id>/2`, so
-- those attempts are left out too: a repeat of the request gets the same
-- numbers.
select
  coalesce(
    sum(coalesce(c.cost_micro, r.maximum_micro))
      filter (where r.state <> 'released'), 0
  )::bigint as used_micro,
  count(*) as requests
from usage.reservation r
left join usage.charge c on c.request_id = r.request_id
where r.turn_id = $1
  and r.request_id <> $2
  and not starts_with(r.request_id, $2 || '/')
  and (r.state <> 'released' or r.sent_at is not null);
"
  |> pog.query
  |> pog.parameter(pog.text(r_turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
