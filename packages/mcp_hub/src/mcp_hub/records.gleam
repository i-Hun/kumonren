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
) -> Result(Nil, ports.StoreError) {
  audit.record_action(
    tx,
    audit.Action(
      actor: audit.Person(person),
      on_behalf_of: None,
      name:,
      target: entry.scope,
      outcome: audit.Done,
      facts: dict.from_list([#("server", audit.Code(entry.name))]),
    ),
  )
  |> result.map_error(store.failure)
}
