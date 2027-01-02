//// Slice: one call of a tool through the gateway, sent once.

import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option}
import gleam/result
import mcp_calls/arguments
import mcp_calls/call_tool/reply.{type Reply}
import mcp_calls/output_schema.{type Schema}
import mcp_calls/ports.{type Gateway}

/// One call. Its permission and its record are the matter of the caller.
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
    reader: ports.Reader,
    show_error_text: Bool,
    /// One more field of `_meta`, as the hub prepared it.
    meta: Option(#(String, String)),
  )
}

/// Why there is no answer.
pub type CallError {
  /// Not sent.
  ArgumentsNotRead(error: json.DecodeError)
  /// Nobody knows what became of the call.
  NotAnswered(error: ports.GatewayError)
  /// Nobody knows either. The error is that of the whole body as JSON.
  ReplyNotRead(error: json.DecodeError)
}

/// Sends once and never repeats, whatever comes back.
pub fn handle(gateway: Gateway, command: Command) -> Result(Reply, CallError) {
  let Command(
    token:,
    call_id:,
    server:,
    tool:,
    protocol:,
    key:,
    arguments:,
    output:,
    reader:,
    show_error_text:,
    meta: extra,
  ) = command
  use values <- result.try(
    arguments.parse(arguments) |> result.map_error(ArgumentsNotRead),
  )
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
          #("_meta", meta(call_id, protocol, extra)),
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
  use body <- result.try(
    list.append(headers, option.values([key]))
    |> gateway(json.to_string(body))
    |> result.map_error(NotAnswered),
  )
  reply.read(body, output, reader, show_error_text)
  |> result.map_error(ReplyNotRead)
}

/// Since 2026-07-28 each request says what `initialize` said before.
fn meta(
  call_id: String,
  protocol: String,
  extra: Option(#(String, String)),
) -> Json {
  let field = fn(name) { "io.modelcontextprotocol/" <> name }
  let ours = [
    #(arguments.call_key, json.string(call_id)),
    ..option.values([extra])
    |> list.map(fn(one) { #(one.0, json.string(one.1)) })
  ]
  case protocol {
    "2025-11-25" -> json.object(ours)
    _ ->
      json.object(
        list.append(ours, [
          #(field("protocolVersion"), json.string(protocol)),
          #(field("clientCapabilities"), json.object([])),
          #(
            field("clientInfo"),
            json.object([
              #("name", json.string("kumonren")),
              #("version", json.string("1")),
            ]),
          ),
        ]),
      )
  }
}
