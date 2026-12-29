//// Public entry for which tools conversations called lately, for a preview of
//// the permission rules. No argument and no answer leaves.

import gleam/list
import gleam/option.{Some}
import gleam/result
import mcp_calls/recent/sql
import pog
import storage

/// A conversation and the `server/tool` that it called.
pub type Recent {
  Recent(session_id: String, tool: String)
}

/// The last 200 different pairs, the last called first.
pub fn list(database: pog.Connection) -> Result(List(Recent), storage.Failure) {
  use found <- result.map(
    sql.recent_tools(database) |> result.map_error(storage.failure),
  )
  list.filter_map(found.rows, fn(row) {
    case row.session_id, row.tool {
      Some(session_id), Some(tool) -> Ok(Recent(session_id:, tool:))
      _, _ -> Error(Nil)
    }
  })
}
