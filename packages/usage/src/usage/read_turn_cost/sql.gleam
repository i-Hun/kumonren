//// This module contains the code to run the sql queries defined in
//// `./src/usage/read_turn_cost/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `sum_turn_costs` query
/// defined in `./src/usage/read_turn_cost/sql/sum_turn_costs.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SumTurnCostsRow {
  SumTurnCostsRow(turn_id: String, settled_micro: Int, held_micro: Int)
}

/// What each of these turns cost: the charges of settled requests, and the
/// maximums still counted for requests whose price is not known yet. A turn
/// without requests has no row.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn sum_turn_costs(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(SumTurnCostsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use settled_micro <- decode.field(1, decode.int)
    use held_micro <- decode.field(2, decode.int)
    decode.success(SumTurnCostsRow(turn_id:, settled_micro:, held_micro:))
  }

  "-- What each of these turns cost: the charges of settled requests, and the
-- maximums still counted for requests whose price is not known yet. A turn
-- without requests has no row.
select
  r.turn_id,
  coalesce(sum(c.cost_micro), 0)::bigint as settled_micro,
  coalesce(sum(
    case
      when r.state in ('reserved', 'sent') then r.maximum_micro
      when r.state = 'settled' and c.request_id is null then r.maximum_micro
      else 0
    end
  ), 0)::bigint as held_micro
from usage.reservation r
left join usage.charge c on c.request_id = r.request_id
where r.turn_id = any($1::text[])
group by r.turn_id;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `sum_turn_costs` query
/// defined in `./src/usage/read_turn_cost/sql/sum_turn_costs.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SumTurnCostsRow {
  SumTurnCostsRow(turn_id: String, settled_micro: Int, held_micro: Int)
}

/// `sum_turn_cost.sql` for many turns at once. A turn without requests has no
/// row.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn sum_turn_costs(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(SumTurnCostsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use settled_micro <- decode.field(1, decode.int)
    use held_micro <- decode.field(2, decode.int)
    decode.success(SumTurnCostsRow(turn_id:, settled_micro:, held_micro:))
  }

  "-- `sum_turn_cost.sql` for many turns at once. A turn without requests has no
-- row.
select
  r.turn_id,
  coalesce(sum(c.cost_micro), 0)::bigint as settled_micro,
  coalesce(sum(
    case
      when r.state in ('reserved', 'sent') then r.maximum_micro
      when r.state = 'settled' and c.request_id is null then r.maximum_micro
      else 0
    end
  ), 0)::bigint as held_micro
from usage.reservation r
left join usage.charge c on c.request_id = r.request_id
where r.turn_id = any($1::text[])
group by r.turn_id;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
