//// Rules of a session and its turns. Pure: no database, clock, network, process.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/string
import sessions/values

pub const text_limit = 32_000

pub const answer_limit = 200_000

/// A user message that passed every rule. Only `message` can build one.
pub opaque type Message {
  Message(
    session_id: String,
    request_key: String,
    text: String,
    sandbox_name: String,
  )
}

/// The sandbox of a team session: each turn gets one of its own. It is no name
/// that a sandbox can have.
pub const per_turn_sandbox = ":turn"

/// The name of the sandbox of one turn, as `sessions.turn_sandbox` in SQL.
/// OpenShell takes no name longer than 19 characters.
pub fn turn_sandbox_name(turn_id: String) -> String {
  "t-" <> string.slice(turn_id, at_index: 0, length: 17)
}

pub type Invalid {
  InvalidSessionId
  InvalidRequestKey
  InvalidTurnId
  InvalidClaimKey
  InvalidCode
  /// Not a name that a sandbox can have.
  InvalidSandboxName
  /// The number of a claim is positive.
  InvalidClaimNumber
  /// A lease lasts from one second to one hour.
  InvalidLease
  /// A message sequence is a positive number.
  InvalidSequence
  EmptyText
  /// The answer is blank.
  EmptyAnswer
  /// The text holds the null character. PostgreSQL cannot store it.
  NullCharacter
  TextTooLong(limit: Int)
}

/// What the store holds for a request key after an append.
pub type Stored {
  Added(sequence: Int)
  AlreadyThere(sequence: Int, text: String)
}

pub type Receipt {
  /// The message is new.
  Accepted(sequence: Int)
  /// The same request came again. Nothing was written.
  Replayed(sequence: Int)
}

pub fn message(
  session_id session_id: String,
  request_key request_key: String,
  text text: String,
  sandbox_name sandbox_name: String,
) -> Result(Message, Invalid) {
  use <- bool.guard(!values.is_id(session_id), Error(InvalidSessionId))
  use <- bool.guard(!values.is_id(request_key), Error(InvalidRequestKey))
  use <- bool.guard(string.trim(text) == "", Error(EmptyText))
  use <- bool.guard(string.contains(text, "\u{0000}"), Error(NullCharacter))
  use <- bool.guard(
    string.length(text) > text_limit,
    Error(TextTooLong(text_limit)),
  )
  use <- bool.guard(
    !values.is_sandbox_name(sandbox_name) && sandbox_name != per_turn_sandbox,
    Error(InvalidSandboxName),
  )
  Ok(Message(session_id:, request_key:, text:, sandbox_name:))
}

pub fn session_id(message: Message) -> String {
  message.session_id
}

pub fn request_key(message: Message) -> String {
  message.request_key
}

pub fn text(message: Message) -> String {
  message.text
}

pub fn sandbox_name(message: Message) -> String {
  message.sandbox_name
}

/// A request key belongs to one text. The same key with another text is refused.
pub fn receipt(message: Message, stored: Stored) -> Result(Receipt, Nil) {
  case stored {
    Added(sequence:) -> Ok(Accepted(sequence))
    AlreadyThere(sequence:, text:) if text == message.text ->
      Ok(Replayed(sequence))
    AlreadyThere(..) -> Error(Nil)
  }
}

pub opaque type Open {
  Open(turn_id: String, session_id: String, message_sequence: Int)
}

pub fn open(
  turn_id turn_id: String,
  session_id session_id: String,
  message_sequence message_sequence: Int,
) -> Result(Open, Invalid) {
  use <- bool.guard(!values.is_id(turn_id), Error(InvalidTurnId))
  use <- bool.guard(!values.is_id(session_id), Error(InvalidSessionId))
  use <- bool.guard(message_sequence < 1, Error(InvalidSequence))
  Ok(Open(turn_id:, session_id:, message_sequence:))
}

pub fn open_parts(request: Open) -> #(String, String, Int) {
  #(request.turn_id, request.session_id, request.message_sequence)
}

pub opaque type Claim {
  Claim(claim_key: String, lease_seconds: Int, per_session: Bool)
}

pub fn claim(
  claim_key claim_key: String,
  lease_seconds lease_seconds: Int,
  sandboxes per_session: Bool,
) -> Result(Claim, Invalid) {
  use <- bool.guard(!values.is_id(claim_key), Error(InvalidClaimKey))
  use <- bool.guard(!values.is_lease(lease_seconds), Error(InvalidLease))
  Ok(Claim(claim_key:, lease_seconds:, per_session:))
}

pub fn claim_parts(request: Claim) -> #(String, Int, Bool) {
  #(request.claim_key, request.lease_seconds, request.per_session)
}

pub opaque type Renew {
  Renew(turn_id: String, claim_number: Int, lease_seconds: Int)
}

pub fn renew(
  turn_id turn_id: String,
  claim_number claim_number: Int,
  lease_seconds lease_seconds: Int,
) -> Result(Renew, Invalid) {
  use <- bool.guard(!values.is_id(turn_id), Error(InvalidTurnId))
  use <- bool.guard(claim_number < 1, Error(InvalidClaimNumber))
  use <- bool.guard(!values.is_lease(lease_seconds), Error(InvalidLease))
  Ok(Renew(turn_id:, claim_number:, lease_seconds:))
}

pub fn renew_parts(request: Renew) -> #(String, Int, Int) {
  #(request.turn_id, request.claim_number, request.lease_seconds)
}

pub opaque type Complete {
  Complete(
    turn_id: String,
    claim_number: Int,
    answer: String,
    private_draft: String,
  )
}

pub fn complete(
  turn_id turn_id: String,
  claim_number claim_number: Int,
  answer answer: String,
  private_draft private_draft: String,
) -> Result(Complete, Invalid) {
  use <- bool.guard(!values.is_id(turn_id), Error(InvalidTurnId))
  use <- bool.guard(claim_number < 1, Error(InvalidClaimNumber))
  use <- bool.guard(string.trim(answer) == "", Error(EmptyAnswer))
  use <- bool.guard(string.contains(answer, "\u{0000}"), Error(NullCharacter))
  use <- bool.guard(
    string.length(answer) > answer_limit,
    Error(TextTooLong(answer_limit)),
  )
  use <- bool.guard(
    string.contains(private_draft, "\u{0000}"),
    Error(NullCharacter),
  )
  use <- bool.guard(
    string.length(private_draft) > answer_limit,
    Error(TextTooLong(answer_limit)),
  )
  Ok(Complete(turn_id:, claim_number:, answer:, private_draft:))
}

pub fn complete_parts(request: Complete) -> #(String, Int, String, String) {
  #(
    request.turn_id,
    request.claim_number,
    request.answer,
    request.private_draft,
  )
}

pub opaque type Fail {
  Fail(turn_id: String, claim_number: Int, code: String)
}

pub fn fail(
  turn_id turn_id: String,
  claim_number claim_number: Int,
  code code: String,
) -> Result(Fail, Invalid) {
  use <- bool.guard(!values.is_id(turn_id), Error(InvalidTurnId))
  use <- bool.guard(claim_number < 1, Error(InvalidClaimNumber))
  use <- bool.guard(!values.is_code(code), Error(InvalidCode))
  Ok(Fail(turn_id:, claim_number:, code:))
}

pub fn fail_parts(request: Fail) -> #(String, Int, String) {
  #(request.turn_id, request.claim_number, request.code)
}

pub opaque type Stop {
  Stop(session_id: String, turn_id: String)
}

pub fn stop(
  session_id session_id: String,
  turn_id turn_id: String,
) -> Result(Stop, Invalid) {
  use <- bool.guard(!values.is_id(session_id), Error(InvalidSessionId))
  use <- bool.guard(!values.is_id(turn_id), Error(InvalidTurnId))
  Ok(Stop(session_id:, turn_id:))
}

pub fn stop_parts(request: Stop) -> #(String, String) {
  #(request.session_id, request.turn_id)
}

pub opaque type Confirm {
  Confirm(turn_id: String, claim_number: Int)
}

pub fn confirm(
  turn_id turn_id: String,
  claim_number claim_number: Int,
) -> Result(Confirm, Invalid) {
  use <- bool.guard(!values.is_id(turn_id), Error(InvalidTurnId))
  use <- bool.guard(claim_number < 1, Error(InvalidClaimNumber))
  Ok(Confirm(turn_id:, claim_number:))
}

pub fn confirm_parts(request: Confirm) -> #(String, Int) {
  #(request.turn_id, request.claim_number)
}

pub opaque type Read {
  Read(session_id: String)
}

pub fn read(session_id session_id: String) -> Result(Read, Invalid) {
  use <- bool.guard(!values.is_id(session_id), Error(InvalidSessionId))
  Ok(Read(session_id:))
}

pub fn read_session_id(request: Read) -> String {
  request.session_id
}

pub fn read_turn(turn_id turn_id: String) -> Result(String, Invalid) {
  use <- bool.guard(!values.is_id(turn_id), Error(InvalidTurnId))
  Ok(turn_id)
}

pub type Opened {
  /// The turn is new.
  Opened(turn_id: String)
  /// The message already had a turn. Nothing was written.
  AlreadyOpen(turn_id: String)
  /// A prior message or an active turn has the slot.
  Queued
}

pub type Claimed {
  Claimed(
    turn_id: String,
    session_id: String,
    question: String,
    claim_number: Int,
    /// Empty without a sandbox.
    sandbox_name: String,
  )
  NothingToClaim
}

pub type Completed {
  Completed
  CompletedBefore
  SteeringPending
}

pub type Failed {
  TurnFailed
  TurnFailedBefore
}

pub type StopOutcome {
  /// The wish is stored. The engine that holds the turn still has to stop.
  StopAsked
  /// The turn is stopped.
  StoppedNow
}

pub type StopConfirmed {
  StopConfirmed
  StopConfirmedBefore
}

/// What a turn is now. `answer` and `private_draft` exist only when done.
pub type State {
  Running
  /// Runs no engine until a person answers or the deadline passes.
  Waiting
  /// A person asked to stop, and an engine may still work on it.
  Stopping
  Stopped
  Done(answer: String, private_draft: String)
  Failed(code: String)
}

pub type Turn {
  Turn(turn_id: String, state: State)
}

pub type Entry {
  Entry(
    sequence: Int,
    text: String,
    turn: Option(Turn),
    correction_read: Option(Bool),
  )
}

/// Why a decision under lock refused the request. It never carries the text.
pub type Refusal {
  UnknownMessage
  TurnIdReused
  ClaimFinished
  SandboxBusy
  UnknownTurn
  UnknownSession
  NotClaimed
  /// Another engine has the turn, or the lease of this claim ran out.
  ClaimLost
  TurnFinished
  /// A person stopped the turn: it is stopping or stopped.
  TurnStopped
  StopNotRequested
  /// The same claim key raced another claim. Repeat with the same key.
  Retry
}

/// The state stored as text, or the defect of an impossible row.
pub fn state(
  state_text state_text: String,
  stop_requested stop_requested: Bool,
  failure_code failure_code: Option(String),
  answer answer: Option(String),
  private_draft private_draft: Option(String),
) -> Result(State, String) {
  case state_text, stop_requested, failure_code, answer, private_draft {
    "running", False, None, None, None -> Ok(Running)
    "running", True, None, None, None -> Ok(Stopping)
    "running", _, _, _, _ ->
      Error("running turn has an answer or a failure code")
    "done", False, None, Some(body), Some(draft) -> Ok(Done(body, draft))
    "done", _, _, _, _ ->
      Error("done turn needs an answer and a draft, without a code or a stop")
    "failed", False, Some(code), None, None -> Ok(Failed(code))
    "failed", _, _, _, _ ->
      Error("failed turn needs exactly one code, no answer and no stop")
    "stopped", True, None, None, None -> Ok(Stopped)
    "stopped", _, _, _, _ ->
      Error("stopped turn needs a stop request, without an answer or a code")
    _, _, _, _, _ -> Error("unknown turn state")
  }
}

/// The turns of all sessions at one moment.
pub type Load {
  Load(
    queued: Int,
    claimed: Int,
    waiting: Int,
    done: Int,
    failed: Int,
    stopped: Int,
    /// How long the oldest queued turn has been free for an engine.
    queue_age_seconds: Int,
  )
}
