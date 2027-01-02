//// Reads the published text of an MCP server, which is JSON. What it says stands in
//// `catalog`. Pure.

import gleam/bit_array
import gleam/bool
import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import mcp_calls
import mcp_hub/catalog.{type KeyOwner, type Server, type SignIn, type Tool}

/// Half of what MCP allows: a question to a person names the server too, and no
/// identifier there is longer than 128.
const tool_name_limit = 64

const tool_name_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_."

/// Bytes of a text.
const body_limit = 500_000

/// What is wrong with the text of a version.
pub type ServerProblem {
  TextTooLong
  NotDecoded(error: json.DecodeError)
  NotPlainAddress(url: String)
  /// The client of a provider, for a server with personal keys.
  UnsafeSignIn
  NoDescription
  NoTools
  BadTool(name: String, problem: ToolProblem)
}

/// What is wrong with one tool of the text.
pub type ToolProblem {
  NameNotAllowed
  NameTwice
  NoToolDescription
  /// `opens` names something that its `input_schema` does not have.
  OpensNoArgument
  TurnLimitTooLow
}

/// For whoever publishes the text.
pub fn problem_to_string(problem: ServerProblem) -> String {
  case problem {
    TextTooLong -> "the text is longer than 500 KB"
    NotDecoded(error:) -> describe(error)
    NotPlainAddress(_) -> "url is not a plain HTTP address"
    UnsafeSignIn -> "key: an address without HTTPS or no client_id"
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
    OpensNoArgument -> "opens is not a property of its input_schema"
    TurnLimitTooLow -> "turn_limit is not above 0"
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
  use <- bool.guard(
    !catalog.valid_url(server.url),
    Error(NotPlainAddress(server.url)),
  )
  use _ <- result.try(check_sign_in(server.key))
  use <- bool.guard(server.description == "", Error(NoDescription))
  use <- bool.guard(server.tools == [], Error(NoTools))
  use _ <- result.map(
    list.try_fold(server.tools, [], fn(before, tool) {
      let bad = fn(problem) { Error(BadTool(name: tool.name, problem:)) }
      case catalog.made_of(tool.name, tool_name_characters, tool_name_limit) {
        False -> bad(NameNotAllowed)
        True ->
          case list.contains(before, tool.name), tool.description {
            True, _ -> bad(NameTwice)
            _, "" -> bad(NoToolDescription)
            _, _ ->
              case opens_an_argument(tool), tool.turn_limit {
                False, _ -> bad(OpensNoArgument)
                _, Some(limit) if limit < 1 -> bad(TurnLimitTooLow)
                _, _ -> Ok([tool.name, ..before])
              }
          }
      }
    }),
  )
  server
}

fn check_sign_in(key: KeyOwner) -> Result(Nil, ServerProblem) {
  case key {
    catalog.Shared -> Ok(Nil)
    catalog.Personal(sign_in) -> {
      // A code and a refresh token go there.
      let plain =
        catalog.address(sign_in.authorization_endpoint).transport
        == catalog.Encrypted
        && catalog.address(sign_in.token_endpoint).transport
        == catalog.Encrypted
        && sign_in.client_id != ""
      case plain {
        True -> Ok(Nil)
        False -> Error(UnsafeSignIn)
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
    one_of("2026-07-28 or 2025-11-25", catalog.Stateless, [
      #("2026-07-28", catalog.Stateless),
      #("2025-11-25", catalog.WithSession),
    ]),
  )
  use key <- decode.field("key", key_decoder())
  use description <- decode.field("description", decode.string)
  use tools <- decode.field("tools", decode.list(tool_decoder()))
  decode.success(catalog.Server(url:, protocol:, key:, description:, tools:))
}

fn key_decoder() -> Decoder(KeyOwner) {
  use word <- decode.then(
    decode.one_of(decode.map(decode.string, Some), [decode.success(None)]),
  )
  case word {
    Some("shared") -> decode.success(catalog.Shared)
    Some(_) ->
      decode.failure(catalog.Shared, "shared or the client of a provider")
    None -> decode.map(sign_in_decoder(), catalog.Personal)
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
  decode.success(catalog.SignIn(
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
  use show_error_text <- decode.optional_field(
    "show_error_text",
    False,
    decode.bool,
  )
  use mode <- decode.field(
    "mode",
    one_of("allow, ask or ask_alone", catalog.Ask, [
      #("allow", catalog.Allow),
      #("ask", catalog.Ask),
      #("ask_alone", catalog.AskAlone),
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
  decode.success(catalog.Tool(
    name:,
    description:,
    input_schema:,
    output:,
    show_error_text:,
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
