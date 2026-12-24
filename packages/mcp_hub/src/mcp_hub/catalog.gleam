//// What a published version of an MCP server says: where it is and which of its
//// tools we offer. A tool that is not in the text does not exist for anybody.
//// Pure.

import gleam/bit_array
import gleam/bool
import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/uri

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

pub type Tool {
  Tool(
    name: String,
    description: String,
    /// JSON.
    input_schema: String,
    mode: Mode,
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

/// Of the names that MCP allows.
const tool_name_limit = 128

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
            _, _ -> Ok([tool.name, ..before])
          }
      }
    }),
  )
  server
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
/// servers. It reads `unix` as a socket. A password has its own place.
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
  use mode <- decode.field(
    "mode",
    one_of("allow or ask", #("allow", Allow), #("ask", Ask)),
  )
  let input_schema = json.object(dict.to_list(input_schema)) |> json.to_string
  decode.success(Tool(name:, description:, input_schema:, mode:))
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

/// How well a tool answers each word, 0 for not at all. A word in the name of
/// the tool counts most, and the word itself twice as much as one like it.
pub fn scores(
  words: List(String),
  server: Entry,
  about: Server,
  tool: Tool,
) -> List(Int) {
  let texts = [
    #(6, split(tool.name)),
    #(2, split(tool.description)),
    #(1, split(server.name <> " " <> about.description)),
  ]
  use asked <- list.map(words)
  use best, #(value, text) <- list.fold(texts, 0)
  let score = case list.contains(text, asked) {
    True -> 2 * value
    False ->
      case list.any(text, is_like(_, asked)) {
        True -> value
        False -> 0
      }
  }
  int.max(best, score)
}

/// The first words of a question.
pub fn words(text: String) -> List(String) {
  string.slice(text, 0, question_limit)
  |> split
  |> list.unique
  |> list.take(words_limit)
}

const question_limit = 1000

const words_limit = 12

/// Languages change the end of a word, the more letters the longer it is.
fn is_like(word: String, asked: String) -> Bool {
  let begins = fn(cut) { string.starts_with(word, string.drop_end(asked, cut)) }
  case string.length(asked) {
    length if length > 5 -> begins(2)
    5 -> begins(1)
    4 -> begins(0) || word <> "s" == asked
    _ -> word == asked <> "s"
  }
}

fn split(text: String) -> List(String) {
  string.to_utf_codepoints(text)
  |> list.map(string.utf_codepoint_to_int)
  |> spaced(Other, [])
  |> list.reverse
  |> list.filter_map(string.utf_codepoint)
  |> string.from_utf_codepoints
  |> string.lowercase
  |> string.replace("ё", "е")
  |> string.split(" ")
  |> list.filter(fn(word) { word != "" && !list.contains(small_words, word) })
}

/// What stands before a letter.
type Before {
  /// A small letter or a digit.
  Small
  /// So many capital letters in a row.
  Capitals(Int)
  Other
}

/// Puts a space in the place of a mark and between the words of a name:
/// `findCustomer` and `PRStatus` have two. The result is in reverse.
fn spaced(codes: List(Int), before: Before, seen: List(Int)) -> List(Int) {
  case codes {
    [] -> seen
    [code, ..rest] -> {
      let this = kind(code)
      let starts = case this, before, list.first(rest) |> result.map(kind) {
        Capitals(_), Small, _ -> True
        Capitals(_), Capitals(count), Ok(Small) -> count > 1
        _, _, _ -> False
      }
      let seen = case is_letter(code), starts {
        False, _ -> [32, ..seen]
        True, True -> [code, 32, ..seen]
        True, False -> [code, ..seen]
      }
      let before = case this, before {
        Capitals(_), Capitals(count) -> Capitals(count + 1)
        _, _ -> this
      }
      spaced(rest, before, seen)
    }
  }
}

fn kind(code: Int) -> Before {
  case is_digit(code) || code >= 97 && code <= 122, code >= 65 && code <= 90 {
    True, _ -> Small
    _, True -> Capitals(1)
    _, _ -> Other
  }
}

/// They stand in any text and say nothing about a tool.
const small_words = [
  "a", "an", "the", "and", "or", "of", "to", "in", "on", "at", "by", "for",
  "from", "with", "is", "it", "this", "that", "me", "my", "all", "и", "или", "в",
  "во", "на", "с", "со", "по", "для", "из", "от", "до", "о", "об", "к", "за",
  "не", "это", "мне", "мой", "все",
]

fn is_digit(code: Int) -> Bool {
  code >= 48 && code <= 57
}

/// Digits and letters of any language. What is left out are spaces and marks:
/// ASCII, Latin-1, general punctuation up to the arrows and boxes, and those of
/// East Asia, also in full width.
fn is_letter(code: Int) -> Bool {
  is_digit(code)
  || { code >= 65 && code <= 90 }
  || { code >= 97 && code <= 122 }
  || { code >= 0xC0 && code < 0x2000 && code != 0xD7 && code != 0xF7 }
  || { code >= 0x2C00 && code < 0x3000 }
  || { code > 0x303F && code < 0xFF00 }
  || { code > 0xFF65 }
}
