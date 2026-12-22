//// This module contains the code to run the sql queries defined in
//// `./src/usage/read_turn_cost/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `sum_turn_cost` query
/// defined in `./src/usage/read_turn_cost/sql/sum_turn_cost.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SumTurnCostRow {
  SumTurnCostRow(settled_micro: Int, held_micro: Int)
}

/// What one turn cost: the charges of settled requests, and the maximums still
/// counted for requests whose price is not known yet.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn sum_turn_cost(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(SumTurnCostRow), pog.QueryError) {
  let decoder = {
    use settled_micro <- decode.field(0, decode.int)
    use held_micro <- decode.field(1, decode.int)
    decode.success(SumTurnCostRow(settled_micro:, held_micro:))
  }

  "-- What one turn cost: the charges of settled requests, and the maximums still
-- counted for requests whose price is not known yet.
select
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
where r.turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
