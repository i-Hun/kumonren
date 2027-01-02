//// Slice: one tool as the model needs it for a call.

import gleam/list
import gleam/option.{type Option}
import gleam/result
import mcp_hub/catalog
import mcp_hub/offered
import mcp_hub/ports

/// `scopes` are those whose records the person may use, `reference` is
/// `server/tool`.
pub type Command {
  Command(scopes: List(String), reference: String)
}

/// All that a model and a call need to know of a tool.
pub type Description {
  Description(
    server: String,
    name: String,
    description: String,
    /// JSON.
    input_schema: String,
    output: catalog.Output,
    show_error_text: Bool,
    mode: catalog.Mode,
    /// The version of MCP that the server speaks.
    protocol: String,
    /// What its text says of it, for its key.
    about: catalog.Server,
    /// The destination checked again at the gateway, including key ownership.
    place: String,
    /// The argument that is an address, and the calls that a turn may make: both
    /// for a call without a person's yes.
    opens: Option(String),
    turn_limit: Option(Int),
  )
}

/// A saved answer needs a current connection but never the key itself.
pub fn connected(
  keys: ports.Keys,
  tool: Description,
  person: String,
) -> Result(Bool, ports.StoreError) {
  case tool.about.key {
    catalog.Shared -> Ok(True)
    catalog.Personal(_) -> {
      use connections <- result.map(keys.connected(person))
      list.contains(connections, #(tool.server, tool.about.url))
    }
  }
}

/// A tool outside of `scopes` is `NoSuchTool`, as one that does not exist.
pub fn handle(
  store: ports.Catalog,
  command: Command,
) -> Result(Description, offered.Refusal) {
  use #(server, name) <- result.try(
    catalog.read_reference(command.reference)
    |> result.replace_error(offered.NoSuchTool),
  )
  use #(about, tool) <- result.map(offered.tool(
    store,
    command.scopes,
    server,
    name,
  ))
  Description(
    server:,
    name:,
    description: tool.description,
    input_schema: tool.input_schema,
    output: tool.output,
    show_error_text: tool.show_error_text,
    mode: tool.mode,
    protocol: catalog.protocol_text(about.protocol),
    about:,
    place: catalog.place(about.url, about.key),
    opens: tool.opens,
    turn_limit: tool.turn_limit,
  )
}
