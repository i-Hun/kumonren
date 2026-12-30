//// One yes permits one run of each approved call with exactly the arguments
//// the person saw.

import approvals/cancel/handler as cancel_handler
import approvals/cancel_all/postgres as cancel_all_postgres
import approvals/decide/handler as decide_handler
import approvals/domain
import approvals/ports
import approvals/private_review/postgres as private_postgres
import approvals/recorded_use
import approvals/request/handler as request_handler
import approvals/send/postgres as send_postgres
import approvals/store
import approvals/use_once/handler as use_once_handler
import gleam/option.{type Option}
import gleam/result
import pog

pub type Mode {
  AlwaysAllow
  AlwaysAsk
  AlwaysDeny
}

pub type Permission {
  Allowed
  Waiting(action_digest: String)
}

pub type Decision {
  Approve
  Deny
}

pub type Outcome {
  Done
  Repeated
}

pub type Refusal {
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
  TryAgain
  Failed(detail: String)
}

pub type Store =
  store.Store

pub const max_ttl_seconds = domain.max_ttl_seconds

/// `Lapsed` is an unused question past its deadline.
pub type QuestionState {
  Open
  Approved
  Denial
  Used
  Withdrawn
  Lapsed
}

/// One question's display arguments; sealed review data is not included.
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

pub type Send {
  Send(request_id: String, result: Option(String))
}

pub const postgres = store.postgres

/// With the session and turn already locked by the caller.
pub const requesting = store.requesting

pub const unconfirmed = send_postgres.unconfirmed

/// Asks for one action, comparing arguments as exact text, not JSON. A repeat
/// never moves the deadline. `Waiting` is not permission; `use_once` decides.
/// Identifiers, including approvers, are 1..128 characters from `A-Za-z0-9-_.:/`.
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
  |> result.map(fn(found) {
    case found {
      domain.Allowed -> Allowed
      domain.Waiting(action_digest:) -> Waiting(action_digest:)
    }
  })
  |> result.map_error(store_error_to_refusal)
}

/// Stores an authenticated approver's answer; use `decide_reviewed_in` for a private yes.
pub fn decide(
  store: Store,
  request_id request_id: String,
  person person: String,
  action_digest action_digest: String,
  decision decision: Decision,
) -> Result(Outcome, Refusal) {
  let command =
    decide_handler.Command(
      request_id:,
      person:,
      action_digest:,
      decision: decision_to_domain(decision),
    )
  decide_handler.handle(store, command)
  |> result.map(outcome)
  |> result.map_error(store_error_to_refusal)
}

/// Only `Ok(Nil)` permits the action, once. After `TryAgain` the outcome is
/// unknown. The caller checks rights and budget again before using a yes.
pub fn use_once(
  store: Store,
  request_id request_id: String,
  turn_id turn_id: String,
  tool tool: String,
  arguments arguments: String,
) -> Result(Nil, Refusal) {
  use_once_handler.handle(
    store.connection(store),
    use_once_handler.Command(request_id:, turn_id:, tool:, arguments:),
  )
  |> result.map_error(store_error_to_refusal)
}

/// Like `decide`, under the caller's session and turn locks. Roll back on refusal.
pub fn decide_in(
  transaction: pog.Connection,
  request_id: String,
  person: String,
  action_digest: String,
  decision: Decision,
) -> Result(Outcome, Refusal) {
  let store = store.Deciding(transaction)
  decide(store, request_id:, person:, action_digest:, decision:)
}

/// Uses the yes and records the send under the caller's session and turn locks.
/// Roll back on refusal. Only after commit may the action be sent, once.
pub fn use_for_send(
  transaction: pog.Connection,
  request_id: String,
  turn_id: String,
  call_id: String,
  tool: String,
  arguments: String,
) -> Result(Nil, Refusal) {
  use_once_handler.Command(request_id:, turn_id:, tool:, arguments:)
  |> recorded_use.for_send(transaction, _, call_id)
  |> result.map_error(store_error_to_refusal)
}

/// Gives each `(request_id, tool, arguments)` the same person's yes and deadline.
pub fn use_for_list(
  transaction: pog.Connection,
  request_id: String,
  turn_id: String,
  tool: String,
  arguments: String,
  calls: List(#(String, String, String)),
) -> Result(Nil, Refusal) {
  use_once_handler.Command(request_id:, turn_id:, tool:, arguments:)
  |> recorded_use.for_list(transaction, _, calls)
  |> result.map_error(store_error_to_refusal)
}

pub fn allow_step(
  database: pog.Connection,
  plan_id: String,
  turn_id: String,
  call: #(String, String, String),
  human_only human_only: Bool,
) -> Result(Nil, Refusal) {
  send_postgres.allow_step(database, plan_id, turn_id, call, human_only)
  |> result.map_error(store_error_to_refusal)
}

/// `None` when the yes for this call was never used, so nothing was sent.
pub fn find_send(
  database: pog.Connection,
  turn_id: String,
  call_id: String,
) -> Result(Option(Send), Refusal) {
  send_postgres.find(database, turn_id, call_id)
  |> result.map(option.map(_, fn(row) { Send(row.0, row.1) }))
  |> result.map_error(store_error_to_refusal)
}

/// Writes a send's only result. A missing or completed send is `Failed`.
pub fn store_result(
  database: pog.Connection,
  turn_id: String,
  call_id: String,
  value: String,
) -> Result(Nil, Refusal) {
  send_postgres.store_result(database, turn_id, call_id, value)
  |> result.map_error(store_error_to_refusal)
}

pub fn find_question(
  database: pog.Connection,
  request_id: String,
) -> Result(Option(Question), Refusal) {
  send_postgres.question(database, request_id)
  |> result.map(option.map(_, stored_question_to_public))
  |> result.map_error(store_error_to_refusal)
}

pub fn open_question(
  database: pog.Connection,
  turn_id: String,
) -> Result(Option(Question), Refusal) {
  send_postgres.open_question(database, turn_id)
  |> result.map(option.map(_, stored_question_to_public))
  |> result.map_error(store_error_to_refusal)
}

pub fn earlier_unknown(
  database: pog.Connection,
  turn_id: String,
  tools: List(String),
  request_id: String,
) -> Result(Bool, Refusal) {
  send_postgres.earlier_unknown(database, turn_id, tools, request_id)
  |> result.map_error(store_error_to_refusal)
}

fn stored_question_to_public(found: send_postgres.Question) -> Question {
  let state = case found.state, found.deadline {
    domain.IsOpen, domain.Ahead -> Open
    domain.IsApproved, domain.Ahead -> Approved
    domain.IsOpen, domain.Passed -> Lapsed
    domain.IsApproved, domain.Passed -> Lapsed
    domain.IsDenied, domain.Ahead | domain.IsDenied, domain.Passed -> Denial
    domain.IsUsed, domain.Ahead | domain.IsUsed, domain.Passed -> Used
    domain.IsCancelled, domain.Ahead | domain.IsCancelled, domain.Passed ->
      Withdrawn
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

pub fn cancel(
  store: Store,
  request_id request_id: String,
  turn_id turn_id: String,
) -> Result(Outcome, Refusal) {
  store.connection(store)
  |> cancel_handler.handle(cancel_handler.Command(request_id:, turn_id:))
  |> result.map(outcome)
  |> result.map_error(store_error_to_refusal)
}

/// Withdraws all open or approved unused questions, without checking their turns.
pub fn cancel_all(database: pog.Connection) -> Result(Int, Refusal) {
  cancel_all_postgres.cancel_all(database)
  |> result.map_error(store_error_to_refusal)
}

/// Attaches an immutable payload in the claim transaction.
pub fn keep_private(
  tx: pog.Connection,
  id: String,
  digest: String,
  owner: String,
  sealed: BitArray,
  proof: String,
) -> Result(Nil, Refusal) {
  private_postgres.keep(tx, id, digest, owner, sealed, proof)
  |> result.map_error(store_error_to_refusal)
}

/// An open live review for its sole owner.
pub fn private_review(
  database: pog.Connection,
  id: String,
  digest: String,
  owner: String,
) -> Result(Option(BitArray), Refusal) {
  private_postgres.read(database, id, digest, owner, "open")
  |> result.map_error(store_error_to_refusal)
}

/// The payload of a live yes; use the yes in the same transaction.
pub fn private_for_send(
  tx: pog.Connection,
  id: String,
  digest: String,
  owner: String,
) -> Result(Option(BitArray), Refusal) {
  private_postgres.read(tx, id, digest, owner, "approved")
  |> result.map_error(store_error_to_refusal)
}

/// Scrubs a bounded batch of expired private payloads.
pub fn expire_private(database: pog.Connection) -> Result(Int, Refusal) {
  private_postgres.expire(database) |> result.map_error(store_error_to_refusal)
}

/// Stores a private yes only with its owner's exact review proof.
pub fn decide_reviewed_in(
  tx: pog.Connection,
  request_id: String,
  person: String,
  action_digest: String,
  proof: String,
) -> Result(Outcome, Refusal) {
  let store = store.Reviewing(tx, proof)
  decide(store, request_id:, person:, action_digest:, decision: Approve)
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

fn outcome(step: domain.Step) -> Outcome {
  case step {
    domain.Apply -> Done
    domain.AlreadyDone -> Repeated
  }
}

@internal
pub fn store_error_to_refusal(error: ports.StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Failed(detail:)
    ports.Refused(domain.Invalid(field:)) -> Invalid(field:)
    ports.Refused(domain.DeniedByMode) -> DeniedByMode
    ports.Refused(domain.RequestIdReused) -> RequestIdReused
    ports.Refused(domain.UnknownRequest) -> UnknownRequest
    ports.Refused(domain.NotAnApprover) -> NotAnApprover
    ports.Refused(domain.ApprovalStale) -> ApprovalStale
    ports.Refused(domain.Cancelled) -> Cancelled
    ports.Refused(domain.AlreadyUsed) -> AlreadyUsed
    ports.Refused(domain.AlreadyDecided) -> AlreadyDecided
    ports.Refused(domain.Expired) -> Expired
    ports.Refused(domain.Denied) -> Denied
    ports.Refused(domain.NotDecided) -> NotDecided
  }
}
