//// This module contains the code to run the sql queries defined in
//// `./src/mcp_calls/open_address/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `list_answers` query
/// defined in `./src/mcp_calls/open_address/sql/list_answers.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListAnswersRow {
  ListAnswersRow(address: Option(String), result: Option(String))
}

/// The last answers of the tools of one server in a conversation, and the address
/// that each of them opened.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_answers(
  db: pog.Connection,
  session_id: String,
  arg_2: String,
) -> Result(pog.Returned(ListAnswersRow), pog.QueryError) {
  let decoder = {
    use address <- decode.field(0, decode.optional(decode.string))
    use result <- decode.field(1, decode.optional(decode.string))
    decode.success(ListAnswersRow(address:, result:))
  }

  "-- The last answers of the tools of one server in a conversation, and the address
-- that each of them opened.
select address, result
from mcp_calls.call
where session_id = $1 and split_part(tool, '/', 1) = $2
  and allowed_at is not null and result is not null
order by created_at desc
limit 200;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
