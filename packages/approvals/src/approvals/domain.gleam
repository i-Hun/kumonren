//// Rules of the approvals module. Pure: no database, clock, network or process.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/int
import gleam/list
import gleam/option.{type Option, Some}
import gleam/result
import gleam/string

/// Seven days.
pub const max_ttl_seconds = 604_800

const id_limit = 128

/// The audit journal takes no other characters, and every identifier here ends
/// up in it.
const id_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:/"

/// One run of one tool with exact arguments. Only `action` can build one.
pub opaque type Action {
  Action(turn_id: String, tool: String, arguments: String, digest: String)
}

/// A question that passed every rule. Only `request` can build one.
pub opaque type Request {
  Request(
    request_id: String,
    action: Action,
    approvers: List(String),
    ttl_seconds: Int,
  )
}

/// A stored text that names no state.
pub type UnknownState {
  UnknownState(text: String)
}

/// What one person answered to the action they saw. Only `answer` can build one.
pub opaque type Answer {
  Answer(
    request_id: String,
    person: String,
    action_digest: String,
    decision: Decision,
  )
}

/// What the owner of a tool chose for it.
pub type Mode {
  AlwaysAllow
  AlwaysAsk
  AlwaysDeny
}

/// `Waiting` permits nothing yet.
pub type Permission {
  Allowed
  Waiting(action_digest: String)
}

/// What a person answered.
pub type Decision {
  Approve
  Deny
}

/// What the row says. Whether the deadline has passed is not in it.
pub type State {
  IsOpen
  IsApproved
  IsDenied
  IsUsed
  IsCancelled
}

/// The request row. `deadline` is what the clock of the database said after the
/// row was locked.
pub type Stored {
  Stored(
    turn_id: String,
    tool: String,
    action_digest: String,
    approvers: List(String),
    decided_by: Option(String),
    state: State,
    deadline: Deadline,
  )
}

/// Whether the time to decide is over.
pub type Deadline {
  Ahead
  Passed
}

/// Why a rule says no. The public file says when each one comes.
pub type Refusal {
  /// A value refused before it reached a table. The field is named.
  Invalid(field: String)
  DeniedByMode
  RequestIdReused
  UnknownRequest
  NotAnApprover
  ApprovalStale
  Cancelled
  AlreadyUsed
  AlreadyDecided
  Expired
  Denied
  NotDecided
}

/// A decision on a state that already exists: write, or it was written before.
pub type Step {
  Apply
  AlreadyDone
}

/// An identifier is 1..128 characters from `A-Za-z0-9-_.:/`.
pub fn check_identifier(value: String, field: String) -> Result(Nil, Refusal) {
  case is_id(value) {
    True -> Ok(Nil)
    False -> Error(Invalid(field:))
  }
}

/// The digest covers the turn, the tool and the exact text of the arguments.
pub fn action(
  turn_id turn_id: String,
  tool tool: String,
  arguments arguments: String,
) -> Result(Action, Refusal) {
  use _ <- result.try(check_identifier(turn_id, "turn_id"))
  use _ <- result.try(check_identifier(tool, "tool"))
  // PostgreSQL cannot store the zero character in a text.
  use <- bool.guard(
    when: arguments == "" || string.contains(arguments, "\u{0000}"),
    return: Error(Invalid(field: "arguments")),
  )
  let digest = digest_of([turn_id, tool, arguments])
  Ok(Action(turn_id:, tool:, arguments:, digest:))
}

/// The only turn that may run the action.
pub fn turn_id(action: Action) -> String {
  action.turn_id
}

/// The tool by its name.
pub fn tool(action: Action) -> String {
  action.tool
}

/// The text that the person has to see, byte for byte.
pub fn arguments(action: Action) -> String {
  action.arguments
}

/// Two actions with one digest are the same action.
pub fn digest(action: Action) -> String {
  action.digest
}

/// At least one approver, each counted once, in any order.
pub fn request(
  request_id request_id: String,
  action action: Action,
  approvers approvers: List(String),
  ttl_seconds ttl_seconds: Int,
) -> Result(Request, Refusal) {
  use _ <- result.try(check_identifier(request_id, "request_id"))
  use <- bool.guard(
    when: list.is_empty(approvers),
    return: Error(Invalid(field: "approvers")),
  )
  use _ <- result.try(
    list.try_each(approvers, check_identifier(_, "approvers")),
  )
  use <- bool.guard(
    when: ttl_seconds < 1 || ttl_seconds > max_ttl_seconds,
    return: Error(Invalid(field: "ttl_seconds")),
  )
  // Sorted, so that the same people in another order are the same question.
  let approvers = approvers |> list.unique |> list.sort(string.compare)
  Ok(Request(request_id:, action:, approvers:, ttl_seconds:))
}

/// What makes a repeat of the question known.
pub fn request_id(request: Request) -> String {
  request.request_id
}

/// What people are asked about.
pub fn requested_action(request: Request) -> Action {
  request.action
}

/// Sorted and without repeats.
pub fn approvers(request: Request) -> List(String) {
  request.approvers
}

/// Counted from the first time the question is stored.
pub fn ttl_seconds(request: Request) -> Int {
  request.ttl_seconds
}

/// Checks the texts only. Whether the person may answer is decided under the
/// lock.
pub fn answer(
  request_id request_id: String,
  person person: String,
  action_digest action_digest: String,
  decision decision: Decision,
) -> Result(Answer, Refusal) {
  use _ <- result.try(check_identifier(request_id, "request_id"))
  use _ <- result.try(check_identifier(person, "person"))
  use _ <- result.try(check_identifier(action_digest, "action_digest"))
  Ok(Answer(request_id:, person:, action_digest:, decision:))
}

/// The question that was answered.
pub fn answered_request_id(answer: Answer) -> String {
  answer.request_id
}

/// Who answered, as the hub has verified them.
pub fn person(answer: Answer) -> String {
  answer.person
}

/// The action that the person saw.
pub fn seen_digest(answer: Answer) -> String {
  answer.action_digest
}

/// What the person said to it.
pub fn decision(answer: Answer) -> Decision {
  answer.decision
}

/// The word has to be exactly one that the table allows.
pub fn state_from_text(text: String) -> Result(State, UnknownState) {
  case text {
    "open" -> Ok(IsOpen)
    "approved" -> Ok(IsApproved)
    "denied" -> Ok(IsDenied)
    "used" -> Ok(IsUsed)
    "cancelled" -> Ok(IsCancelled)
    _ -> Error(UnknownState(text))
  }
}

/// A replay asks the same people about the same action. The time to live is not
/// compared, because a replay never moves the deadline.
pub fn matches(request: Request, stored: Stored) -> Bool {
  request.action.digest == stored.action_digest
  && request.approvers == stored.approvers
}

/// A stranger is refused first, so the answer tells them nothing about the
/// state and their yes does not consume the request.
pub fn decide(stored: Stored, answer: Answer) -> Result(Step, Refusal) {
  use <- bool.guard(
    when: !list.contains(stored.approvers, answer.person),
    return: Error(NotAnApprover),
  )
  use <- bool.guard(
    when: stored.action_digest != answer.action_digest,
    return: Error(ApprovalStale),
  )
  case stored.state {
    IsCancelled -> Error(Cancelled)
    IsUsed -> Error(AlreadyUsed)
    IsApproved ->
      case stored.deadline {
        Passed -> Error(Expired)
        Ahead -> decide_again(stored, answer, Approve)
      }
    IsDenied -> decide_again(stored, answer, Deny)
    IsOpen ->
      case stored.deadline {
        Passed -> Error(Expired)
        Ahead -> Ok(Apply)
      }
  }
}

/// The permission to run the action succeeds exactly once: a repeat could run
/// it twice.
pub fn use_once(stored: Stored, action: Action) -> Result(Nil, Refusal) {
  use <- bool.guard(
    when: stored.action_digest != action.digest,
    return: Error(ApprovalStale),
  )
  case stored.state {
    IsCancelled -> Error(Cancelled)
    IsUsed -> Error(AlreadyUsed)
    IsDenied -> Error(Denied)
    IsOpen ->
      case stored.deadline {
        Passed -> Error(Expired)
        Ahead -> Error(NotDecided)
      }
    IsApproved ->
      case stored.deadline {
        Passed -> Error(Expired)
        Ahead -> Ok(Nil)
      }
  }
}

/// Another turn learns nothing about the request, not even that it exists.
pub fn cancel(stored: Stored, turn_id: String) -> Result(Step, Refusal) {
  use <- bool.guard(
    when: stored.turn_id != turn_id,
    return: Error(UnknownRequest),
  )
  case stored.state {
    IsOpen | IsApproved -> Ok(Apply)
    IsCancelled -> Ok(AlreadyDone)
    IsUsed -> Error(AlreadyUsed)
    IsDenied -> Error(Denied)
  }
}

fn decide_again(
  stored: Stored,
  answer: Answer,
  earlier: Decision,
) -> Result(Step, Refusal) {
  case stored.decided_by == Some(answer.person) && answer.decision == earlier {
    True -> Ok(AlreadyDone)
    False -> Error(AlreadyDecided)
  }
}

/// The opaque proof is never sent to storage.
pub fn review_verifier(proof: String) -> BitArray {
  crypto.hash(crypto.Sha256, bit_array.from_string(proof))
}

/// Every part follows its length in bytes, so two different lists never give
/// the same text.
fn digest_of(parts: List(String)) -> String {
  let text =
    parts
    |> list.map(fn(part) {
      let bytes = bit_array.byte_size(bit_array.from_string(part))
      int.to_string(bytes) <> ":" <> part
    })
    |> string.concat
  let hash = crypto.hash(crypto.Sha256, bit_array.from_string(text))
  "sha256:" <> string.lowercase(bit_array.base16_encode(hash))
}

fn is_id(value: String) -> Bool {
  let characters = string.to_graphemes(value)
  let length = list.length(characters)
  length > 0
  && length <= id_limit
  && list.all(characters, string.contains(id_characters, _))
}
