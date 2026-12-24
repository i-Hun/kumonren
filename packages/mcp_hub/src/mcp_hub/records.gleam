//// The entries that changes of servers leave in the action log, with the scope of
//// the server as target.

import audit
import gleam/dict
import gleam/option.{None}
import gleam/result
import mcp_hub/catalog.{type Entry}
import mcp_hub/ports
import mcp_hub/store
import pog

/// In the transaction of the change.
pub fn changed(
  tx: pog.Connection,
  name: String,
  person: String,
  entry: Entry,
  facts: List(#(String, String)),
) -> Result(Nil, ports.StoreError) {
  let facts =
    dict.from_list([#("server", entry.name), ..facts])
    |> dict.map_values(fn(_, value) { audit.Code(value) })
  audit.record_action(
    tx,
    audit.Action(
      actor: audit.Person(person),
      on_behalf_of: None,
      name:,
      target: entry.scope,
      outcome: audit.Done,
      facts:,
    ),
  )
  |> result.map_error(store.failure)
}
