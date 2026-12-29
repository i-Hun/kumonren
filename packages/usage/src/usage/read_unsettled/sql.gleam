//// This module contains the code to run the sql queries defined in
//// `./src/usage/read_unsettled/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `list_unsettled` query
/// defined in `./src/usage/read_unsettled/sql/list_unsettled.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListUnsettledRow {
  ListUnsettledRow(
    request_id: String,
    turn_id: String,
    route: String,
    maximum_micro: Int,
    age_seconds: Int,
  )
}

/// Requests that are still running or whose outcome is unknown, oldest first.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_unsettled(
  db: pog.Connection,
) -> Result(pog.Returned(ListUnsettledRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    use turn_id <- decode.field(1, decode.string)
    use route <- decode.field(2, decode.string)
    use maximum_micro <- decode.field(3, decode.int)
    use age_seconds <- decode.field(4, decode.int)
    decode.success(ListUnsettledRow(
      request_id:,
      turn_id:,
      route:,
      maximum_micro:,
      age_seconds:,
    ))
  }

  "-- Requests that are still running or whose outcome is unknown, oldest first.
select
  request_id,
  turn_id,
  route,
  maximum_micro,
  floor(extract(epoch from clock_timestamp() - coalesce(sent_at, created_at)))::bigint
    as age_seconds
from usage.reservation
where state = 'sent'
order by coalesce(sent_at, created_at), request_id;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
