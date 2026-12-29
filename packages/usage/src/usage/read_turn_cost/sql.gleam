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

/// A row you get from running the `sum_turn_tokens` query
/// defined in `./src/usage/read_turn_cost/sql/sum_turn_tokens.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SumTurnTokensRow {
  SumTurnTokensRow(
    turn_id: String,
    input_tokens: Int,
    output_tokens: Int,
    model: String,
    incomplete: Bool,
    cost_micro: Int,
  )
}

/// What the requests that each of the turns $1 made have used: the tokens that
/// the provider reported, the model that answered last, whether a request has no
/// report, and the cost, counted like sum_turn_costs.sql. $2 are the turns that
/// may have paid. A request id starts with the turn that made it, except image
/// and consultation ids, which count for the paying turn. A turn without requests
/// has no row.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn sum_turn_tokens(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: List(String),
) -> Result(pog.Returned(SumTurnTokensRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use input_tokens <- decode.field(1, decode.int)
    use output_tokens <- decode.field(2, decode.int)
    use model <- decode.field(3, decode.string)
    use incomplete <- decode.field(4, decode.bool)
    use cost_micro <- decode.field(5, decode.int)
    decode.success(SumTurnTokensRow(
      turn_id:,
      input_tokens:,
      output_tokens:,
      model:,
      incomplete:,
      cost_micro:,
    ))
  }

  "-- What the requests that each of the turns $1 made have used: the tokens that
-- the provider reported, the model that answered last, whether a request has no
-- report, and the cost, counted like sum_turn_costs.sql. $2 are the turns that
-- may have paid. A request id starts with the turn that made it, except image
-- and consultation ids, which count for the paying turn. A turn without requests
-- has no row.
with request as (
  select
    case
      when starts_with(r.request_id, 'image-')
        or starts_with(r.request_id, 'consult/') then r.turn_id
      else split_part(r.request_id, '/', 1)
    end as turn_id,
    r.request_id,
    r.state,
    r.maximum_micro,
    r.created_at,
    c.request_id as charged,
    c.input_tokens,
    c.output_tokens,
    c.cost_micro,
    c.model_actual
  from usage.reservation r
  left join usage.charge c on c.request_id = r.request_id
  where r.turn_id = any($2::text[])
)
select
  coalesce(turn_id, '') as turn_id,
  coalesce(sum(input_tokens), -1)::bigint as input_tokens,
  coalesce(sum(output_tokens), -1)::bigint as output_tokens,
  coalesce((array_agg(model_actual order by created_at desc, request_id desc)
    filter (where model_actual is not null))[1], '') as model,
  bool_or(charged is null) as incomplete,
  (coalesce(sum(cost_micro), 0) + coalesce(sum(
    case
      when state in ('reserved', 'sent') then maximum_micro
      when state = 'settled' and charged is null then maximum_micro
      else 0
    end
  ), 0))::bigint as cost_micro
from request
where turn_id = any($1::text[]) and state <> 'released'
group by turn_id;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
