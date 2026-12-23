//// The hub as the engine sees it: claim a turn, then call the routes of that
//// turn. Each request carries an idempotency key.

import agent_loop.{type PortError, type ToolCall}
import ffi
import gleam/bit_array
import gleam/dynamic/decode.{type Decoder}
import gleam/erlang/process
import gleam/int
import gleam/json.{type Json}
import gleam/option.{type Option}
import gleam/result

/// Longer than the longest model call that the hub allows.
const timeout_ms = 630_000

const shortest_renew_period_ms = 1000

/// A stop reaches the engine with the next renewal, and a person waits for it.
const longest_renew_period_ms = 5000

/// The first model try plus one each second of the model timeout.
const model_attempts = 631

/// Tries of `post` with the same key after an unknown outcome.
const report_attempts = 3

const report_pause_ms = 1000

pub type Call {
  Call(path: String, token: String, key: String, body: String, timeout_ms: Int)
}

/// Status and body of the reply. An error means that no reply came.
pub type Send =
  fn(Call) -> Result(#(Int, String), Nil)

pub type Turn {
  Turn(
    id: String,
    token: String,
    model: String,
    reports: List(String),
    /// How long the hub keeps the turn for an engine that is silent.
    claim_seconds: Int,
    question: String,
    /// The tools of the hub that this turn may use.
    tools: List(String),
    /// Only a turn of the personal agent has one.
    sandbox: Option(Sandbox),
  )
}

/// Where the launcher listens, without a trailing slash, and the one sandbox
/// that the key opens there.
pub type Sandbox {
  Sandbox(url: String, name: String, key: String)
}

pub type Claim {
  Claimed(Turn)
  NothingToClaim
  /// The lease may have committed even if the grant never arrived.
  Unknown
  ClaimRefused(code: String)
}

pub type Renewal {
  Renewed
  /// The hub refused: the turn belongs to another engine or has ended.
  Lost
  /// A person stopped the turn.
  Stopped
  /// No clear reply. The claim may still hold.
  RenewalUnknown
}

pub fn http(base_url: String) -> Send {
  fn(call: Call) {
    ffi.http_post(
      url: base_url <> call.path,
      headers: [
        #("authorization", "Bearer " <> call.token),
        #("idempotency-key", call.key),
        #("connection", "close"),
      ],
      content_type: "application/json",
      body: bit_array.from_string(call.body),
      timeout_ms: call.timeout_ms,
    )
    |> result.replace_error(Nil)
    |> result.try(fn(reply) {
      bit_array.to_string(reply.2)
      |> result.map(fn(text) { #(reply.0, text) })
    })
  }
}

pub fn claim(send: Send, engine_token: String, key: String) -> Claim {
  let call =
    Call("/internal/v1/turns/claim", engine_token, key, "{}", timeout_ms:)
  case send(call) {
    Ok(#(204, _)) -> NothingToClaim
    Ok(#(200, body)) ->
      case json.parse(body, turn_decoder()) {
        Ok(turn) -> Claimed(turn)
        Error(_) -> Unknown
      }
    // Only the hub's definite refusals retire a request. In particular,
    // signing the token can fail after the claim transaction commits.
    Ok(#(status, body)) if status == 401 || status == 409 || status == 422 ->
      ClaimRefused(code_of(status, body))
    Ok(_) | Error(Nil) -> Unknown
  }
}

fn turn_decoder() -> Decoder(Turn) {
  use id <- decode.field("turn_id", decode.string)
  use token <- decode.field("token", decode.string)
  use model <- decode.field("model", decode.string)
  use reports <- decode.field("reports", decode.list(decode.string))
  use claim_seconds <- decode.field("claim_seconds", decode.int)
  use question <- decode.field("question", decode.string)
  use tools <- decode.field("tools", decode.list(decode.string))
  use sandbox <- decode.field("sandbox", decode.optional(sandbox_decoder()))
  decode.success(Turn(
    id:,
    token:,
    model:,
    reports:,
    claim_seconds:,
    question:,
    tools:,
    sandbox:,
  ))
}

fn sandbox_decoder() -> Decoder(Sandbox) {
  use url <- decode.field("url", decode.string)
  use name <- decode.field("name", decode.string)
  use key <- decode.field("key", decode.string)
  decode.success(Sandbox(url:, name:, key:))
}

/// At least three renewals fit in one claim, so one of them may be lost.
pub fn renew_period_ms(turn: Turn) -> Int {
  int.clamp(
    turn.claim_seconds * 1000 / 3,
    min: shortest_renew_period_ms,
    max: longest_renew_period_ms,
  )
}

/// Asks for another lease. It gives up when the next renewal is due.
pub fn renew(send: Send, turn: Turn) -> Renewal {
  let call =
    Call(
      path: path(turn, "renew"),
      token: turn.token,
      key: "renew",
      body: "{}",
      timeout_ms: renew_period_ms(turn),
    )
  case send(call) {
    Ok(#(200, _)) -> Renewed
    Ok(#(409, body)) ->
      case code_of(409, body) {
        "turn_stopped" -> Stopped
        _ -> Lost
      }
    Ok(#(status, _)) if status >= 400 && status < 500 -> Lost
    Ok(_) | Error(Nil) -> RenewalUnknown
  }
}

fn path(turn: Turn, action: String) -> String {
  "/internal/v1/turns/" <> turn.id <> "/" <> action
}

/// What the model answered: a text, or calls of tools. `cut` when the output
/// limit ended it.
pub type Reply {
  Reply(text: String, reasoning: String, tool_calls: List(ToolCall), cut: Bool)
}

/// The hub builds this paid input from successful exchanges and returns the
/// text it has already saved. No tools or current-turn messages travel here.
pub fn session_summary(
  send: Send,
  turn: Turn,
  key: String,
  tools_bytes: Int,
  pause_ms: Int,
) -> Result(String, PortError) {
  model_post(
    send,
    turn,
    key,
    [
      #("model", json.string(turn.model)),
      #("tools_bytes", json.int(tools_bytes)),
    ],
    decode.at(["summary"], decode.string),
    pause_ms,
  )
}

/// One paid model request. The hub answers a repeat of the same key and input
/// with the saved answer and pays once. With `show_text` a person who watches
/// the turn may see the text while the model writes it.
pub fn ask_model(
  send: Send,
  turn: Turn,
  key key: String,
  input input: String,
  show_text show_text: Bool,
  pause_ms model_pause_ms: Int,
) -> Result(Reply, PortError) {
  let fields = [
    #("model", json.string(turn.model)),
    #("input", json.string(input)),
  ]
  use output <- result.try(model_post(
    send,
    turn,
    key,
    case show_text {
      True -> [#("show_text", json.bool(True)), ..fields]
      False -> fields
    },
    decode.at(["output"], decode.string),
    model_pause_ms,
  ))
  json.parse(output, reply_decoder())
  |> result.replace_error(agent_loop.denied("invalid_reply"))
}

fn reply_decoder() -> Decoder(Reply) {
  use text <- decode.field("content", decode.string)
  // An answer saved before the reasoning was kept has none.
  use reasoning <- decode.optional_field("reasoning", "", decode.string)
  use tool_calls <- decode.field("tool_calls", decode.list(call_decoder()))
  // An answer saved before this field was kept counts as whole.
  use cut <- decode.optional_field("cut", False, decode.bool)
  decode.success(Reply(text:, reasoning:, tool_calls:, cut:))
}

/// A call as the hub writes it, in a model answer and in the journal.
pub fn call_decoder() -> Decoder(ToolCall) {
  use id <- decode.field("id", decode.string)
  use name <- decode.field("name", decode.string)
  use arguments <- decode.field("arguments", decode.string)
  decode.success(agent_loop.tool_call(id:, name:, arguments:))
}

/// The end of a turn that succeeded. `text` is JSON; the hub checks it as the
/// agent of the turn requires.
pub type Answer {
  Answer(text: String, private_draft: String)
}

pub fn finish(
  send: Send,
  turn: Turn,
  answer: Answer,
) -> Result(Nil, PortError) {
  report(send, turn, "finish", [
    #("answer", json.string(answer.text)),
    #("private_draft", json.string(answer.private_draft)),
  ])
}

pub fn fail(send: Send, turn: Turn, code: String) -> Result(Nil, PortError) {
  report(send, turn, "fail", [#("code", json.string(code))])
}

/// Tells the hub that the work of a stopped turn is over.
pub fn stopped(send: Send, turn: Turn) -> Result(Nil, PortError) {
  report(send, turn, "stopped", [])
}

/// End this lease, not the turn. Its token fences late requests.
pub fn release(send: Send, turn: Turn) -> Result(Nil, PortError) {
  report(send, turn, "release", [])
}

fn report(
  send: Send,
  turn: Turn,
  action: String,
  body: List(#(String, Json)),
) -> Result(Nil, PortError) {
  post(send, turn, action, action, body, decode.success(Nil))
}

fn repeat(
  attempts: Int,
  run: fn() -> Result(a, PortError),
) -> Result(a, PortError) {
  let outcome = run()
  case outcome == Error(agent_loop.unavailable()) && attempts > 1 {
    True -> {
      process.sleep(report_pause_ms)
      repeat(attempts - 1, run)
    }
    False -> outcome
  }
}

/// A request that the hub serves once for one key, or that changes nothing: it
/// is repeated with the same key when no clear reply came.
pub fn post(
  send: Send,
  turn: Turn,
  action: String,
  key: String,
  body: List(#(String, Json)),
  decoder: Decoder(a),
) -> Result(a, PortError) {
  let text = json.object(body) |> json.to_string
  use <- repeat(report_attempts)
  decode_reply(
    send(Call(path(turn, action), turn.token, key, text, timeout_ms:)),
    decoder,
  )
}

/// A repeat of a model call that already reached the hub waits for the first
/// answer to be saved. `already_requested` and a lost connection, which may
/// hide a call that reached the hub, are repeated with the same key and body;
/// every refusal stops at once. A second apart, the tries last longer than the
/// hub takes to give a send up as abandoned.
fn model_post(
  send: Send,
  turn: Turn,
  key: String,
  body: List(#(String, Json)),
  decoder: Decoder(a),
  pause_ms: Int,
) -> Result(a, PortError) {
  let text = json.object(body) |> json.to_string
  model_try(send, turn, key, text, decoder, model_attempts, pause_ms)
}

fn model_try(
  send: Send,
  turn: Turn,
  key: String,
  text: String,
  decoder: Decoder(a),
  attempts: Int,
  pause_ms: Int,
) -> Result(a, PortError) {
  let outcome =
    send(Call(path(turn, "model-calls"), turn.token, key, text, timeout_ms:))
  case attempts > 1 && no_answer_yet(outcome) {
    True -> {
      pause(pause_ms)
      model_try(send, turn, key, text, decoder, attempts - 1, pause_ms)
    }
    False -> decode_reply(outcome, decoder)
  }
}

fn no_answer_yet(outcome: Result(#(Int, String), Nil)) -> Bool {
  case outcome {
    Error(Nil) -> True
    Ok(#(409, reply)) -> code_of(409, reply) == "already_requested"
    Ok(_) -> False
  }
}

fn pause(ms: Int) -> Nil {
  case ms > 0 {
    True -> process.sleep(ms)
    False -> Nil
  }
}

fn decode_reply(
  outcome: Result(#(Int, String), Nil),
  decoder: Decoder(a),
) -> Result(a, PortError) {
  case outcome {
    // 502 is `outcome_unknown` of the provider, 503 is `try_again`.
    Error(Nil) | Ok(#(502, _)) | Ok(#(503, _)) ->
      Error(agent_loop.unavailable())
    Ok(#(200, reply)) ->
      json.parse(reply, decoder)
      |> result.replace_error(agent_loop.denied("invalid_reply"))
    Ok(#(status, reply)) -> Error(agent_loop.denied(code_of(status, reply)))
  }
}

/// The code of a refusal, also of the launcher.
pub fn code_of(status: Int, body: String) -> String {
  json.parse(body, decode.at(["error"], decode.string))
  |> result.lazy_unwrap(fn() { "http_" <> int.to_string(status) })
}
