//// What a published version of an MCP server says: where it is and which of its
//// tools we offer. A tool that is not in the text does not exist for anybody.
//// Pure.

import gleam/bit_array
import gleam/bool
import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import mcp_calls

/// A server that is switched on: `name` is unique in the installation.
pub type Entry {
  Entry(name: String, scope: String)
}

/// Which revision of MCP the server speaks.
pub type Protocol {
  /// 2026-07-28: no session.
  Stateless
  /// 2025-11-25: the gateway opens a session for each call.
  WithSession
}

pub type Mode {
  Allow
  /// A person is asked about each call.
  Ask
}

pub type Output =
  mcp_calls.OutputSchema

pub type Tool {
  Tool(
    name: String,
    description: String,
    /// JSON.
    input_schema: String,
    /// What of an answer the model may see.
    output: Output,
    mode: Mode,
    /// The argument that is an address which the tool opens. Without a person's yes
    /// it is only one that they wrote or that this server showed (`mcp_calls`).
    opens: Option(String),
    /// How many calls one turn may make without a person's yes.
    turn_limit: Option(Int),
  )
}

pub type Server {
  Server(
    url: String,
    protocol: Protocol,
    description: String,
    tools: List(Tool),
  )
}

/// Stricter than the gateway: it takes dots too. It ends the name with an
/// underscore before the name of a tool.
const name_limit = 63

const name_characters = "abcdefghijklmnopqrstuvwxyz0123456789-"

/// Half of what MCP allows: a question to a person names the server too, and no
/// identifier there is longer than 128.
const tool_name_limit = 64

const tool_name_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_."

const host_limit = 253

const host_characters = "abcdefghijklmnopqrstuvwxyz0123456789-."

const path_limit = 1024

const path_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~/"

/// Bytes of a text.
const body_limit = 500_000

pub fn valid_name(name: String) -> Bool {
  made_of(name, name_characters, name_limit)
  && !string.starts_with(name, "-")
  && !string.ends_with(name, "-")
}

fn made_of(text: String, characters: String, limit: Int) -> Bool {
  text != ""
  && string.length(text) <= limit
  && list.all(string.to_graphemes(text), string.contains(characters, _))
}

/// Reads the text of a version. The error says what is wrong, for whoever
/// publishes it.
pub fn read(body: String) -> Result(Server, String) {
  use <- bool.guard(
    bit_array.byte_size(<<body:utf8>>) > body_limit,
    Error("the text is longer than 500 KB"),
  )
  use server <- result.try(
    json.parse(body, server_decoder()) |> result.map_error(describe),
  )
  use <- bool.guard(
    !valid_url(server.url),
    Error("url is not a plain HTTP address"),
  )
  use <- bool.guard(server.description == "", Error("description is empty"))
  use <- bool.guard(server.tools == [], Error("there are no tools"))
  use _ <- result.map(
    list.try_fold(server.tools, [], fn(before, tool) {
      let bad = fn(problem) { Error("tool " <> tool.name <> ": " <> problem) }
      case made_of(tool.name, tool_name_characters, tool_name_limit) {
        False -> bad("its name is not allowed")
        True ->
          case list.contains(before, tool.name), tool.description {
            True, _ -> bad("it is there twice")
            _, "" -> bad("description is empty")
            _, _ ->
              case opens_an_argument(tool), tool.turn_limit {
                False, _ -> bad("opens is not a property of its input_schema")
                _, Some(limit) if limit < 1 -> bad("turn_limit is not above 0")
                _, _ -> Ok([tool.name, ..before])
              }
          }
      }
    }),
  )
  server
}

/// A name with a typing error would leave every address open.
fn opens_an_argument(tool: Tool) -> Bool {
  case tool.opens {
    None -> True
    Some(argument) -> {
      let property = decode.at(["properties", argument], decode.dynamic)
      json.parse(tool.input_schema, property) |> result.is_ok
    }
  }
}

/// The parts of a `url`. The path has a slash at least.
pub type Address {
  Address(encrypted: Bool, host: String, port: Int, path: String)
}

pub fn valid_url(url: String) -> Bool {
  address(url).host != ""
}

/// Only an address that the gateway reads as it stands, or an empty host. The
/// gateway fills in `$NAME` from its environment, drops a query and takes
/// another port for a wrong one, and one bad address can stop the calls to all
/// servers. It reads `unix` as a socket. To a number in place of a name it sends
/// the `Host` header that the client chose. A password has its own place.
pub fn address(url: String) -> Address {
  let nowhere = Address(encrypted: False, host: "", port: 0, path: "/")
  case uri.parse(url) {
    Ok(uri.Uri(
      scheme: Some(scheme),
      userinfo: None,
      host: Some(host),
      port:,
      path:,
      query: None,
      fragment: None,
    )) -> {
      let path = case path {
        "" -> "/"
        _ -> path
      }
      let encrypted = scheme == "https"
      let port = case port, encrypted {
        Some(port), _ -> port
        None, True -> 443
        None, False -> 80
      }
      let valid =
        { encrypted || scheme == "http" }
        && made_of(host, host_characters, host_limit)
        && host != "unix"
        && !made_of(host, "0123456789.", host_limit)
        && made_of(path, path_characters, path_limit)
        && port > 0
        && port <= 65_535
      case valid {
        True -> Address(encrypted:, host:, port:, path:)
        False -> nowhere
      }
    }
    _ -> nowhere
  }
}

pub fn protocol_text(protocol: Protocol) -> String {
  case protocol {
    Stateless -> "2026-07-28"
    WithSession -> "2025-11-25"
  }
}

fn describe(error: json.DecodeError) -> String {
  case error {
    json.UnableToDecode([decode.DecodeError(expected:, found:, path:), ..]) ->
      string.join(path, ".") <> ": expected " <> expected <> ", found " <> found
    _ -> "not JSON"
  }
}

fn server_decoder() -> Decoder(Server) {
  use url <- decode.field("url", decode.string)
  use protocol <- decode.field(
    "protocol",
    one_of("2026-07-28 or 2025-11-25", #("2026-07-28", Stateless), #(
      "2025-11-25",
      WithSession,
    )),
  )
  use description <- decode.field("description", decode.string)
  use tools <- decode.field("tools", decode.list(tool_decoder()))
  decode.success(Server(url:, protocol:, description:, tools:))
}

fn tool_decoder() -> Decoder(Tool) {
  use name <- decode.field("name", decode.string)
  use description <- decode.field("description", decode.string)
  use input_schema <- decode.field(
    "input_schema",
    decode.dict(decode.string, value_decoder()),
  )
  use output <- decode.field("output_schema", mcp_calls.output_schema_decoder())
  use mode <- decode.field(
    "mode",
    one_of("allow or ask", #("allow", Allow), #("ask", Ask)),
  )
  use opens <- decode.optional_field(
    "opens",
    None,
    decode.map(decode.string, Some),
  )
  use turn_limit <- decode.optional_field(
    "turn_limit",
    None,
    decode.map(decode.int, Some),
  )
  let input_schema = json.object(dict.to_list(input_schema)) |> json.to_string
  decode.success(Tool(
    name:,
    description:,
    input_schema:,
    output:,
    mode:,
    opens:,
    turn_limit:,
  ))
}

fn one_of(
  expected: String,
  first: #(String, a),
  second: #(String, a),
) -> Decoder(a) {
  use text <- decode.then(decode.string)
  case text == first.0, text == second.0 {
    True, _ -> decode.success(first.1)
    _, True -> decode.success(second.1)
    _, _ -> decode.failure(first.1, expected)
  }
}

/// Any JSON, unchanged but for the order of keys.
fn value_decoder() -> Decoder(Json) {
  use <- decode.recursive
  decode.one_of(decode.map(decode.string, json.string), [
    decode.map(decode.int, json.int),
    decode.map(decode.float, json.float),
    decode.map(decode.bool, json.bool),
    decode.map(decode.list(value_decoder()), json.preprocessed_array),
    decode.map(decode.dict(decode.string, value_decoder()), fn(fields) {
      json.object(dict.to_list(fields))
    }),
    decode.map(decode.optional(decode.string), json.nullable(_, json.string)),
  ])
}

/// How the model names a tool: `server/tool`.
pub fn reference(server: String, tool: String) -> String {
  server <> "/" <> tool
}

pub fn read_reference(reference: String) -> Result(#(String, String), Nil) {
  string.split_once(reference, "/")
}
