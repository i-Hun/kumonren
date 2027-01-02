//// Whether a server that a person added for themselves is still theirs to call:
//// the operator may have taken its host off the list since. Asked before every
//// call, so the list holds for each one and not only for the adding.

import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context, type McpTools}
import hub/own_servers
import mcp_hub.{type CallerRefusal}
import rights

/// `reference` is `server/tool`. True for a server of nobody's own.
pub fn check(
  context: Context,
  keys: mcp_hub.Keys,
  person: String,
  reference: String,
) -> Result(Bool, CallerRefusal) {
  case context.mcp {
    None -> Ok(True)
    Some(mcp) -> of(context, mcp, keys, person, reference)
  }
}

fn of(
  context: Context,
  mcp: McpTools,
  keys: mcp_hub.Keys,
  person: String,
  reference: String,
) -> Result(Bool, CallerRefusal) {
  let server = case string.split_once(reference, "/") {
    Ok(#(server, _)) -> server
    Error(Nil) -> reference
  }
  use held <- result.try(
    mcp_hub.servers_of(mcp.catalog, keys, scopes: ["personal/" <> person])
    |> result.replace_error(mcp_hub.Undecided),
  )
  case list.find(held, fn(one) { one.name == server }) {
    Error(Nil) -> Ok(True)
    Ok(found) -> {
      let listed =
        own_servers.address(found.text)
        |> option.map(own_servers.listed(mcp.own, _))
      use <- bool.guard(listed == Some(True), Ok(True))
      let store = rights.postgres(context.database)
      case rights.require_administrator(store, person:) {
        Ok(Nil) -> Ok(True)
        Error(refusal) if refusal == rights.Denied -> Ok(False)
        Error(_) -> Error(mcp_hub.Undecided)
      }
    }
  }
}
