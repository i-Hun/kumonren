//// Kumonren as an MCP server, for an assistant outside it: JSON-RPC
//// over one POST, answered with JSON. No session is kept, so every request shows
//// its caller again. It speaks the revision without a handshake and the ones
//// with `initialize`, because the hub does not choose the client.

import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode.{type Decoder}
import gleam/http.{Post}
import gleam/http/request
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import hub/api_caller.{type Caller}
import hub/context.{type Context}
import hub/mcp_endpoint/tools
import hub/model_setting
import wisp.{type Request, type Response}

const modern = "2026-07-28"

/// The revisions with `initialize`, the newest first.
const newest_handshake = "2025-11-25"

const handshake = [newest_handshake, "2025-06-18", "2025-03-26"]

type Message {
  Message(
    /// A number or a text, and it goes back as it came. `None` for a
    /// notification.
    id: Option(Json),
    method: String,
    tool: String,
    arguments: Dynamic,
    /// The revision that `initialize` asks for.
    revision: String,
  )
}

/// Who may ask is decided as for the public API: a key of a program, the token
/// of the local user or the session of a browser with its form key.
pub fn handle(request: Request, context: Context) -> Response {
  use caller <- api_caller.require(request, context)
  use <- wisp.require_method(request, Post)
  use body <- wisp.require_json(request)
  case decode.run(body, decoder()) {
    Error(_) -> problem(json.null(), -32_600, "not a JSON-RPC request", 400)
    Ok(message) ->
      case message.id {
        None -> wisp.response(202)
        Some(id) ->
          case disagrees(request, message) {
            True ->
              problem(id, -32_020, "the headers do not match the body", 400)
            False -> answer(request, context, caller, id, message)
          }
      }
  }
  |> wisp.set_header("cache-control", "no-store")
}

/// Whatever stands in front of the hub may decide by these headers, so they must
/// say what the body says.
fn disagrees(request: Request, message: Message) -> Bool {
  let differs = fn(header, value) {
    case request.get_header(request, header) {
      Ok(given) -> given != value
      Error(Nil) -> False
    }
  }
  differs("mcp-method", message.method)
  || { message.method == "tools/call" && differs("mcp-name", message.tool) }
}

fn answer(
  request: Request,
  context: Context,
  caller: Caller,
  id: Json,
  message: Message,
) -> Response {
  case message.method {
    "server/discover" ->
      complete(id, [
        #("supportedVersions", json.array([modern], json.string)),
        #("capabilities", capabilities()),
        #("serverInfo", server_info()),
        ..cached()
      ])
    "initialize" -> {
      let revision = case list.contains(handshake, message.revision) {
        True -> message.revision
        False -> newest_handshake
      }
      complete(id, [
        #("protocolVersion", json.string(revision)),
        #("capabilities", capabilities()),
        #("serverInfo", server_info()),
      ])
    }
    "ping" -> result(id, [])
    "tools/list" ->
      complete(id, [
        #(
          "tools",
          json.array(
            tools.all(model_setting.names(
              context.model,
              context.additional_models,
            )),
            tools.describe,
          ),
        ),
        ..cached()
      ])
    "tools/call" ->
      case
        tools.call(request, context, caller, message.tool, message.arguments)
      {
        Ok(said) -> complete(id, content(said))
        Error(tools.UnknownTool) ->
          problem(id, -32_602, "there is no such tool", 200)
      }
    _ -> problem(id, -32_601, "there is no such method", 200)
  }
}

fn content(said: tools.Said) -> List(#(String, Json)) {
  let text =
    json.object([
      #("type", json.string("text")),
      #("text", json.string(said.text)),
    ])
  [
    #("content", json.preprocessed_array([text])),
    #("isError", json.bool(said.failed)),
  ]
}

fn capabilities() -> Json {
  json.object([#("tools", json.object([]))])
}

fn server_info() -> Json {
  json.object([
    #("name", json.string("kumonren")),
    #("version", json.string("1")),
  ])
}

/// The tools change only with the hub.
fn cached() -> List(#(String, Json)) {
  [#("ttlMs", json.int(0)), #("cacheScope", json.string("private"))]
}

/// The newer revision wants to hear that a result is whole; the older ones skip
/// the field.
fn complete(id: Json, fields: List(#(String, Json))) -> Response {
  result(id, [#("resultType", json.string("complete")), ..fields])
}

fn result(id: Json, fields: List(#(String, Json))) -> Response {
  envelope(id, #("result", json.object(fields)), 200)
}

fn problem(id: Json, code: Int, message: String, status: Int) -> Response {
  let error =
    json.object([
      #("code", json.int(code)),
      #("message", json.string(message)),
    ])
  envelope(id, #("error", error), status)
}

fn envelope(id: Json, outcome: #(String, Json), status: Int) -> Response {
  json.object([#("jsonrpc", json.string("2.0")), #("id", id), outcome])
  |> json.to_string
  |> wisp.json_response(status)
}

fn decoder() -> Decoder(Message) {
  let id =
    decode.one_of(decode.map(decode.string, json.string), [
      decode.map(decode.int, json.int),
    ])
  let nothing = dynamic.properties([])
  use id <- decode.optional_field("id", None, decode.map(id, Some))
  use method <- decode.field("method", decode.string)
  use #(tool, arguments, revision) <- decode.optional_field(
    "params",
    #("", nothing, ""),
    {
      use tool <- decode.optional_field("name", "", decode.string)
      use arguments <- decode.optional_field(
        "arguments",
        nothing,
        decode.dynamic,
      )
      use revision <- decode.optional_field(
        "protocolVersion",
        "",
        decode.string,
      )
      decode.success(#(tool, arguments, revision))
    },
  )
  decode.success(Message(id:, method:, tool:, arguments:, revision:))
}
