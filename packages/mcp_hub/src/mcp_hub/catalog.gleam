//// What a published version of an MCP server says: where it is and which of its
//// tools we offer. A tool that is not in the text does not exist for anybody.
//// Pure.

import gleam/bit_array
import gleam/bool
import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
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

/// What a call of the tool needs.
pub type Mode {
  Allow
  /// A person is asked about each call.
  Ask
}

/// Whether people may use a server.
pub type Switch {
  On
  Off
}

/// What of an answer the model may see.
pub type Output =
  mcp_calls.OutputSchema

/// One tool as the published text describes it.
pub type Tool {
  Tool(
    name: String,
    description: String,
    /// JSON.
    input_schema: String,
    /// What of an answer the model may see.
    output: Output,
    mode: Mode,
  )
}

/// A text that `read` accepted.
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

/// Up to 63 lower-case letters, digits and inner hyphens.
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

/// What is wrong with the text of a version.
pub type ServerProblem {
  TextTooLong
  NotDecoded(error: json.DecodeError)
  NotPlainAddress(url: String)
  NoDescription
  NoTools
  BadTool(name: String, problem: ToolProblem)
}

/// What is wrong with one tool of the text.
pub type ToolProblem {
  NameNotAllowed
  NameTwice
  NoToolDescription
}

/// For whoever publishes the text.
pub fn problem_to_string(problem: ServerProblem) -> String {
  case problem {
    TextTooLong -> "the text is longer than 500 KB"
    NotDecoded(error:) -> describe(error)
    NotPlainAddress(_) -> "url is not a plain HTTP address"
    NoDescription -> "description is empty"
    NoTools -> "there are no tools"
    BadTool(name:, problem:) ->
      "tool " <> name <> ": " <> tool_problem_to_string(problem)
  }
}

fn tool_problem_to_string(problem: ToolProblem) -> String {
  case problem {
    NameNotAllowed -> "its name is not allowed"
    NameTwice -> "it is there twice"
    NoToolDescription -> "description is empty"
  }
}

/// Reads the text of a version.
pub fn read(body: String) -> Result(Server, ServerProblem) {
  use <- bool.guard(
    bit_array.byte_size(<<body:utf8>>) > body_limit,
    Error(TextTooLong),
  )
  use server <- result.try(
    json.parse(body, server_decoder()) |> result.map_error(NotDecoded),
  )
  use <- bool.guard(!valid_url(server.url), Error(NotPlainAddress(server.url)))
  use <- bool.guard(server.description == "", Error(NoDescription))
  use <- bool.guard(server.tools == [], Error(NoTools))
  use _ <- result.map(
    list.try_fold(server.tools, [], fn(before, tool) {
      let bad = fn(problem) { Error(BadTool(name: tool.name, problem:)) }
      case made_of(tool.name, tool_name_characters, tool_name_limit) {
        False -> bad(NameNotAllowed)
        True ->
          case list.contains(before, tool.name), tool.description {
            True, _ -> bad(NameTwice)
            _, "" -> bad(NoToolDescription)
            _, _ -> Ok([tool.name, ..before])
          }
      }
    }),
  )
  server
}

/// The parts of a `url`. The path has a slash at least.
pub type Address {
  Address(transport: Transport, host: String, port: Int, path: String)
}

/// Whether the address of a server uses TLS.
pub type Transport {
  Plain
  Encrypted
}

/// Whether `address` can read it.
pub fn valid_url(url: String) -> Bool {
  address(url).host != ""
}

/// Only an address that the gateway reads as it stands, or an empty host. The
/// gateway fills in `$NAME` from its environment, drops a query and takes
/// another port for a wrong one, and one bad address can stop the calls to all
/// servers. It reads `unix` as a socket. To a number in place of a name it sends
/// the `Host` header that the client chose. A password has its own place.
pub fn address(url: String) -> Address {
  let nowhere = Address(transport: Plain, host: "", port: 0, path: "/")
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
      let transport = case scheme {
        "https" -> Encrypted
        _ -> Plain
      }
      let port =
        option.unwrap(port, case transport {
          Encrypted -> 443
          Plain -> 80
        })
      let valid =
        { transport == Encrypted || scheme == "http" }
        && made_of(host, host_characters, host_limit)
        && host != "unix"
        && !made_of(host, "0123456789.", host_limit)
        && made_of(path, path_characters, path_limit)
        && port > 0
        && port <= 65_535
      case valid {
        True -> Address(transport:, host:, port:, path:)
        False -> nowhere
      }
    }
    _ -> nowhere
  }
}

/// The date that names this revision of MCP.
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
  let input_schema = json.object(dict.to_list(input_schema)) |> json.to_string
  decode.success(Tool(name:, description:, input_schema:, output:, mode:))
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

/// No slash between a server and a tool.
pub type NotAReference {
  NotAReference(text: String)
}

/// The server and the tool. Whether they exist is not checked.
pub fn read_reference(
  reference: String,
) -> Result(#(String, String), NotAReference) {
  string.split_once(reference, "/")
  |> result.replace_error(NotAReference(reference))
}
