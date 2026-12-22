//// Rules of a session and its turns. Pure: no database, clock, network, process.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub const text_limit = 32_000

pub const answer_limit = 200_000

const id_limit = 64

const code_limit = 64

const id_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"

const code_characters = "abcdefghijklmnopqrstuvwxyz0123456789_"

/// A user message that passed every rule. Only `message` can build one.
pub opaque type Message {
  Message(session_id: String, request_key: String, text: String)
}

pub type Invalid {
  InvalidSessionId
  InvalidRequestKey
  InvalidTurnId
  InvalidClaimKey
  InvalidCode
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
) -> Result(Message, Invalid) {
  use <- bool.guard(!is_id(session_id), Error(InvalidSessionId))
  use <- bool.guard(!is_id(request_key), Error(InvalidRequestKey))
  use <- bool.guard(string.trim(text) == "", Error(EmptyText))
  use <- bool.guard(string.contains(text, "\u{0000}"), Error(NullCharacter))
  use <- bool.guard(
    string.length(text) > text_limit,
    Error(TextTooLong(text_limit)),
  )
  Ok(Message(session_id:, request_key:, text:))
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
  use <- bool.guard(!is_id(turn_id), Error(InvalidTurnId))
  use <- bool.guard(!is_id(session_id), Error(InvalidSessionId))
  use <- bool.guard(message_sequence < 1, Error(InvalidSequence))
  Ok(Open(turn_id:, session_id:, message_sequence:))
}

pub fn open_parts(request: Open) -> #(String, String, Int) {
  #(request.turn_id, request.session_id, request.message_sequence)
}

pub opaque type Claim {
  Claim(claim_key: String)
}

pub fn claim(claim_key claim_key: String) -> Result(Claim, Invalid) {
  use <- bool.guard(!is_id(claim_key), Error(InvalidClaimKey))
  Ok(Claim(claim_key:))
}

pub fn claim_key(request: Claim) -> String {
  request.claim_key
}

pub opaque type Complete {
  Complete(turn_id: String, answer: String, private_draft: String)
}

pub fn complete(
  turn_id turn_id: String,
  answer answer: String,
  private_draft private_draft: String,
) -> Result(Complete, Invalid) {
  use <- bool.guard(!is_id(turn_id), Error(InvalidTurnId))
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
  Ok(Complete(turn_id:, answer:, private_draft:))
}

pub fn complete_parts(request: Complete) -> #(String, String, String) {
  #(request.turn_id, request.answer, request.private_draft)
}

pub opaque type Fail {
  Fail(turn_id: String, code: String)
}

pub fn fail(
  turn_id turn_id: String,
  code code: String,
) -> Result(Fail, Invalid) {
  use <- bool.guard(!is_id(turn_id), Error(InvalidTurnId))
  use <- bool.guard(!is_code(code), Error(InvalidCode))
  Ok(Fail(turn_id:, code:))
}

pub fn fail_parts(request: Fail) -> #(String, String) {
  #(request.turn_id, request.code)
}

pub opaque type Read {
  Read(session_id: String)
}

pub fn read(session_id session_id: String) -> Result(Read, Invalid) {
  use <- bool.guard(!is_id(session_id), Error(InvalidSessionId))
  Ok(Read(session_id:))
}

pub fn read_session_id(request: Read) -> String {
  request.session_id
}

pub type Opened {
  /// The turn is new.
  Opened(turn_id: String)
  /// The message already had a turn. Nothing was written.
  AlreadyOpen(turn_id: String)
}

pub type Claimed {
  Claimed(turn_id: String, session_id: String, question: String)
  NothingToClaim
}

pub type Completed {
  Completed
  CompletedBefore
}

pub type Failed {
  TurnFailed
  TurnFailedBefore
}

/// What a turn is now. `answer` and `private_draft` exist only when done.
pub type State {
  Running
  Done(answer: String, private_draft: String)
  Failed(code: String)
}

pub type Turn {
  Turn(turn_id: String, state: State)
}

pub type Entry {
  Entry(sequence: Int, text: String, turn: Option(Turn))
}

/// Why a decision under lock refused the request. It never carries the text.
pub type Refusal {
  UnknownMessage
  TurnIdReused
  ClaimFinished
  UnknownTurn
  UnknownSession
  NotClaimed
  TurnFinished
  /// The same claim key raced another claim. Repeat with the same key.
  Retry
}

/// Every fact of the turn that a decision needs, read under its lock.
pub type TurnContent {
  TurnContent(
    turn_id: String,
    session_id: String,
    question: String,
    state: State,
    claim_key: Option(String),
  )
}

/// The state stored as text, or the defect of an impossible row.
pub fn state(
  state_text state_text: String,
  failure_code failure_code: Option(String),
  answer answer: Option(String),
  private_draft private_draft: Option(String),
) -> Result(State, String) {
  case state_text {
    "running" ->
      case failure_code, answer, private_draft {
        None, None, None -> Ok(Running)
        _, _, _ -> Error("running turn has an answer or a failure code")
      }
    "done" ->
      case failure_code, answer, private_draft {
        None, Some(body), Some(draft) -> Ok(Done(body, draft))
        _, _, _ ->
          Error("done turn needs an answer and a draft, without a code")
      }
    "failed" ->
      case failure_code, answer, private_draft {
        Some(code), None, None -> Ok(Failed(code))
        _, _, _ -> Error("failed turn needs exactly one code and no answer")
      }
    _ -> Error("unknown turn state")
  }
}

pub fn content(
  turn_id turn_id: String,
  session_id session_id: String,
  question question: String,
  state_text state_text: String,
  claim_key claim_key: Option(String),
  failure_code failure_code: Option(String),
  answer answer: Option(String),
  private_draft private_draft: Option(String),
) -> Result(TurnContent, String) {
  use state <- result.try(state(state_text, failure_code, answer, private_draft))
  Ok(TurnContent(turn_id:, session_id:, question:, state:, claim_key:))
}

pub type OpenDecision {
  OpenWrite
  OpenReplay(turn_id: String)
  OpenRefuse(Refusal)
}

/// `same_message` is the turn of this message, `same_turn` the turn with this
/// id, if either exists.
pub fn decide_open(
  same_message: Option(String),
  same_turn: Option(#(String, Int)),
) -> OpenDecision {
  case same_message {
    Some(turn_id) -> OpenReplay(turn_id)
    None ->
      case same_turn {
        Some(_) -> OpenRefuse(TurnIdReused)
        None -> OpenWrite
      }
  }
}

pub type ClaimDecision {
  ClaimWrite
  ClaimNothing
  ClaimReplay(turn_id: String, session_id: String, question: String)
  ClaimRefuse(Refusal)
}

pub fn decide_claim(
  claimed: Option(TurnContent),
  waiting: Option(TurnContent),
) -> ClaimDecision {
  case claimed {
    Some(content) ->
      case content.state {
        Running ->
          ClaimReplay(content.turn_id, content.session_id, content.question)
        _ -> ClaimRefuse(ClaimFinished)
      }
    None ->
      case waiting {
        Some(_) -> ClaimWrite
        None -> ClaimNothing
      }
  }
}

pub type CompleteDecision {
  CompleteWrite
  CompleteReplay
  CompleteRefuse(Refusal)
}

pub fn decide_complete(
  request: Complete,
  content: Option(TurnContent),
) -> CompleteDecision {
  case content {
    None -> CompleteRefuse(UnknownTurn)
    Some(content) ->
      case content.state {
        Running ->
          case content.claim_key {
            Some(_) -> CompleteWrite
            None -> CompleteRefuse(NotClaimed)
          }
        Done(answer:, private_draft:)
          if answer == request.answer && private_draft == request.private_draft
        -> CompleteReplay
        _ -> CompleteRefuse(TurnFinished)
      }
  }
}

pub type FailDecision {
  FailWrite
  FailReplay
  FailRefuse(Refusal)
}

pub fn decide_fail(
  request: Fail,
  content: Option(TurnContent),
) -> FailDecision {
  case content {
    None -> FailRefuse(UnknownTurn)
    Some(content) ->
      case content.state {
        Running -> FailWrite
        Failed(code:) if code == request.code -> FailReplay
        _ -> FailRefuse(TurnFinished)
      }
  }
}

fn is_id(value: String) -> Bool {
  let characters = string.to_graphemes(value)
  let length = list.length(characters)
  length > 0
  && length <= id_limit
  && list.all(characters, string.contains(id_characters, _))
}

fn is_code(value: String) -> Bool {
  let characters = string.to_graphemes(value)
  let length = list.length(characters)
  length > 0
  && length <= code_limit
  && list.all(characters, string.contains(code_characters, _))
}
