//// This module contains the code to run the sql queries defined in
//// `./src/usage/read_spend/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `spend_by_account` query
/// defined in `./src/usage/read_spend/sql/spend_by_account.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SpendByAccountRow {
  SpendByAccountRow(
    key: String,
    requests: Int,
    settled_micro: Int,
    unsettled_micro: Int,
  )
}

/// A request counts once for each of its shares. Released and never-sent ones
/// are not spend. Settled and unsettled money stay apart. The share of the
/// installation only counts toward its limit and is not one more who pays.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn spend_by_account(
  db: pog.Connection,
) -> Result(pog.Returned(SpendByAccountRow), pog.QueryError) {
  let decoder = {
    use key <- decode.field(0, decode.string)
    use requests <- decode.field(1, decode.int)
    use settled_micro <- decode.field(2, decode.int)
    use unsettled_micro <- decode.field(3, decode.int)
    decode.success(SpendByAccountRow(
      key:,
      requests:,
      settled_micro:,
      unsettled_micro:,
    ))
  }

  "-- A request counts once for each of its shares. Released and never-sent ones
-- are not spend. Settled and unsettled money stay apart. The share of the
-- installation only counts toward its limit and is not one more who pays.
select
  coalesce(s.account, 'not recorded') as key,
  count(*) as requests,
  coalesce(sum(coalesce(c.cost_micro, r.maximum_micro))
    filter (where r.state = 'settled'), 0)::bigint as settled_micro,
  coalesce(sum(r.maximum_micro)
    filter (where r.state = 'sent'), 0)::bigint as unsettled_micro
from usage.reservation r
left join usage.share s on s.request_id = r.request_id
  and s.account not like 'loop/%' and s.account <> 'installation'
left join usage.charge c on c.request_id = r.request_id
where r.state in ('sent', 'settled')
group by 1
order by 1;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `spend_by_model` query
/// defined in `./src/usage/read_spend/sql/spend_by_model.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SpendByModelRow {
  SpendByModelRow(
    key: String,
    requests: Int,
    settled_micro: Int,
    unsettled_micro: Int,
  )
}

/// The model is the one that the charge names, else the route that was asked.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn spend_by_model(
  db: pog.Connection,
) -> Result(pog.Returned(SpendByModelRow), pog.QueryError) {
  let decoder = {
    use key <- decode.field(0, decode.string)
    use requests <- decode.field(1, decode.int)
    use settled_micro <- decode.field(2, decode.int)
    use unsettled_micro <- decode.field(3, decode.int)
    decode.success(SpendByModelRow(
      key:,
      requests:,
      settled_micro:,
      unsettled_micro:,
    ))
  }

  "-- The model is the one that the charge names, else the route that was asked.
select
  coalesce(c.model_actual, r.route) as key,
  count(*) as requests,
  coalesce(sum(coalesce(c.cost_micro, r.maximum_micro))
    filter (where r.state = 'settled'), 0)::bigint as settled_micro,
  coalesce(sum(r.maximum_micro)
    filter (where r.state = 'sent'), 0)::bigint as unsettled_micro
from usage.reservation r
left join usage.charge c on c.request_id = r.request_id
where r.state in ('sent', 'settled')
group by 1
order by 1;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `spend_by_turn` query
/// defined in `./src/usage/read_spend/sql/spend_by_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SpendByTurnRow {
  SpendByTurnRow(
    key: String,
    requests: Int,
    settled_micro: Int,
    unsettled_micro: Int,
  )
}

/// What each turn spent. Settled and unsettled money stay apart.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn spend_by_turn(
  db: pog.Connection,
) -> Result(pog.Returned(SpendByTurnRow), pog.QueryError) {
  let decoder = {
    use key <- decode.field(0, decode.string)
    use requests <- decode.field(1, decode.int)
    use settled_micro <- decode.field(2, decode.int)
    use unsettled_micro <- decode.field(3, decode.int)
    decode.success(SpendByTurnRow(
      key:,
      requests:,
      settled_micro:,
      unsettled_micro:,
    ))
  }

  "-- What each turn spent. Settled and unsettled money stay apart.
select
  r.turn_id as key,
  count(*) as requests,
  coalesce(sum(coalesce(c.cost_micro, r.maximum_micro))
    filter (where r.state = 'settled'), 0)::bigint as settled_micro,
  coalesce(sum(r.maximum_micro)
    filter (where r.state = 'sent'), 0)::bigint as unsettled_micro
from usage.reservation r
left join usage.charge c on c.request_id = r.request_id
where r.state in ('sent', 'settled')
group by 1
order by 1;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
