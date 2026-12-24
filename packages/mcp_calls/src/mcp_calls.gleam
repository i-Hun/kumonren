//// Public entry of the mcp_calls module. Other packages import only this file.
////
//// A call of a tool goes to agentgateway, which asks the hub before it sends
//// anything (ADR-0006). This module never decides; `mcp_hub` does. Only
//// `read_server` asks a server itself, for its tools and before anybody uses it.

import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/string
import mcp_calls/arguments
import mcp_calls/call_tool/gateway
import mcp_calls/call_tool/handler as call_tool
import mcp_calls/call_tool/reply
import mcp_calls/keep_call/handler as keep_call
import mcp_calls/keep_call/postgres
import mcp_calls/keep_plan/handler as keep_plan
import mcp_calls/keep_plan/postgres as steps
import mcp_calls/open_address/handler as open_address
import mcp_calls/output_schema
import mcp_calls/plan
import mcp_calls/ports
import mcp_calls/read_server/handler as read_server
import mcp_calls/read_server/http
import mcp_calls/read_server/offer
import pog

pub type Gateway =
  ports.Gateway

/// The gateway at this address. A call ends after `timeout_ms`, with nobody
/// knowing what became of it.
pub fn gateway(url url: String, timeout_ms timeout_ms: Int) -> Gateway {
  gateway.http(url, timeout_ms)
}

pub type Outcome {
  /// What the model may see of the answer, as text.
  Answered(text: String)
  /// The hub told the gateway not to send this one, or the server pretends that.
  /// The record of the call says which.
  Refused(code: String)
  /// The gateway reports an error. The server may have done the work.
  Failed
  NoAnswer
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

/// The `tool` that a model wants to call and the `arguments`, an object, as the
/// text that a person sees and a yes is for.
pub fn read_call(text: String) -> Result(#(String, String), Nil) {
  arguments.read_call(text)
}

/// A line of a list of calls. In a plan it may take values from the answers of
/// earlier lines and say what its own answer must hold.
pub type Line =
  plan.Line

/// Reads a list of calls, one on each line that is not blank, each as `read_call`
/// does. The error says which line is wrong.
pub fn read_lines(text: String) -> Result(List(Line), String) {
  plan.read(text)
}

/// Whether the lines depend on each other. Then they go one at a time.
pub fn is_plan(lines: List(Line)) -> Bool {
  plan.is_plan(lines)
}

/// Says why a plan cannot be made. `asks` tells which tools ask a person, and
/// `minutes` how long a yes lasts.
pub fn check_plan(
  lines: List(Line),
  asks asks: fn(String) -> Bool,
  minutes minutes: Int,
) -> Result(Nil, String) {
  plan.check(lines, asks, minutes)
}

/// What a person reads of a line: the call, where its values come from and what
/// it expects.
pub fn show_line(line: Line) -> String {
  plan.show(line)
}

pub fn keep_plan(
  db: pog.Connection,
  turn_id turn_id: String,
  list_id list_id: String,
  lines lines: List(Line),
) -> Result(Nil, Refusal) {
  keep_plan.keep(steps.steps(db), turn_id, list_id, lines)
  |> result.map_error(refusal)
}

/// What may be done now with a line, whose `text` is the one of the file.
pub type NextLine {
  /// It belongs to no plan.
  Free
  /// It may go with these arguments. One that waits has a `look`: how often it went.
  Go(arguments: String, look: Option(Int))
  /// It waits, and its next look comes later.
  Later
  /// It may not go any more.
  Stopped(why: String)
}

pub fn next_line(
  db: pog.Connection,
  turn_id turn_id: String,
  list_id list_id: String,
  number number: Int,
  text text: String,
) -> Result(NextLine, Refusal) {
  keep_plan.Place(turn_id:, list_id:, number:)
  |> keep_plan.next(steps.steps(db), _, text)
  |> result.map(fn(next) {
    case next {
      keep_plan.Free -> Free
      keep_plan.Go(arguments:, look:) -> Go(arguments:, look:)
      keep_plan.Later -> Later
      keep_plan.Stopped(why:) -> Stopped(why:)
    }
  })
  |> result.map_error(refusal)
}

/// What became of a line whose call was made.
pub type EndOfLine {
  /// The next one may go.
  Done
  /// It has to look again, later.
  Again
  /// The answer is not what it expects, and no later line may go.
  NotAsExpected(why: String)
}

/// Ends a line with the answer of its tool, or one `look` of a line that waits.
/// For such a line it may also be an error: there was no answer.
pub fn finish_line(
  db: pog.Connection,
  turn_id turn_id: String,
  list_id list_id: String,
  number number: Int,
  text text: String,
  look look: Option(Int),
  answer answer: Result(String, Nil),
) -> Result(EndOfLine, Refusal) {
  keep_plan.Place(turn_id:, list_id:, number:)
  |> keep_plan.finish(steps.steps(db), _, text, look, answer)
  |> result.map(fn(end) {
    case end {
      keep_plan.Done -> Done
      keep_plan.Again -> Again
      keep_plan.Failed(why:) -> NotAsExpected(why:)
    }
  })
  |> result.map_error(refusal)
}

/// When a plan of the turn looks again, in RFC 3339.
pub fn next_look(
  db: pog.Connection,
  turn_id: String,
) -> Result(Option(String), Refusal) {
  steps.next_look(db, turn_id) |> result.map_error(refusal)
}

/// The id of a call that `call_tool` made and its arguments, as `read_call`
/// writes them, from what the gateway is about to send.
pub fn read_params(params: String) -> Result(#(String, String), Nil) {
  arguments.read_params(params)
}

/// Sends one call through the gateway, once. `token` is that of the turn.
/// `arguments` come from `read_call`, `protocol` and `output` from the catalog.
/// `key` is a header for the gateway, if it wants the key of the server already.
/// `whole` says that the answer goes to a program: it may be longer than what the
/// model gets, and comes as `{"answer": ...}` or `{"error": ...}`.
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
  whole whole: Bool,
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
    whole:,
  )
  |> call_tool.handle(gateway, _)
  |> result.map(fn(reply) {
    case reply {
      reply.Answered(text:) -> Answered(text:)
      reply.Refused(code:) -> Refused(code:)
      reply.Failed -> Failed
    }
  })
  |> result.unwrap(NoAnswer)
}

/// Asks a server for its tools and writes the text that would offer them, which
/// a person reads and then publishes. A tool asks a person each time unless the
/// server says that it only reads, and alone when it says that it destroys. `key`
/// is the header with its key. The error says what is wrong.
pub fn read_server(
  url url: String,
  key key: List(#(String, String)),
) -> Result(String, String) {
  // The address becomes a part of the text.
  let has_secret = string.contains(url, "?") || string.contains(url, "@")
  use <- bool.guard(
    has_secret,
    Error("the address may hold a key: give it as a header"),
  )
  // A line break would add a header.
  let is_visible = fn(key: #(String, String)) {
    string.to_utf_codepoints(key.1)
    |> list.map(string.utf_codepoint_to_int)
    |> list.all(fn(code) { code >= 32 && code < 127 })
  }
  use <- bool.guard(
    !list.all(key, is_visible),
    Error("a key has visible ASCII characters"),
  )
  http.ask(url, key)
  |> read_server.handle
  |> result.map(fn(found) { offer.write(url, found.0, found.1) })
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

pub type Refusal {
  TryAgain
  Broken(detail: String)
}

pub fn find_call(
  db: pog.Connection,
  turn_id turn_id: String,
  call_id call_id: String,
  tool tool: String,
  arguments arguments: String,
) -> Result(Earlier, Refusal) {
  keep_call.Command(turn_id:, call_id:, tool:, arguments:)
  |> keep_call.find(postgres.records(db), _)
  |> earlier
}

/// Whether a tool of `server` may open this address without asking a person: only
/// one that is in `written`, the words of people in the conversation, or that a tool
/// of the same server showed in the session.
pub fn may_open(
  db: pog.Connection,
  session_id session_id: String,
  server server: String,
  address address: String,
  written written: List(String),
) -> Result(Bool, Refusal) {
  open_address.Command(session_id:, server:, address:, written:)
  |> open_address.handle(postgres.records(db), _)
  |> result.map_error(refusal)
}

/// Writes down a call before it is sent. Only `New` permits it. `tool` is
/// `server/tool`, `address` the one that the call opens and `limit` how many calls
/// of this tool the turn may make.
pub fn start_call(
  db: pog.Connection,
  turn_id turn_id: String,
  call_id call_id: String,
  tool tool: String,
  arguments arguments: String,
  session_id session_id: String,
  address address: Option(String),
  limit limit: Option(Int),
) -> Result(Earlier, Refusal) {
  keep_call.Command(turn_id:, call_id:, tool:, arguments:)
  |> keep_call.start(postgres.records(db), _, session_id:, address:, limit:)
  |> earlier
}

/// Keeps what a server answered to a call that a person allowed: `may_open` counts
/// it as shown. The record of the call itself is not here.
pub fn keep_answer(
  db: pog.Connection,
  turn_id turn_id: String,
  call_id call_id: String,
  tool tool: String,
  arguments arguments: String,
  session_id session_id: String,
  address address: Option(String),
  result result: String,
) -> Result(Nil, Refusal) {
  keep_call.Command(turn_id:, call_id:, tool:, arguments:)
  |> keep_call.keep_answer(
    postgres.records(db),
    _,
    session_id:,
    address:,
    result:,
  )
  |> result.map_error(refusal)
}

fn earlier(
  result: Result(keep_call.Earlier, ports.StoreError),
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

/// Whether the gateway may send this call: once, when `start_call` wrote it down
/// and nobody closed it.
pub fn allow_call(
  db: pog.Connection,
  turn_id turn_id: String,
  call_id call_id: String,
  tool tool: String,
  arguments arguments: String,
) -> Result(Bool, Refusal) {
  keep_call.Command(turn_id:, call_id:, tool:, arguments:)
  |> keep_call.allow(postgres.records(db), _)
  |> result.map_error(refusal)
}

/// Ends a call that was not sent, so that nothing can send it later. `False` when
/// the hub had let it through.
pub fn close_call(
  db: pog.Connection,
  turn_id turn_id: String,
  call_id call_id: String,
  result result: String,
) -> Result(Bool, Refusal) {
  postgres.records(db).close(turn_id, call_id, result)
  |> result.map_error(refusal)
}

/// What the call gave back, for an engine that asks again.
pub fn finish_call(
  db: pog.Connection,
  turn_id turn_id: String,
  call_id call_id: String,
  result result: String,
) -> Result(Nil, Refusal) {
  postgres.records(db).store_result(turn_id, call_id, result)
  |> result.map_error(refusal)
}

fn refusal(error: ports.StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Broken(detail:)
  }
}
