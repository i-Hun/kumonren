//// This module contains the code to run the sql queries defined in
//// `./src/mcp_calls/recent/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `recent_tools` query
/// defined in `./src/mcp_calls/recent/sql/recent_tools.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RecentToolsRow {
  RecentToolsRow(session_id: Option(String), tool: Option(String))
}

/// The tools that conversations called, the last called first: no argument and
/// no answer.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn recent_tools(
  db: pog.Connection,
) -> Result(pog.Returned(RecentToolsRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.optional(decode.string))
    use tool <- decode.field(1, decode.optional(decode.string))
    decode.success(RecentToolsRow(session_id:, tool:))
  }

  "-- The tools that conversations called, the last called first: no argument and
-- no answer.
select session_id, tool
from mcp_calls.call
where session_id is not null
  -- A list of calls is no call of a tool: its rows are kept beside it.
  and (tool = 'send' or tool like '%/%')
group by session_id, tool
order by max(created_at) desc
limit 200;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
