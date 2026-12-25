//// This module contains the code to run the sql queries defined in
//// `./src/usage/read_turn_used/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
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

/// The most that one request of the turn itself reserved. The id of such a
/// request starts with the turn; the requests that only count against its limits
/// start with another one.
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

  "-- The most that one request of the turn itself reserved. The id of such a
-- request starts with the turn; the requests that only count against its limits
-- start with another one.
select coalesce(max(maximum_micro), 0)::bigint as maximum_micro
from usage.reservation
where turn_id = $1 and starts_with(request_id, $1 || '/');
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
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
  coalesce(sum(coalesce(c.cost_micro, r.maximum_micro)), 0)::bigint as used_micro,
  count(*) as requests
from usage.reservation r
left join usage.charge c on c.request_id = r.request_id
where r.turn_id = $1
  and r.request_id <> $2
  and not starts_with(r.request_id, $2 || '/')
  and r.state <> 'released';
"
  |> pog.query
  |> pog.parameter(pog.text(r_turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
