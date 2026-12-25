//// Slice: one call of a tool through the gateway, sent once.

import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option}
import gleam/result
import mcp_calls/arguments
import mcp_calls/call_tool/reply.{type Reply}
import mcp_calls/output_schema.{type Schema}
import mcp_calls/ports.{type Gateway}

pub type Command {
  Command(
    /// Of the turn: the gateway and the hub check it.
    token: String,
    call_id: String,
    server: String,
    tool: String,
    /// The version of MCP that the server speaks.
    protocol: String,
    /// A header with the key of the server, only for the gateway.
    key: Option(#(String, String)),
    /// JSON object.
    arguments: String,
    /// Of the result.
    output: Schema,
    /// The answer goes to a file and not to the model.
    whole: Bool,
  )
}

/// An error when nobody knows what became of the call.
pub fn handle(gateway: Gateway, command: Command) -> Result(Reply, Nil) {
  let Command(
    token:,
    call_id:,
    server:,
    tool:,
    protocol:,
    key:,
    arguments:,
    output:,
    whole:,
  ) = command
  use values <- result.try(arguments.parse(arguments))
  // How the gateway names a tool of one of its servers.
  let name = server <> "_" <> tool
  let body =
    json.object([
      #("jsonrpc", json.string("2.0")),
      #("id", json.int(1)),
      #("method", json.string("tools/call")),
      #(
        "params",
        json.object([
          #("name", json.string(name)),
          #("arguments", values),
          #("_meta", meta(call_id, protocol)),
        ]),
      ),
    ])
  let headers = [
    #("authorization", "Bearer " <> token),
    #("accept", "application/json, text/event-stream"),
    #("mcp-protocol-version", protocol),
    #("mcp-method", "tools/call"),
    #("mcp-name", name),
  ]
  list.append(headers, option.values([key]))
  |> gateway(json.to_string(body))
  |> result.try(reply.read(_, output, whole))
}

/// Since 2026-07-28 each request says what `initialize` said before.
fn meta(call_id: String, protocol: String) -> Json {
  let field = fn(name) { "io.modelcontextprotocol/" <> name }
  let call = #(arguments.call_key, json.string(call_id))
  case protocol {
    "2025-11-25" -> json.object([call])
    _ ->
      json.object([
        call,
        #(field("protocolVersion"), json.string(protocol)),
        #(field("clientCapabilities"), json.object([])),
        #(
          field("clientInfo"),
          json.object([
            #("name", json.string("kumonren")),
            #("version", json.string("1")),
          ]),
        ),
      ])
  }
}
