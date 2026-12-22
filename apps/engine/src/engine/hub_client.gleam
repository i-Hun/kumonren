//// The hub as the engine sees it: claim a turn, then connect the ports of the
//// agent loop to the routes of that turn. Each request carries an idempotency
//// key.

import agent_loop.{type PortError}
import ffi
import gleam/bit_array
import gleam/dynamic/decode.{type Decoder}
import gleam/erlang/process
import gleam/int
import gleam/json.{type Json}
import gleam/result

/// Longer than the longest model call that the hub allows.
const timeout_ms = 630_000

const shortest_renew_period_ms = 1000

/// A stop reaches the engine with the next renewal, and a person waits for it.
const longest_renew_period_ms = 5000

/// The first model try plus one each second of the model timeout.
const model_attempts = 631

/// Repeats of `finish`, `fail` and `stopped` with the same key after an unknown outcome.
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
  )
}

pub type Claim {
  Claimed(Turn)
  NothingToClaim
  /// No reply or `try_again`: repeat with the same key, it gives the same turn.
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
    Error(Nil) | Ok(#(503, _)) -> Unknown
    Ok(#(204, _)) -> NothingToClaim
    Ok(#(200, body)) ->
      case json.parse(body, turn_decoder()) {
        Ok(turn) -> Claimed(turn)
        Error(_) -> ClaimRefused("invalid_reply")
      }
    Ok(#(status, body)) -> ClaimRefused(code_of(status, body))
  }
}

fn turn_decoder() -> Decoder(Turn) {
  use id <- decode.field("turn_id", decode.string)
  use token <- decode.field("token", decode.string)
  use model <- decode.field("model", decode.string)
  use reports <- decode.field("reports", decode.list(decode.string))
  use claim_seconds <- decode.field("claim_seconds", decode.int)
  decode.success(Turn(id:, token:, model:, reports:, claim_seconds:))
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

pub fn ports(send: Send, turn: Turn, model_pause_ms: Int) -> agent_loop.Ports {
  agent_loop.ports(
    complete: fn(request) { complete(send, turn, request, model_pause_ms) },
    call_tool: fn(request) { call_tool(send, turn, request) },
    finish: fn(outcome) { finish(send, turn, outcome) },
  )
}

fn complete(
  send: Send,
  turn: Turn,
  request: agent_loop.Request,
  model_pause_ms: Int,
) -> Result(agent_loop.Reply, PortError) {
  // Both parts are JSON already.
  let input =
    "{\"messages\":"
    <> agent_loop.messages_json(request.messages)
    <> ",\"tools\":"
    <> agent_loop.tools_json(request.tools)
    <> "}"
  use output <- result.try(model_post(
    send,
    turn,
    "model-" <> int.to_string(request.number),
    [#("model", json.string(turn.model)), #("input", json.string(input))],
    decode.at(["output"], decode.string),
    model_pause_ms,
  ))
  json.parse(output, reply_decoder())
  |> result.replace_error(agent_loop.denied("invalid_reply"))
}

fn reply_decoder() -> Decoder(agent_loop.Reply) {
  let call = {
    use id <- decode.field("id", decode.string)
    use name <- decode.field("name", decode.string)
    use arguments <- decode.field("arguments", decode.string)
    decode.success(agent_loop.tool_call(id:, name:, arguments:))
  }
  use text <- decode.field("content", decode.string)
  use tool_calls <- decode.field("tool_calls", decode.list(call))
  decode.success(agent_loop.reply(text:, tool_calls:))
}

fn call_tool(
  send: Send,
  turn: Turn,
  request: agent_loop.ReadRequest,
) -> Result(String, PortError) {
  // A read repeats safely, and the call id of the model is not a safe key.
  post(
    send,
    turn,
    "tool-calls",
    "tool",
    [
      #("tool", json.string(request.tool)),
      #("document", json.string(request.report)),
    ],
    decode.at(["content"], decode.string),
  )
}

fn finish(
  send: Send,
  turn: Turn,
  outcome: agent_loop.Outcome,
) -> Result(Nil, PortError) {
  case agent_loop.outcome(outcome) {
    Ok(answer) ->
      report(send, turn, "finish", [
        #("answer", json.string(agent_loop.answer_json(answer))),
        #("private_draft", json.string(answer.draft)),
      ])
    Error(refusal) -> fail(send, turn, agent_loop.refusal_code(refusal))
  }
}

pub fn fail(send: Send, turn: Turn, code: String) -> Result(Nil, PortError) {
  report(send, turn, "fail", [#("code", json.string(code))])
}

/// Tells the hub that the work of a stopped turn is over.
pub fn stopped(send: Send, turn: Turn) -> Result(Nil, PortError) {
  report(send, turn, "stopped", [])
}

/// The end of a turn. The same key makes a repeat safe.
fn report(
  send: Send,
  turn: Turn,
  action: String,
  body: List(#(String, Json)),
) -> Result(Nil, PortError) {
  repeat(report_attempts, fn() {
    post(send, turn, action, action, body, decode.success(Nil))
  })
}

fn repeat(
  attempts: Int,
  run: fn() -> Result(Nil, PortError),
) -> Result(Nil, PortError) {
  let outcome = run()
  case outcome == Error(agent_loop.unavailable()) && attempts > 1 {
    True -> {
      process.sleep(report_pause_ms)
      repeat(attempts - 1, run)
    }
    False -> outcome
  }
}

fn post(
  send: Send,
  turn: Turn,
  action: String,
  key: String,
  body: List(#(String, Json)),
  decoder: Decoder(a),
) -> Result(a, PortError) {
  let text = json.object(body) |> json.to_string
  decode_reply(
    send(Call(path(turn, action), turn.token, key, text, timeout_ms:)),
    decoder,
  )
}

/// A repeat of a model call that already reached the hub waits for the first
/// answer to be saved. Only `already_requested` is repeated, with the same key
/// and body; every other refusal stops at once.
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
  case outcome {
    Ok(#(409, reply)) ->
      case code_of(409, reply) {
        "already_requested" ->
          case attempts > 1 {
            True -> {
              pause(pause_ms)
              model_try(send, turn, key, text, decoder, attempts - 1, pause_ms)
            }
            False -> Error(agent_loop.denied("already_requested"))
          }
        _ -> decode_reply(outcome, decoder)
      }
    _ -> decode_reply(outcome, decoder)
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

fn code_of(status: Int, body: String) -> String {
  json.parse(body, decode.at(["error"], decode.string))
  |> result.lazy_unwrap(fn() { "http_" <> int.to_string(status) })
}
