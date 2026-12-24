//// Slice: asks a server for its tools, for whoever is about to offer them. It
//// calls none of them. The newer revision of MCP is tried first.

import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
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

type Problem {
  /// No other request would help.
  Closed(String)
  /// Perhaps the server speaks the other revision.
  Strange(String)
}

/// The revision to call the server with and its tools, or what is wrong.
pub fn handle(ask: Ask) -> Result(#(String, List(Offer)), String) {
  let with_session = fn() {
    with_session(ask) |> result.map(fn(offers) { #(older, offers) })
  }
  case pages(ask, version_header(newer), meta(), None, [], pages_limit) {
    Ok(#(_, offers)) if offers != [] -> Ok(#(newer, offers))
    Error(Closed(problem)) -> Error(problem)
    // An older server may answer too, as if it had been greeted.
    Ok(_) -> with_session() |> result.map_error(told)
    Error(Strange(problem)) ->
      with_session()
      |> result.map_error(fn(second) {
        "as "
        <> newer
        <> ": "
        <> problem
        <> "; as "
        <> older
        <> ": "
        <> told(second)
      })
  }
}

fn told(problem: Problem) -> String {
  case problem {
    Closed(problem) | Strange(problem) -> problem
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
    #("name", json.string("kumoren")),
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
    ask(headers, json.to_string(greeted)) |> result.map_error(Closed),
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
  use <- bool.guard(left == 0, Error(Closed("the list of tools has no end")))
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
    Error(problem) -> Error(Closed(problem))
    Ok(#(status, _, _)) if status == 401 || status == 403 ->
      Error(Closed(
        "the server wants a key, or another one: status "
        <> int.to_string(status),
      ))
    Ok(#(status, headers, text)) ->
      envelope.read(text, decoder)
      |> result.map(fn(value) { #(headers, value) })
      |> result.replace_error(Strange(
        "the answer to "
        <> method
        <> " is not what MCP asks for: status "
        <> int.to_string(status),
      ))
  }
}
