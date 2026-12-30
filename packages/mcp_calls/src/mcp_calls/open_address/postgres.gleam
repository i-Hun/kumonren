//// The recent answers that may show an address in this conversation.

import gleam/list
import gleam/option
import gleam/result
import mcp_calls/open_address/rule.{type Shown}
import mcp_calls/open_address/sql
import mcp_calls/store_error.{type StoreError}
import pog

pub fn answers(
  database: pog.Connection,
  session_id: String,
  server: String,
) -> Result(List(Shown), StoreError) {
  use found <- result.map(
    store_error.map_query(sql.list_answers(database, session_id, server)),
  )
  list.filter_map(found.rows, fn(row) {
    let sql.ListAnswersRow(address:, result: text) = row
    option.to_result(text, Nil)
    |> result.map(rule.Shown(address:, text: _))
  })
}
