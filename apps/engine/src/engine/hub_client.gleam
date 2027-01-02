//// The hub for the engine: turn routes, each request with an idempotency key.

import agent_loop.{type PortError}
import engine/delegation
import engine/http_reply.{type Reply}
import engine/hub_repeat
import engine/model_profile
import engine/worktree_claim
import ffi
import gleam/bit_array
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/option.{type Option, None, Some}
import gleam/result

/// Longer than the longest model call that the hub allows.
pub const timeout_ms = 630_000

const shortest_renew_period_ms = 1000

/// How soon a renewal without an answer is repeated.
pub const renew_retry_ms = 1000

/// A person waits for a stop, which comes with the next renewal.
const longest_renew_period_ms = 5000

/// Workers wait, so a claim is given up early; its key can ask again.
const claim_timeout_ms = 30_000

/// One POST to the hub: a slash path and an engine or turn token.
pub type Call {
  Call(path: String, token: String, key: String, body: String, timeout_ms: Int)
}

/// Sends a call once. Tests pass a fake.
pub type Send =
  fn(Call) -> Reply

/// What a claim gives: the work, the right to do it and how long that holds.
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
    delegation: Option(delegation.Advice),
    /// Only the personal agent has one, and only where the hub has a launcher.
    sandbox: Option(Sandbox),
    profile: model_profile.ModelProfile,
    vision: Vision,
    /// The assigned agent, if not the person's own.
    agent: Option(WrittenAgent),
    check: Option(Check),
    /// The command of a trigger that runs before the model.
    script: Option(Check),
    own_instructions: String,
    worktree: Option(worktree_claim.Worktree),
  )
}

pub type Check {
  Check(
    command: String,
    timeout_seconds: Int,
    precheck: Bool,
    blocked_prefix: Bool,
  )
}

pub type Checked {
  Checked(exit_code: Int, output: String)
}

pub type Vision {
  SeesImages
  TextOnly
}

/// The hub gives an agent no other skills than those it names.
pub type SkillUse {
  NamesSkills
  NamesNoSkills
}

pub type WrittenAgent {
  WrittenAgent(
    name: String,
    instructions: String,
    skills: SkillUse,
    shared: Bool,
  )
}

/// Where the launcher listens, without a trailing slash, and the one sandbox
/// that the key opens there.
pub type Sandbox {
  Sandbox(url: String, name: String, key: String, home: Home)
}

/// Whose files a turn finds in its sandbox.
pub type Home {
  /// Those of the person, kept between turns.
  Kept
  /// None at first: a turn of a team agent has a sandbox of its own.
  OneTurn
  /// None at first either: another conversation works on the disk of the person.
  MainBusy
  /// Those of one task of a person, kept until the task is closed.
  TaskDisk
}

/// After `Unknown` ask for work again with the same key.
pub type Claim {
  Claimed(Turn)
  NothingToClaim
  /// The lease may have committed even if the grant never arrived.
  Unknown
  ClaimRefused(code: String)
}

/// Whether the engine may go on with its turn.
pub type Renewal {
  Renewed
  /// The hub refused: the turn belongs to another engine or has ended.
  Lost
  /// A person stopped the turn.
  Stopped
  /// No clear reply. The claim may still hold.
  RenewalUnknown
}

/// Sends every call on a connection of its own and never repeats it.
pub fn http(
  base_url: String,
  proof: fn(Call) -> List(#(String, String)),
) -> Send {
  fn(call: Call) {
    ffi.http_post(
      url: base_url <> call.path,
      headers: [
        #("authorization", "Bearer " <> call.token),
        #("idempotency-key", call.key),
        #("connection", "close"),
        ..proof(call)
      ],
      content_type: "application/json",
      body: bit_array.from_string(call.body),
      timeout_ms: call.timeout_ms,
    )
    |> http_reply.read
  }
}

/// Asks for a turn, with `people` for one that a person started. The same `key`
/// gives it again while its lease lives.
pub fn claim(send: Send, token: String, key: String, people: Bool) -> Claim {
  let path = "/internal/v1/turns/claim"
  let body = json.to_string(json.object([#("people_only", json.bool(people))]))
  case send(Call(path, token, key, body, claim_timeout_ms)) {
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
    Ok(_) | Error(_) -> Unknown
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
  use profile <- decode.field("model_profile", model_profile.decoder())
  use delegation <- delegation.from_claim
  use vision <- decode.optional_field(
    "sees_images",
    TextOnly,
    decode.map(decode.bool, fn(sees_images) {
      case sees_images {
        True -> SeesImages
        False -> TextOnly
      }
    }),
  )
  use agent <- decode.optional_field(
    "agent",
    None,
    decode.optional(written_agent_decoder()),
  )
  let check_value = decode.optional(check_decoder())
  use check <- decode.optional_field("check", None, check_value)
  use script <- decode.optional_field("script", None, check_value)
  use own <- decode.optional_field("own_instructions", "", decode.string)
  use worktree <- worktree_claim.from_claim
  decode.success(Turn(
    id:,
    token:,
    model:,
    reports:,
    claim_seconds:,
    question:,
    tools:,
    delegation:,
    sandbox:,
    profile:,
    vision:,
    agent:,
    check:,
    script:,
    own_instructions: own,
    worktree:,
  ))
}

fn check_decoder() -> Decoder(Check) {
  use command <- decode.field("command", decode.string)
  use timeout_seconds <- decode.field("timeout_seconds", decode.int)
  use precheck <- decode.optional_field("precheck", False, decode.bool)
  use prefix <- decode.optional_field("blocked_prefix", False, decode.bool)
  decode.success(Check(command, timeout_seconds, precheck, prefix))
}

fn written_agent_decoder() -> Decoder(WrittenAgent) {
  use name <- decode.field("name", decode.string)
  use instructions <- decode.field("instructions", decode.string)
  use named <- decode.field("skills", decode.bool)
  use shared <- decode.optional_field("shared", False, decode.bool)
  let skills = case named {
    True -> NamesSkills
    False -> NamesNoSkills
  }
  decode.success(WrittenAgent(name:, instructions:, skills:, shared:))
}

fn sandbox_decoder() -> Decoder(Sandbox) {
  use url <- decode.field("url", decode.string)
  use name <- decode.field("name", decode.string)
  use key <- decode.field("key", decode.string)
  use home <- decode.field("home", home_decoder())
  decode.success(Sandbox(url:, name:, key:, home:))
}

fn home_decoder() -> Decoder(Home) {
  use home <- decode.then(decode.string)
  case home {
    "kept" -> decode.success(Kept)
    "one_turn" -> decode.success(OneTurn)
    "main_busy" -> decode.success(MainBusy)
    "card" -> decode.success(TaskDisk)
    _ -> decode.failure(Kept, "a known home")
  }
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
    Ok(_) | Error(_) -> RenewalUnknown
  }
}

/// The route of the hub for an action of this turn.
pub fn path(turn: Turn, action: String) -> String {
  "/internal/v1/turns/" <> turn.id <> "/" <> action
}

/// The end of a turn that succeeded. `text` is JSON; the hub checks it as the
/// agent of the turn requires.
pub type Answer {
  Answer(text: String, private_draft: String)
}

/// Repeated while no clear reply comes. An error: the hub did not confirm.
pub fn finish(
  send: Send,
  turn: Turn,
  answer: Answer,
  check checked: Option(Checked),
) -> Result(Nil, PortError) {
  let check = case checked {
    None -> []
    Some(Checked(exit_code:, output:)) -> [
      #(
        "check",
        json.object([
          #("exit_code", json.int(exit_code)),
          #("output", json.string(output)),
        ]),
      ),
    ]
  }
  report(send, turn, "finish", [
    #("answer", json.string(answer.text)),
    #("private_draft", json.string(answer.private_draft)),
    ..check
  ])
}

/// Like `finish`, with a code in place of an answer.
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

/// A request served once for one key, or that changes nothing, is repeated with
/// it until a clear answer comes. After a lease without one another engine may
/// get the turn, so asking longer wins nothing: the hub refuses `claim_lost`.
pub fn post(
  send: Send,
  turn: Turn,
  action: String,
  key: String,
  body: List(#(String, Json)),
  decoder: Decoder(a),
) -> Result(a, PortError) {
  let text = json.object(body) |> json.to_string
  let ask = fn() {
    send(Call(path(turn, action), turn.token, key, text, timeout_ms:))
    |> decode_reply(decoder)
  }
  hub_repeat.while_unclear(ask, turn.claim_seconds)
}

/// Lost, 502 and 503 are unknown; other statuses refuse with a code.
pub fn decode_reply(
  outcome: Reply,
  decoder: Decoder(a),
) -> Result(a, PortError) {
  case outcome {
    // 502 is `outcome_unknown` of the provider, 503 is `try_again`.
    Error(_) | Ok(#(502, _)) | Ok(#(503, _)) -> Error(agent_loop.unavailable())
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
