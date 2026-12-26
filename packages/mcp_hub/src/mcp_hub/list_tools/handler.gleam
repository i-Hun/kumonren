//// Slice: every tool of the servers of some scopes, for a person who writes an
//// agent and names them.

import gleam/list
import gleam/result
import gleam/string
import mcp_hub/catalog
import mcp_hub/offered
import mcp_hub/ports

/// `scopes` are those whose servers the agent would work with.
pub type Command {
  Command(scopes: List(String))
}

/// A tool as an agent names it.
pub type Listed {
  Listed(
    /// `server/tool`.
    reference: String,
    /// Its beginning, when it is long.
    description: String,
    mode: catalog.Mode,
  )
}

/// Characters of a description.
const description_limit = 300

/// By name. A server whose text cannot be read is reported and left out.
pub fn handle(
  store: ports.Catalog,
  command: Command,
  report: fn(String) -> Nil,
) -> Result(List(Listed), ports.StoreError) {
  let which = fn(entry: catalog.Entry) {
    list.contains(command.scopes, entry.scope)
  }
  use servers <- result.map(offered.servers(store, which, report))
  list.flat_map(servers, fn(found) {
    let #(entry, server) = found
    use tool <- list.map(server.tools)
    let description = case string.length(tool.description) > description_limit {
      True -> string.slice(tool.description, 0, description_limit) <> "…"
      False -> tool.description
    }
    Listed(
      reference: catalog.reference(entry.name, tool.name),
      description:,
      mode: tool.mode,
    )
  })
  |> list.sort(fn(a, b) { string.compare(a.reference, b.reference) })
}
