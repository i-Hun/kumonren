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
  /// A person is asked about each call, or once about a list.
  Ask
  /// For what cannot be taken back: a list holds nothing beside this tool.
  AskAlone
}

pub fn asks(tool: Tool) -> Bool {
  case tool.mode {
    Allow -> False
    Ask | AskAlone -> True
  }
}

/// Whose key a server gets.
pub type KeyOwner {
  /// One for everybody, when there is one.
  Shared
  /// That of the person who asked, and never another one.
  Personal(SignIn)
}

/// The OAuth client that whoever runs the installation has made at the provider. It
/// has no secret. The names are those of RFC 8414 and RFC 6749.
pub type SignIn {
  SignIn(
    authorization_endpoint: String,
    token_endpoint: String,
    client_id: String,
    /// Empty to ask for none.
    scope: String,
    /// The hub connects people right after they sign in to it. The text leaves it
    /// out for yes.
    at_sign_in: Bool,
  )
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
    key: KeyOwner,
    description: String,
    tools: List(Tool),
  )
}

/// Where the calls of a server go and whose key goes with them. A gateway that
/// still knows another place gets no key and no yes.
pub fn place(url: String, key: KeyOwner) -> String {
  case key {
    Shared -> url
    Personal(_) -> "personal:" <> url
  }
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
  use _ <- result.try(check_sign_in(server.key))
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

fn check_sign_in(key: KeyOwner) -> Result(Nil, String) {
  case key {
    Shared -> Ok(Nil)
    Personal(sign_in) -> {
      // A code and a refresh token go there.
      let plain =
        address(sign_in.authorization_endpoint).encrypted
        && address(sign_in.token_endpoint).encrypted
        && sign_in.client_id != ""
      case plain {
        True -> Ok(Nil)
        False -> Error("key: an address without HTTPS or no client_id")
      }
    }
  }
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
    one_of("2026-07-28 or 2025-11-25", Stateless, [
      #("2026-07-28", Stateless),
      #("2025-11-25", WithSession),
    ]),
  )
  use key <- decode.field("key", key_decoder())
  use description <- decode.field("description", decode.string)
  use tools <- decode.field("tools", decode.list(tool_decoder()))
  decode.success(Server(url:, protocol:, key:, description:, tools:))
}

fn key_decoder() -> Decoder(KeyOwner) {
  use word <- decode.then(
    decode.one_of(decode.map(decode.string, Some), [decode.success(None)]),
  )
  case word {
    Some("shared") -> decode.success(Shared)
    Some(_) -> decode.failure(Shared, "shared or the client of a provider")
    None -> decode.map(sign_in_decoder(), Personal)
  }
}

fn sign_in_decoder() -> Decoder(SignIn) {
  use authorization_endpoint <- decode.field(
    "authorization_endpoint",
    decode.string,
  )
  use token_endpoint <- decode.field("token_endpoint", decode.string)
  use client_id <- decode.field("client_id", decode.string)
  use scope <- decode.field("scope", decode.string)
  use at_sign_in <- decode.optional_field(
    "connect_at_sign_in",
    True,
    decode.bool,
  )
  decode.success(SignIn(
    authorization_endpoint:,
    token_endpoint:,
    client_id:,
    scope:,
    at_sign_in:,
  ))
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
    one_of("allow, ask or ask_alone", Ask, [
      #("allow", Allow),
      #("ask", Ask),
      #("ask_alone", AskAlone),
    ]),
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
  zero: a,
  choices: List(#(String, a)),
) -> Decoder(a) {
  use text <- decode.then(decode.string)
  case list.key_find(choices, text) {
    Ok(value) -> decode.success(value)
    Error(Nil) -> decode.failure(zero, expected)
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
