//// This module contains the code to run the sql queries defined in
//// `./src/usage/read_limits/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `list_caps` query
/// defined in `./src/usage/read_limits/sql/list_caps.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListCapsRow {
  ListCapsRow(account: String, period: String, limit_micro: Int)
}

/// Every limit of a person or a team.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_caps(
  db: pog.Connection,
) -> Result(pog.Returned(ListCapsRow), pog.QueryError) {
  let decoder = {
    use account <- decode.field(0, decode.string)
    use period <- decode.field(1, decode.string)
    use limit_micro <- decode.field(2, decode.int)
    decode.success(ListCapsRow(account:, period:, limit_micro:))
  }

  "-- Every limit of a person or a team.
select account, period, limit_micro
from usage.cap
order by account, period;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `used_caps` query
/// defined in `./src/usage/read_limits/sql/used_caps.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type UsedCapsRow {
  UsedCapsRow(account: String, limit_micro: Int, used_micro: Int)
}

/// The limits of these accounts in a period and what is used of each, counted as
/// in share_used of a reservation.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn used_caps(
  db: pog.Connection,
  arg_1: List(String),
  l_period: String,
) -> Result(pog.Returned(UsedCapsRow), pog.QueryError) {
  let decoder = {
    use account <- decode.field(0, decode.string)
    use limit_micro <- decode.field(1, decode.int)
    use used_micro <- decode.field(2, decode.int)
    decode.success(UsedCapsRow(account:, limit_micro:, used_micro:))
  }

  "-- The limits of these accounts in a period and what is used of each, counted as
-- in share_used of a reservation.
select
  l.account,
  l.limit_micro,
  coalesce(sum(
    case
      when r.state = 'settled' then coalesce(c.cost_micro, r.maximum_micro)
      when r.state in ('reserved', 'sent') then r.maximum_micro
      else 0
    end
  ), 0)::bigint as used_micro
from usage.cap l
left join usage.share s on s.account = l.account
left join usage.reservation r
  on r.request_id = s.request_id and r.period = l.period
left join usage.charge c on c.request_id = r.request_id
where l.account = any($1::text[]) and l.period = $2
group by l.account, l.limit_micro;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.text(l_period))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
