//// Slice: one tool as the model needs it for a call.

import gleam/option.{type Option}
import gleam/result
import mcp_hub/catalog
import mcp_hub/offered
import mcp_hub/ports

pub type Command {
  Command(scopes: List(String), reference: String)
}

pub type Description {
  Description(
    server: String,
    name: String,
    description: String,
    /// JSON.
    input_schema: String,
    output: catalog.Output,
    asks: Bool,
    /// It asks, and no other tool may stand in a list with it.
    alone: Bool,
    /// The version of MCP that the server speaks.
    protocol: String,
    /// What its text says of it, for its key.
    about: catalog.Server,
    /// The argument that is an address, and the calls that a turn may make: both
    /// for a call without a person's yes.
    opens: Option(String),
    turn_limit: Option(Int),
  )
}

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
    asks: catalog.asks(tool),
    alone: tool.mode == catalog.AskAlone,
    protocol: catalog.protocol_text(about.protocol),
    about:,
    opens: tool.opens,
    turn_limit: tool.turn_limit,
  )
}
