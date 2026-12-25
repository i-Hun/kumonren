//// Public entry of the approvals module. Other packages import only this file.
////
//// One yes of a person permits exactly one run of one tool with exactly the
//// arguments that the person saw, or one run of each call in a list of them.
////
//// The types are repeated in `approvals/domain`, because the slices need them
//// and cannot import this file.

import approvals/cancel/handler as cancel_handler
import approvals/cancel/postgres as cancel_postgres
import approvals/cancel_all/postgres as cancel_all_postgres
import approvals/decide/handler as decide_handler
import approvals/decide/postgres as decide_postgres
import approvals/domain
import approvals/ports
import approvals/request/handler as request_handler
import approvals/request/postgres as request_postgres
import approvals/send/postgres as send_postgres
import approvals/use_once/handler as use_once_handler
import approvals/use_once/postgres as use_once_postgres
import gleam/option.{type Option}
import gleam/result
import pog

/// What the owner of a tool chose for it.
pub type Mode {
  AlwaysAllow
  AlwaysAsk
  AlwaysDeny
}

pub type Permission {
  /// The mode permits the action without a question.
  Allowed
  /// People are asked. The digest names the action they have to see.
  Waiting(action_digest: String)
}

pub type Decision {
  Approve
  Deny
}

/// A step that was written now, or was already written.
pub type Outcome {
  Done
  Repeated
}

pub type Refusal {
  /// A value refused before it reached a table. The field is named.
  Invalid(field: String)
  DeniedByMode
  /// The id belongs to another action or to other approvers.
  RequestIdReused
  UnknownRequest
  NotAnApprover
  /// The action is not the one that was asked about.
  ApprovalStale
  Cancelled
  AlreadyUsed
  AlreadyDecided
  /// Nobody answered, or nobody used the yes, before the deadline.
  Expired
  Denied
  NotDecided
  TryAgain
  Failed(detail: String)
}

pub type Store =
  ports.Store

/// The longest a question may stay open.
pub const max_ttl_seconds = domain.max_ttl_seconds

/// Whether a question still takes an answer or permits its action. `Lapsed` is
/// an unused one past its deadline.
pub type QuestionState {
  Open
  Approved
  Denial
  Used
  Withdrawn
  Lapsed
}

pub type Question {
  Question(
    request_id: String,
    turn_id: String,
    tool: String,
    arguments: String,
    action_digest: String,
    state: QuestionState,
    /// RFC 3339 in UTC.
    expires_at: String,
  )
}

/// The record of one send. Without a result nobody knows what became of it.
pub type Send {
  Send(result: Option(String))
}

pub fn postgres(db: pog.Connection) -> Store {
  ports.Store(
    request: fn(request) { request_postgres.request(db, request) },
    decide: fn(answer) { decide_postgres.decide(db, answer) },
    use_once: fn(request_id, action) {
      use_once_postgres.use_once(db, request_id, action)
    },
    cancel: fn(request_id, turn_id) {
      cancel_postgres.cancel(db, request_id, turn_id)
    },
  )
}

/// Asks for one action. A repeat with the same id gives the same answer and
/// never moves the deadline. `Waiting` is not a permission; `use_once` decides.
///
/// The arguments are compared as exact text, not as JSON: one question too many
/// is safer than two JSON readers that disagree.
///
/// Identifiers, `approvers` included, are 1..128 characters from
/// `A-Za-z0-9-_.:/`, because the audit journal takes no others.
pub fn request(
  store: Store,
  mode mode: Mode,
  request_id request_id: String,
  turn_id turn_id: String,
  tool tool: String,
  arguments arguments: String,
  approvers approvers: List(String),
  ttl_seconds ttl_seconds: Int,
) -> Result(Permission, Refusal) {
  request_handler.handle(
    store,
    request_handler.Command(
      mode: mode_to_domain(mode),
      request_id:,
      turn_id:,
      tool:,
      arguments:,
      approvers:,
      ttl_seconds:,
    ),
  )
  |> result.map(permission)
  |> result.map_error(store_error_to_refusal)
}

/// Stores the first valid answer. `action_digest` names the action that the
/// person saw.
///
/// The hub has verified `person`. Here they only have to be one of the approvers.
pub fn decide(
  store: Store,
  request_id request_id: String,
  person person: String,
  action_digest action_digest: String,
  decision decision: Decision,
) -> Result(Outcome, Refusal) {
  decide_handler.handle(
    store,
    decide_handler.Command(
      request_id:,
      person:,
      action_digest:,
      decision: decision_to_domain(decision),
    ),
  )
  |> result.map(outcome)
  |> result.map_error(store_error_to_refusal)
}

/// Only `Ok(Nil)` permits the action, and only once. After `TryAgain` the
/// outcome is unknown: a repeat may answer `AlreadyUsed`, and then the action
/// is not run.
///
/// An approval replaces no other check: the caller checks the rights and the
/// budget again before this call.
pub fn use_once(
  store: Store,
  request_id request_id: String,
  turn_id turn_id: String,
  tool tool: String,
  arguments arguments: String,
) -> Result(Nil, Refusal) {
  use_once_handler.handle(
    store,
    use_once_handler.Command(request_id:, turn_id:, tool:, arguments:),
  )
  |> result.map_error(store_error_to_refusal)
}

/// Like `decide`, in the transaction of the caller, which locks the session and
/// the turn first. On a refusal the caller rolls back.
pub fn decide_in(
  tx: pog.Connection,
  request_id: String,
  person: String,
  action_digest: String,
  decision: Decision,
) -> Result(Outcome, Refusal) {
  let store = ports.Store(..postgres(tx), decide: decide_postgres.within(tx, _))
  decide(store, request_id:, person:, action_digest:, decision:)
}

/// Uses the yes and writes the send record, in the transaction of the caller,
/// which locks the session and the turn first. Only after its commit may the
/// action be sent, once. On a refusal the caller rolls back.
pub fn use_for_send(
  tx: pog.Connection,
  request_id: String,
  turn_id: String,
  call_id: String,
  tool: String,
  arguments: String,
) -> Result(Nil, Refusal) {
  let store =
    ports.Store(..postgres(tx), use_once: fn(id, action) {
      use _ <- result.try(use_once_postgres.within(tx, id, action))
      send_postgres.insert(tx, id, call_id, turn_id)
    })
  use_once(store, request_id:, turn_id:, tool:, arguments:)
}

/// Uses the yes for a list of calls and gives each of them one of the same person,
/// which `use_for_send` takes and which lasts as long as the question could, in the
/// transaction of the caller. A call is its request id, tool and arguments.
pub fn use_for_list(
  tx: pog.Connection,
  request_id: String,
  turn_id: String,
  tool: String,
  arguments: String,
  calls: List(#(String, String, String)),
) -> Result(Nil, Refusal) {
  let store =
    ports.Store(..postgres(tx), use_once: fn(id, action) {
      use _ <- result.try(use_once_postgres.within(tx, id, action))
      send_postgres.allow_calls(tx, id, turn_id, calls)
    })
  use_once(store, request_id:, turn_id:, tool:, arguments:)
}

/// Gives one call of a plan such a yes. The one for the plan was used up as for a
/// list without calls. When it is too old, nothing is written: look for the question.
pub fn allow_step(
  db: pog.Connection,
  plan_id: String,
  turn_id: String,
  call: #(String, String, String),
) -> Result(Nil, Refusal) {
  send_postgres.allow_step(db, plan_id, turn_id, call)
  |> result.map_error(store_error_to_refusal)
}

pub fn find_send(
  db: pog.Connection,
  turn_id: String,
  call_id: String,
) -> Result(Option(Send), Refusal) {
  send_postgres.find(db, turn_id, call_id)
  |> result.map(option.map(_, Send))
  |> result.map_error(store_error_to_refusal)
}

pub fn store_result(
  db: pog.Connection,
  turn_id: String,
  call_id: String,
  value: String,
) -> Result(Nil, Refusal) {
  send_postgres.store_result(db, turn_id, call_id, value)
  |> result.map_error(store_error_to_refusal)
}

pub fn find_question(
  db: pog.Connection,
  request_id: String,
) -> Result(Option(Question), Refusal) {
  send_postgres.question(db, request_id)
  |> result.map(option.map(_, stored_question_to_public))
  |> result.map_error(store_error_to_refusal)
}

/// The question of this turn that waits for an answer now.
pub fn open_question(
  db: pog.Connection,
  turn_id: String,
) -> Result(Option(Question), Refusal) {
  send_postgres.open_question(db, turn_id)
  |> result.map(option.map(_, stored_question_to_public))
  |> result.map_error(store_error_to_refusal)
}

/// Whether an earlier send of this turn with one of the tools, not the one of
/// `request_id`, has no result.
pub fn earlier_unknown(
  db: pog.Connection,
  turn_id: String,
  tools: List(String),
  request_id: String,
) -> Result(Bool, Refusal) {
  send_postgres.earlier_unknown(db, turn_id, tools, request_id)
  |> result.map_error(store_error_to_refusal)
}

fn stored_question_to_public(found: send_postgres.Question) -> Question {
  let state = case found.state, found.expired {
    domain.IsOpen, False -> Open
    domain.IsApproved, False -> Approved
    domain.IsOpen, True | domain.IsApproved, True -> Lapsed
    domain.IsDenied, _ -> Denial
    domain.IsUsed, _ -> Used
    domain.IsCancelled, _ -> Withdrawn
  }
  Question(
    request_id: found.request_id,
    turn_id: found.turn_id,
    tool: found.tool,
    arguments: found.arguments,
    action_digest: found.action_digest,
    state:,
    expires_at: found.expires_at,
  )
}

/// Takes a question back, also after a yes that was not used.
pub fn cancel(
  store: Store,
  request_id request_id: String,
  turn_id turn_id: String,
) -> Result(Outcome, Refusal) {
  cancel_handler.handle(store, cancel_handler.Command(request_id:, turn_id:))
  |> result.map(outcome)
  |> result.map_error(store_error_to_refusal)
}

/// Takes back every question that is open or approved and unused, for a restored
/// database: this checks no turn. The answer is how many.
pub fn cancel_all(db: pog.Connection) -> Result(Int, Refusal) {
  cancel_all_postgres.cancel_all(db) |> result.map_error(store_error_to_refusal)
}

fn mode_to_domain(mode: Mode) -> domain.Mode {
  case mode {
    AlwaysAllow -> domain.AlwaysAllow
    AlwaysAsk -> domain.AlwaysAsk
    AlwaysDeny -> domain.AlwaysDeny
  }
}

fn decision_to_domain(decision: Decision) -> domain.Decision {
  case decision {
    Approve -> domain.Approve
    Deny -> domain.Deny
  }
}

fn permission(permission: domain.Permission) -> Permission {
  case permission {
    domain.Allowed -> Allowed
    domain.Waiting(action_digest:) -> Waiting(action_digest:)
  }
}

fn outcome(step: domain.Step) -> Outcome {
  case step {
    domain.Apply -> Done
    domain.AlreadyDone -> Repeated
  }
}

fn store_error_to_refusal(error: ports.StoreError) -> Refusal {
  case error {
    ports.Refused(refusal) -> refused(refusal)
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Failed(detail:)
  }
}

fn refused(refusal: domain.Refusal) -> Refusal {
  case refusal {
    domain.Invalid(field:) -> Invalid(field:)
    domain.DeniedByMode -> DeniedByMode
    domain.RequestIdReused -> RequestIdReused
    domain.UnknownRequest -> UnknownRequest
    domain.NotAnApprover -> NotAnApprover
    domain.ApprovalStale -> ApprovalStale
    domain.Cancelled -> Cancelled
    domain.AlreadyUsed -> AlreadyUsed
    domain.AlreadyDecided -> AlreadyDecided
    domain.Expired -> Expired
    domain.Denied -> Denied
    domain.NotDecided -> NotDecided
  }
}
