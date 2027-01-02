//// Public entry for which tools conversations called lately, for a preview of
//// the permission rules. No argument and no answer leaves.

import gleam/list
import gleam/option.{Some}
import gleam/result
import mcp_calls/recent/sql
import pog
import storage

/// The latest turn of a conversation to call this tool.
pub type Recent {
  Recent(session_id: String, tool: String, turn_id: String)
}

/// The last 200 different pairs, the last called first.
pub fn list(database: pog.Connection) -> Result(List(Recent), storage.Failure) {
  use found <- result.map(
    sql.recent_tools(database) |> result.map_error(storage.failure),
  )
  list.filter_map(found.rows, fn(row) {
    case row.session_id, row.tool {
      Some(session_id), Some(tool) ->
        Ok(Recent(session_id:, tool:, turn_id: row.turn_id))
      _, _ -> Error(Nil)
    }
  })
}
