//// Slice: asks a server for its tools, for whoever is about to offer them. It
//// calls none of them. The newer revision of MCP is tried first.

import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mcp_calls/envelope
import mcp_calls/ports.{type Ask}
import mcp_calls/read_server/offer.{type Offer}

const newer = "2026-07-28"

const older = "2025-11-25"

/// A server that always says that there is more must not keep us for ever.
const pages_limit = 50

type Page {
  Page(
    offers: List(Offer),
    next: Option(String),
    /// Results of the newer revision say what kind they are.
    is_newer: Bool,
  )
}

/// Why one revision gave no list of tools.
pub type Problem {
  NoAnswer(ports.AskFailure)
  /// The server wants a key, or another one.
  KeyRefused(status: Int)
  EndlessList
  /// Perhaps the server speaks the other revision.
  NotMcp(method: String, status: Int, error: json.DecodeError)
}

/// Why there is no list of tools.
pub type Refusal {
  /// Another revision would not help, or it was the only one to try.
  Closed(Problem)
  /// Neither revision gave a list.
  NeitherRevision(newer: Problem, older: Problem)
}

/// Whether the server turned away whoever asked, in either revision that was
/// tried last.
pub fn wants_a_key(refusal: Refusal) -> Bool {
  let turned_away = fn(problem) {
    case problem {
      KeyRefused(..) -> True
      NoAnswer(_) | EndlessList | NotMcp(..) -> False
    }
  }
  case refusal {
    Closed(problem) -> turned_away(problem)
    NeitherRevision(older:, ..) -> turned_away(older)
  }
}

/// What to tell the person who asked for the tools.
pub fn refusal_to_string(refusal: Refusal) -> String {
  case refusal {
    Closed(problem) -> problem_to_string(problem)
    NeitherRevision(newer: first, older: second) ->
      "as "
      <> newer
      <> ": "
      <> problem_to_string(first)
      <> "; as "
      <> older
      <> ": "
      <> problem_to_string(second)
  }
}

fn problem_to_string(problem: Problem) -> String {
  case problem {
    NoAnswer(ports.AnswerNotText) -> "the answer is not a text"
    NoAnswer(ports.TimedOut) -> "the server did not answer in time"
    NoAnswer(ports.CertificateRefused) ->
      "the certificate of the server is not valid"
    NoAnswer(ports.Unreachable) -> "no connection to the server"
    NoAnswer(ports.NotHttp) -> "the server did not answer with HTTP"
    KeyRefused(status:) ->
      "the server wants a key, or another one: status " <> int.to_string(status)
    EndlessList -> "the list of tools has no end"
    NotMcp(method:, status:, error: _) ->
      "the answer to "
      <> method
      <> " is not what MCP asks for: status "
      <> int.to_string(status)
  }
}

/// The revision to call the server with and its tools.
pub fn handle(ask: Ask) -> Result(#(String, List(Offer)), Refusal) {
  let with_session = fn() {
    with_session(ask) |> result.map(fn(offers) { #(older, offers) })
  }
  case pages(ask, version_header(newer), meta(), None, [], pages_limit) {
    // Kumonren repeats no argument in a header, and a server that wants one in the
    // newer revision refuses the call without it.
    Ok(#(True, offers)) ->
      case list.any(offers, offer.wants_headers) {
        False -> Ok(#(newer, offers))
        True -> with_session() |> result.map_error(Closed)
      }
    // An older server may answer too, as if it had been greeted.
    Ok(#(False, _)) -> with_session() |> result.map_error(Closed)
    Error(NotMcp(..) as first) ->
      with_session()
      |> result.map_error(fn(second) {
        NeitherRevision(newer: first, older: second)
      })
    Error(NoAnswer(_) as problem)
    | Error(KeyRefused(..) as problem)
    | Error(EndlessList as problem) -> Error(Closed(problem))
  }
}

fn version_header(version: String) -> List(#(String, String)) {
  [#("mcp-protocol-version", version)]
}

/// Every request says what `initialize` said before.
fn meta() -> List(#(String, Json)) {
  let field = fn(name) { "io.modelcontextprotocol/" <> name }
  [
    #(
      "_meta",
      json.object([
        #(field("protocolVersion"), json.string(newer)),
        #(field("clientCapabilities"), json.object([])),
        #(field("clientInfo"), client()),
      ]),
    ),
  ]
}

fn client() -> Json {
  json.object([
    #("name", json.string("kumonren")),
    #("version", json.string("1")),
  ])
}

fn with_session(ask: Ask) -> Result(List(Offer), Problem) {
  let params = [
    #("protocolVersion", json.string(older)),
    #("capabilities", json.object([])),
    #("clientInfo", client()),
  ]
  let version = decode.at(["result", "protocolVersion"], decode.string)
  use #(headers, version) <- result.try(request(
    ask,
    [],
    "initialize",
    params,
    version,
  ))
  let session = case list.key_find(headers, "mcp-session-id") {
    Ok(id) -> [#("mcp-session-id", id)]
    Error(Nil) -> []
  }
  let headers = list.append(session, version_header(version))
  let greeted =
    json.object([
      #("jsonrpc", json.string("2.0")),
      #("method", json.string("notifications/initialized")),
    ])
  // A notification has no answer that says anything.
  use _ <- result.try(
    ask(headers, json.to_string(greeted)) |> result.map_error(NoAnswer),
  )
  pages(ask, headers, [], None, [], pages_limit)
  |> result.map(fn(found) { found.1 })
}

/// Whether the answers are of the newer revision, and all tools.
fn pages(
  ask: Ask,
  headers: List(#(String, String)),
  params: List(#(String, Json)),
  cursor: Option(String),
  found: List(Offer),
  left: Int,
) -> Result(#(Bool, List(Offer)), Problem) {
  use <- bool.guard(left == 0, Error(EndlessList))
  let more = case cursor {
    Some(cursor) -> [#("cursor", json.string(cursor)), ..params]
    None -> params
  }
  use #(_, page) <- result.try(request(
    ask,
    headers,
    "tools/list",
    more,
    page_decoder(),
  ))
  let found = list.append(found, page.offers)
  case page.next {
    // Some servers end the list with an empty text.
    None | Some("") -> Ok(#(page.is_newer, found))
    Some(_) -> pages(ask, headers, params, page.next, found, left - 1)
  }
}

fn page_decoder() -> Decoder(Page) {
  decode.at(["result"], {
    use offers <- decode.field("tools", decode.list(offer.decoder()))
    use next <- decode.optional_field("nextCursor", None, text())
    use kind <- decode.optional_field("resultType", None, text())
    decode.success(Page(offers:, next:, is_newer: kind != None))
  })
}

fn text() -> Decoder(Option(String)) {
  decode.optional(decode.string)
}

/// The headers of the answer and what it says.
fn request(
  ask: Ask,
  headers: List(#(String, String)),
  method: String,
  params: List(#(String, Json)),
  decoder: Decoder(a),
) -> Result(#(List(#(String, String)), a), Problem) {
  let body =
    json.object([
      #("jsonrpc", json.string("2.0")),
      #("id", json.int(1)),
      #("method", json.string(method)),
      #("params", json.object(params)),
    ])
    |> json.to_string
  case ask([#("mcp-method", method), ..headers], body) {
    Error(failure) -> Error(NoAnswer(failure))
    Ok(#(status, _, _)) if status == 401 || status == 403 ->
      Error(KeyRefused(status:))
    Ok(#(status, headers, text)) ->
      envelope.read(text, decoder)
      |> result.map(fn(value) { #(headers, value) })
      |> result.map_error(NotMcp(method:, status:, error: _))
  }
}

/// Whether a header has only visible ASCII: a line break would add a header.
pub fn visible(header: #(String, String)) -> Bool {
  string.to_utf_codepoints(header.1)
  |> list.map(string.utf_codepoint_to_int)
  |> list.all(fn(code) { code >= 32 && code < 127 })
}

/// Such an address becomes a part of the text that offers the tools.
pub fn may_hold_key(url: String) -> Bool {
  string.contains(url, "?") || string.contains(url, "@")
}
