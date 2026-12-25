//// This module contains the code to run the sql queries defined in
//// `./src/usage/read_account/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `account_spend` query
/// defined in `./src/usage/read_account/sql/account_spend.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AccountSpendRow {
  AccountSpendRow(limit_micro: Option(Int), settled_micro: Int, held_micro: Int)
}

/// What one account spent in a period, counted as its limit counts it, and the
/// limit, if it has one.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn account_spend(
  db: pog.Connection,
  arg_1: String,
  l_period: String,
) -> Result(pog.Returned(AccountSpendRow), pog.QueryError) {
  let decoder = {
    use limit_micro <- decode.field(0, decode.optional(decode.int))
    use settled_micro <- decode.field(1, decode.int)
    use held_micro <- decode.field(2, decode.int)
    decode.success(AccountSpendRow(limit_micro:, settled_micro:, held_micro:))
  }

  "-- What one account spent in a period, counted as its limit counts it, and the
-- limit, if it has one.
select
  l.limit_micro,
  coalesce(sum(coalesce(c.cost_micro, r.maximum_micro))
    filter (where r.state = 'settled'), 0)::bigint as settled_micro,
  coalesce(sum(r.maximum_micro)
    filter (where r.state in ('reserved', 'sent')), 0)::bigint as held_micro
from (select $1::text as account) as a
left join usage.cap l on l.account = a.account and l.period = $2
left join usage.share s on s.account = a.account
left join usage.reservation r
  on r.request_id = s.request_id and r.period = $2
left join usage.charge c on c.request_id = r.request_id
group by l.limit_micro;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(l_period))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
