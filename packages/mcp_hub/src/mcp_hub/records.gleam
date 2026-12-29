//// The entries that changes of servers leave in the action log, with the scope of
//// the server as target.

import audit
import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{None}
import gleam/result
import mcp_hub/catalog.{type Entry}
import mcp_hub/ports
import mcp_hub/store
import pog

/// Who may use a server now, in the transaction of the change.
pub fn admitted(
  transaction: pog.Connection,
  actor: audit.Actor,
  entry: Entry,
) -> Result(Nil, ports.StoreError) {
  let #(name, teams) = case entry.audience {
    catalog.Everybody -> #("mcp.server_for_everybody", [])
    catalog.Teams(teams) -> #("mcp.server_for_teams", teams)
  }
  let teams =
    list.index_map(teams, fn(team, index) {
      #("team_" <> int.to_string(index + 1), audit.Code(team))
    })
  record(transaction, name, actor, entry, teams)
}

/// In the transaction of the change.
pub fn changed(
  transaction: pog.Connection,
  name: String,
  actor: audit.Actor,
  entry: Entry,
) -> Result(Nil, ports.StoreError) {
  record(transaction, name, actor, entry, [])
}

fn record(
  transaction: pog.Connection,
  name: String,
  actor: audit.Actor,
  entry: Entry,
  facts: List(#(String, audit.Fact)),
) -> Result(Nil, ports.StoreError) {
  audit.record_action(
    transaction,
    audit.Action(
      actor:,
      on_behalf_of: None,
      name:,
      target: entry.scope,
      outcome: audit.Done,
      facts: dict.from_list([#("server", audit.Code(entry.name)), ..facts]),
    ),
  )
  |> result.map_error(store.failure)
}
