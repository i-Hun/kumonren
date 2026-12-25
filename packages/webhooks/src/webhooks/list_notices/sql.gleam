//// This module contains the code to run the sql queries defined in
//// `./src/webhooks/list_notices/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `list_notices` query
/// defined in `./src/webhooks/list_notices/sql/list_notices.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListNoticesRow {
  ListNoticesRow(
    number: Int,
    turn_id: String,
    conversation: String,
    state: String,
    created_at: String,
    delivery: String,
  )
}

/// The notices of a key after a number.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_notices(
  db: pog.Connection,
  key_id: String,
  arg_2: Int,
) -> Result(pog.Returned(ListNoticesRow), pog.QueryError) {
  let decoder = {
    use number <- decode.field(0, decode.int)
    use turn_id <- decode.field(1, decode.string)
    use conversation <- decode.field(2, decode.string)
    use state <- decode.field(3, decode.string)
    use created_at <- decode.field(4, decode.string)
    use delivery <- decode.field(5, decode.string)
    decode.success(ListNoticesRow(
      number:,
      turn_id:,
      conversation:,
      state:,
      created_at:,
      delivery:,
    ))
  }

  "-- The notices of a key after a number.
select
  number,
  turn_id,
  conversation,
  state,
  to_char(created_at at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') as created_at,
  case
    when delivered_at is not null then 'delivered'
    when created_at < now() - interval '1 day' then 'missed'
    else 'pending'
  end as delivery
from webhooks.notice
where key_id = $1 and number > $2
order by number
limit 100;
"
  |> pog.query
  |> pog.parameter(pog.text(key_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
