//// The gateway asks `mcp_hub` before dispatch. Only `read_server`
//// contacts a server directly to discover its tools.

import ffi
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option}
import gleam/result
import mcp_calls/arguments
import mcp_calls/call_tool/gateway
import mcp_calls/call_tool/handler as call_tool
import mcp_calls/call_tool/reply
import mcp_calls/erase/sql as erase_sql
import mcp_calls/keep_call/handler as keep_call
import mcp_calls/keep_call/postgres
import mcp_calls/open_address/handler as open_address
import mcp_calls/output_schema
import mcp_calls/ports
import mcp_calls/read_server/handler as read_server
import mcp_calls/read_server/http
import mcp_calls/read_server/offer
import mcp_calls/store_error.{type StoreError}
import pog
import storage

/// Sends headers and a body once: no retry, no redirect. The body of the reply, or
/// an error when none came.
pub type Gateway =
  fn(List(#(String, String)), String) -> Result(String, GatewayError)

/// No reply. After `NoReply` or `ReplyNotText` the call may have been sent.
pub type GatewayError {
  NoReply
  ReplyNotText
  /// The HTTP status 401, 403 or 429 in place of a reply: the server refused to
  /// do the work, or the gateway before it did.
  TurnedAway(status: Int)
  ProviderUnauthorized
}

/// The gateway at this address. A call ends after `timeout_ms`, with nobody
/// knowing what became of it.
pub fn gateway(url url: String, timeout_ms timeout_ms: Int) -> Gateway {
  let send = gateway.http(url, timeout_ms)
  fn(headers, body) {
    use error <- result.map_error(send(headers, body))
    case error {
      ports.NoReply -> NoReply
      ports.ReplyNotText -> ReplyNotText
      ports.TurnedAway(status) -> TurnedAway(status)
      ports.ProviderUnauthorized -> ProviderUnauthorized
    }
  }
}

fn gateway_to_port(gateway: Gateway) -> ports.Gateway {
  fn(headers, body) {
    use error <- result.map_error(gateway(headers, body))
    case error {
      NoReply -> ports.NoReply
      ReplyNotText -> ports.ReplyNotText
      TurnedAway(status) -> ports.TurnedAway(status)
      ProviderUnauthorized -> ports.ProviderUnauthorized
    }
  }
}

/// What became of a call. `Failed` and `NoAnswer` leave the work uncertain.
pub type Outcome {
  Answered(text: String)
  /// Only `stored` may be kept or used as evidence; `display` is for the fresh model reply.
  AnsweredWithDiagnostic(stored: String, display: String)
  /// Only the call record says whether the hub or the server refused it.
  Refused(code: String)
  Failed
  NoAnswer
  /// Refused with this HTTP status: the work was not done.
  Rejected(status: Int)
  /// `Rejected(401)` by the server itself: its key was not taken.
  ServerUnauthorized
}

/// Which fields of an answer the model may see.
pub type OutputSchema =
  output_schema.Schema

/// Reads the JSON schema of a result. `{"type": "string"}` lets every text of the
/// tool through, its errors too. Any other lets through only what it names of
/// `structuredContent`, or of a text that is JSON, inside of objects and arrays
/// too. A keyword that nobody would check, such as `pattern`, is refused.
pub fn output_schema_decoder() -> Decoder(OutputSchema) {
  output_schema.decoder()
}

/// The text has not the shape of a call, or a number that the gateway would change.
pub type UnreadableCall {
  UnreadableCall(error: json.DecodeError)
}

/// The `tool` that a model wants to call and the `arguments`, an object, as the
/// text that a person sees and a yes is for.
pub fn read_call(text: String) -> Result(#(String, String), UnreadableCall) {
  arguments.read_call(text) |> result.map_error(UnreadableCall)
}

/// The id of a call that `call_tool` made and its arguments, as `read_call`
/// writes them, from what the gateway is about to send.
pub fn read_params(
  params: String,
) -> Result(#(String, String), UnreadableCall) {
  arguments.read_params(params) |> result.map_error(UnreadableCall)
}

pub type Reader =
  ports.Reader

pub const for_model = ports.ForModel

pub const for_program = ports.ForProgram

/// Sends one call through the gateway, once. `token` is that of the turn.
/// `arguments` come from `read_call`. The catalog sets `protocol`, `output` and `show_error_text`.
/// `key` is a server key header for the gateway, `meta` one more `_meta` field. Answers `for_program` are JSON and ignore `show_error_text`.
pub fn call_tool(
  gateway: Gateway,
  token token: String,
  call_id call_id: String,
  server server: String,
  tool tool: String,
  protocol protocol: String,
  key key: Option(#(String, String)),
  arguments arguments: String,
  output output: OutputSchema,
  reader reader: Reader,
  show_error_text show_error_text: Bool,
  meta meta: Option(#(String, String)),
) -> Outcome {
  call_tool.Command(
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
    meta:,
  )
  |> call_tool.handle(gateway_to_port(gateway), _)
  |> outcome
}

fn outcome(sent: Result(reply.Reply, call_tool.CallError)) -> Outcome {
  case sent {
    Ok(reply.Answered(text:)) -> Answered(text:)
    Ok(reply.AnsweredWithDiagnostic(stored:, display:)) ->
      AnsweredWithDiagnostic(stored:, display:)
    Ok(reply.Refused(code:)) -> Refused(code:)
    Ok(reply.Failed) -> Failed
    Error(call_tool.NotAnswered(ports.TurnedAway(status))) -> Rejected(status)
    Error(call_tool.NotAnswered(ports.ProviderUnauthorized)) ->
      ServerUnauthorized
    Error(call_tool.NotAnswered(ports.NoReply))
    | Error(call_tool.NotAnswered(ports.ReplyNotText))
    | Error(call_tool.ArgumentsNotRead(_))
    | Error(call_tool.ReplyNotRead(_)) -> NoAnswer
  }
}

/// Why there is no text that offers the tools of a server.
pub type ServerNotRead {
  AddressMayHoldKey
  /// The key has something else than visible ASCII characters.
  KeyNotVisible
  ServerFailed(read_server.Refusal)
}

/// What to tell the person who wants to offer the tools.
pub fn server_not_read_to_string(problem: ServerNotRead) -> String {
  case problem {
    AddressMayHoldKey -> "the address may hold a key: give it as a header"
    KeyNotVisible -> "a key has visible ASCII characters"
    ServerFailed(refusal) -> read_server.refusal_to_string(refusal)
  }
}

/// Whether the server turned away whoever asked: it wants a key, or another one.
pub fn wants_a_key(problem: ServerNotRead) -> Bool {
  case problem {
    ServerFailed(refusal) -> read_server.wants_a_key(refusal)
    AddressMayHoldKey | KeyNotVisible -> False
  }
}

/// Asks a server for its tools and writes the text that offers them, for a person to
/// publish. A tool asks each time unless the server says that it only reads, and
/// alone when it says that it destroys or, giving no hint, names it so. `key` is the header with its key. With
/// `sign_in`, the client of its provider, each person gives their own key.
pub fn read_server(
  url url: String,
  key key: List(#(String, String)),
  sign_in sign_in: Option(Json),
  authorities authorities: ffi.Authorities,
) -> Result(String, ServerNotRead) {
  use <- bool.guard(read_server.may_hold_key(url), Error(AddressMayHoldKey))
  use <- bool.guard(!list.all(key, read_server.visible), Error(KeyNotVisible))
  http.ask(url, key, authorities)
  |> read_server.handle
  |> result.map(fn(found) { offer.write(url, found.0, sign_in, found.1) })
  |> result.map_error(ServerFailed)
}

/// What the record says about a call that needs no yes.
pub type Earlier {
  New
  Finished(result: String)
  /// Started, and nobody knows what became of it.
  Unfinished
  /// The id belongs to a call of another tool or with other arguments.
  Reused
  /// The turn has made as many calls of this tool as it may.
  TooMany
}

/// Why the record of a call could not be read or written.
pub type Refusal {
  TryAgain
  Broken(detail: String)
}

/// Whether any call in the turn still lacks a receipt.
pub const unconfirmed = postgres.unconfirmed

/// Recovery only: `None` means no record; only `Some(True)` proves this
/// action finished. Reading its answer still requires the original binding.
pub const completion = postgres.completion

/// Reads the record and writes nothing, so `New` permits no call.
pub fn find_call(
  database: pog.Connection,
  turn_id turn_id: String,
  call_id call_id: String,
  tool tool: String,
  arguments arguments: String,
  plan plan: Option(String),
  route route: Option(String),
) -> Result(Earlier, Refusal) {
  keep_call.Command(turn_id:, call_id:, tool:, arguments:)
  |> keep_call.find(database, _, plan, route)
  |> earlier
}

/// Whether a tool of `server` may open this address without asking a person: only
/// one that is in `written`, the words of people in the conversation, or that a tool
/// of the same server showed in the session.
pub fn may_open(
  database: pog.Connection,
  session_id session_id: String,
  server server: String,
  address address: String,
  written written: List(String),
) -> Result(Bool, Refusal) {
  open_address.Command(session_id:, server:, address:, written:)
  |> open_address.handle(database, _)
  |> result.map_error(refusal)
}

/// Writes down a call before it is sent. Only `New` permits it. It opens `address`,
/// and the turn may make `limit` calls of this tool, a `server/tool`.
pub fn start_call(
  database: pog.Connection,
  turn_id turn_id: String,
  call_id call_id: String,
  tool tool: String,
  arguments arguments: String,
  session_id session_id: String,
  address address: Option(String),
  limit limit: Option(Int),
  place place: Option(String),
  plan plan: Option(String),
) -> Result(Earlier, Refusal) {
  let call = keep_call.Command(turn_id:, call_id:, tool:, arguments:)
  keep_call.start(database, call, session_id:, address:, limit:, place:, plan:)
  |> earlier
}

/// Keeps the answer to a call that a person allowed, for `may_open`.
pub fn keep_answer(
  database: pog.Connection,
  turn_id turn_id: String,
  call_id call_id: String,
  tool tool: String,
  arguments arguments: String,
  session_id session_id: String,
  address address: Option(String),
  result result: String,
) -> Result(Nil, Refusal) {
  let call = keep_call.Command(turn_id:, call_id:, tool:, arguments:)
  keep_call.keep_answer(database, call, session_id:, address:, result:)
  |> result.map_error(refusal)
}

fn earlier(
  result: Result(keep_call.Earlier, StoreError),
) -> Result(Earlier, Refusal) {
  result
  |> result.map(fn(earlier) {
    case earlier {
      keep_call.New -> New
      keep_call.Finished(result:) -> Finished(result:)
      keep_call.Unfinished -> Unfinished
      keep_call.Reused -> Reused
      keep_call.TooMany -> TooMany
    }
  })
  |> result.map_error(refusal)
}

/// Whether the gateway may send this call once.
pub type Passage {
  LetThrough
  HeldBack
}

/// Lets a call through once, when `start_call` wrote it and nobody closed it.
pub fn allow_call(
  database: pog.Connection,
  turn_id turn_id: String,
  call_id call_id: String,
  tool tool: String,
  arguments arguments: String,
  place place: String,
  plan plan: Option(String),
) -> Result(Passage, Refusal) {
  keep_call.Command(turn_id:, call_id:, tool:, arguments:)
  |> keep_call.allow(database, _, place, plan)
  |> result.map(fn(passage) {
    case passage {
      postgres.LetThrough -> LetThrough
      postgres.HeldBack -> HeldBack
    }
  })
  |> result.map_error(refusal)
}

/// Whether a call was closed without being sent.
pub type Closing {
  Closed
  /// The hub had let it through, so it may have been sent, or it has a result.
  NotClosed
}

/// Ends a call that was not sent, so that nothing can send it later.
pub fn close_call(
  database: pog.Connection,
  turn_id turn_id: String,
  call_id call_id: String,
  result result: String,
) -> Result(Closing, Refusal) {
  postgres.close(database, turn_id, call_id, result)
  |> result.map(fn(closing) {
    case closing {
      postgres.Closed -> Closed
      postgres.NotClosed -> NotClosed
    }
  })
  |> result.map_error(refusal)
}

/// What the call gave back, for an engine that asks again.
pub fn finish_call(
  database: pog.Connection,
  turn_id turn_id: String,
  call_id call_id: String,
  result result: String,
) -> Result(Nil, Refusal) {
  postgres.store_result(database, turn_id, call_id, result)
  |> result.map_error(refusal)
}

fn refusal(error: StoreError) -> Refusal {
  case error {
    store_error.StoreUnavailable -> TryAgain
    store_error.StoreDefect(detail:) -> Broken(detail:)
  }
}

/// Deletes what is kept of the calls of these turns.
pub fn erase(
  transaction: pog.Connection,
  turn_ids: List(String),
) -> Result(Nil, storage.Failure) {
  erase_sql.erase_calls(transaction, turn_ids)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}
