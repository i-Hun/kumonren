//// Read settled action log entries for the destination holding the lease.

import audit/list_actions/postgres as list_actions
import audit/search_actions/postgres as search_actions
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import pog
import storage

pub fn unsent(
  database: pog.Connection,
  limit: Int,
) -> Result(List(search_actions.Stored), storage.Failure) {
  use position <- result.try(search_actions.take_position(database))
  case position {
    None -> Ok([])
    Some(sent) -> {
      use newest <- result.try(search_actions.newest(database))
      use entries <- result.try(list_actions.list(database, sent, limit))
      case list.filter(entries, fn(entry) { entry.0 <= newest }) {
        // Nothing to send: the lease ends at once.
        [] -> search_actions.move(database, sent) |> result.replace([])
        settled -> Ok(settled)
      }
    }
  }
}
