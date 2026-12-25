//// Public entry of the sessions module. Other packages import only this file.

import gleam/list
import gleam/option.{type Option}
import gleam/result
import pog
import sessions/accept_message/handler
import sessions/accept_message/postgres as message_postgres
import sessions/adapters
import sessions/claim_turn/handler as claim_handler
import sessions/close_stopped/handler as close_handler
import sessions/complete_turn/handler as complete
import sessions/confirm_stop/handler as confirm
import sessions/conversation
import sessions/domain
import sessions/fail_turn/handler as fail
import sessions/open_turn/handler as open_handler
import sessions/ports
import sessions/read_session/handler as read_handler
import sessions/read_session/postgres as read_postgres
import sessions/refusal
import sessions/renew_claim/handler as renew
import sessions/renew_claim/postgres as renewal
import sessions/sandbox_operation/postgres as operations
import sessions/steering
import sessions/stop_turn/handler as stop_handler
import sessions/store
import storage

pub type MessageStore =
  ports.MessageStore

pub type TurnStore =
  ports.TurnStore

pub type Receipt {
  Accepted(sequence: Int)
  Replayed(sequence: Int)
}

pub type Opened {
  Opened(turn_id: String)
  AlreadyOpen(turn_id: String)
  Queued
}

pub type Claim {
  Claimed(
    turn_id: String,
    session_id: String,
    question: String,
    claim_number: Int,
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
  StopAsked
  StoppedNow
}

pub type StopConfirmed {
  StopConfirmed
  StopConfirmedBefore
}

pub type State {
  Running
  Waiting
  Stopping
  Stopped
  Done(answer: String, private_draft: String)
  Failed(code: String)
}

pub type Turn {
  Turn(turn_id: String, state: State)
}

/// How a turn has ended.
pub type Ending {
  EndedDone
  EndedFailed
  EndedStopped
}

pub type Entry {
  Entry(
    sequence: Int,
    text: String,
    turn: Option(Turn),
    correction_read: Option(Bool),
  )
}

pub type Refusal {
  InvalidSessionId
  InvalidRequestKey
  InvalidTurnId
  InvalidClaimKey
  InvalidCode
  InvalidSandboxName
  InvalidClaimNumber
  InvalidLease
  InvalidSequence
  EmptyText
  EmptyAnswer
  NullCharacter
  TextTooLong(limit: Int)
  RequestKeyReused
  TurnIdReused
  UnknownMessage
  UnknownTurn
  UnknownSession
  NotClaimed
  /// Another engine has the turn, or the lease of this claim ran out.
  ClaimLost
  TurnFinished
  TurnStopped
  StopNotRequested
  ClaimFinished
  TryAgain
  StoreDefect(detail: String)
}

pub const postgres = message_postgres.store

pub const postgres_turns = adapters.turns

/// The same with another number of turns of one person that work at once.
pub const postgres_turns_limited = adapters.turns_limited

/// The number that `postgres_turns` takes.
pub const turns_per_person = domain.turns_per_person

/// The same, which also tells of every turn that it ends: the session, the turn
/// and how. `tell` runs in the transaction of the end, so what it writes is
/// stored together with it, and its failure keeps the turn open.
pub fn postgres_turns_telling(
  db: pog.Connection,
  turns_per_person turns_per_person: Int,
  tell tell: fn(pog.Connection, String, String, Ending) ->
    Result(Nil, storage.Failure),
) -> TurnStore {
  use tx, session_id, turn_id, ending <- adapters.turns_telling(
    db,
    turns_per_person:,
  )
  let ending = case ending {
    store.EndedDone -> EndedDone
    store.EndedFailed -> EndedFailed
    store.EndedStopped -> EndedStopped
  }
  tell(tx, session_id, turn_id, ending)
}

pub const in_transaction = adapters.inbox

/// Operations of sandboxes, and the sandboxes of one turn left to remove.
pub const sandbox_operations = operations.operations

pub const per_turn_sandbox = domain.per_turn_sandbox

pub fn accept_message(
  store: MessageStore,
  session_id id: String,
  request_key key: String,
  text text: String,
  sandbox_name name: String,
) -> Result(Receipt, Refusal) {
  case handler.handle(store, handler.Command(id, key, text, name)) {
    Ok(domain.Accepted(sequence:)) -> Ok(Accepted(sequence))
    Ok(domain.Replayed(sequence:)) -> Ok(Replayed(sequence))
    Error(reason) -> Error(refused(reason))
  }
}

pub fn open_turn(
  store: TurnStore,
  turn_id turn_id: String,
  session_id session_id: String,
  message_sequence message_sequence: Int,
) -> Result(Opened, Refusal) {
  let command = open_handler.Command(turn_id:, session_id:, message_sequence:)
  case open_handler.handle(store, command) {
    Ok(domain.Queued) -> Ok(Queued)
    Ok(domain.Opened(turn_id:)) -> Ok(Opened(turn_id))
    Ok(domain.AlreadyOpen(turn_id:)) -> Ok(AlreadyOpen(turn_id))
    Error(reason) -> Error(refused(reason))
  }
}

/// A live key replays its claim, unless its turn has a sandbox and sandboxes were
/// switched off. A turn first claimed without a sandbox stays without one.
pub fn claim_turn(
  store: TurnStore,
  claim_key key: String,
  lease_seconds seconds: Int,
  sandboxed on: Bool,
) -> Result(Claim, Refusal) {
  case claim_handler.handle(store, claim_handler.Command(key, seconds, on)) {
    Ok(domain.Claimed(t, s, q, n, name)) -> Ok(Claimed(t, s, q, n, name))
    Ok(domain.NothingToClaim) -> Ok(NothingToClaim)
    Error(reason) -> Error(refused(reason))
  }
}

/// Extend a live lease without shortening it or reviving an expired one.
pub fn renew_claim(
  store: TurnStore,
  turn_id turn_id: String,
  claim_number claim_number: Int,
  lease_seconds lease_seconds: Int,
) -> Result(Nil, Refusal) {
  renew.handle(store, renew.Command(turn_id:, claim_number:, lease_seconds:))
  |> result.map_error(refused)
}

pub fn release_claim(
  db: pog.Connection,
  id: String,
  number: Int,
) -> Result(Nil, Refusal) {
  renewal.release(db, id, number) |> result.map_error(refused)
}

/// Lock a live claim in this transaction without extending its lease.
pub fn lock_claim(
  tx: pog.Connection,
  id: String,
  number: Int,
) -> Result(steering.Inbox, Refusal) {
  renewal.check(tx, id, number)
  |> result.map(fn(_) { steering.locked(tx, id) })
  |> result.map_error(refused)
}

/// Ends the lease like a release. With a time the turn waits until then.
pub fn wait_claim(
  tx: pog.Connection,
  turn_id: String,
  claim_number: Int,
  until: Option(String),
) -> Result(Nil, Refusal) {
  renewal.wait(tx, turn_id, claim_number, until) |> result.map_error(refused)
}

/// Ends the wait of a running turn, in the transaction that stores the answer.
pub fn wake_turn(
  tx: pog.Connection,
  session_id: String,
  turn_id: String,
) -> Result(Nil, Refusal) {
  renewal.wake(tx, session_id, turn_id) |> result.map_error(refused)
}

/// Renew and lock until commit. Roll back on refusal.
pub fn hold_claim(
  tx: pog.Connection,
  turn_id turn_id: String,
  claim_number claim_number: Int,
  lease_seconds lease_seconds: Int,
) -> Result(steering.Inbox, Refusal) {
  let store = adapters.turns_within(tx)
  use _ <- result.map(renew_claim(store, turn_id, claim_number, lease_seconds))
  steering.locked(tx, turn_id)
}

pub fn complete_turn(
  store: TurnStore,
  turn_id turn_id: String,
  claim_number claim_number: Int,
  answer answer: String,
  private_draft private_draft: String,
) -> Result(Completed, Refusal) {
  let command = complete.Command(turn_id, claim_number, answer, private_draft)
  case complete.handle(store, command) {
    Ok(domain.Completed) -> Ok(Completed)
    Ok(domain.CompletedBefore) -> Ok(CompletedBefore)
    Ok(domain.SteeringPending) -> Ok(SteeringPending)
    Error(reason) -> Error(refused(reason))
  }
}

pub fn fail_turn(
  store: TurnStore,
  turn_id turn_id: String,
  claim_number claim_number: Int,
  code code: String,
) -> Result(Failed, Refusal) {
  case fail.handle(store, fail.Command(turn_id:, claim_number:, code:)) {
    Ok(domain.TurnFailed) -> Ok(TurnFailed)
    Ok(domain.TurnFailedBefore) -> Ok(TurnFailedBefore)
    Error(reason) -> Error(refused(reason))
  }
}

pub fn stop_turn(
  store: TurnStore,
  session_id session_id: String,
  turn_id turn_id: String,
) -> Result(StopOutcome, Refusal) {
  case stop_handler.handle(store, stop_handler.Command(session_id:, turn_id:)) {
    Ok(domain.StopAsked) -> Ok(StopAsked)
    Ok(domain.StoppedNow) -> Ok(StoppedNow)
    Error(reason) -> Error(refused(reason))
  }
}

pub fn confirm_stop(
  store: TurnStore,
  turn_id turn_id: String,
  claim_number claim_number: Int,
) -> Result(StopConfirmed, Refusal) {
  case confirm.handle(store, confirm.Command(turn_id:, claim_number:)) {
    Ok(domain.StopConfirmed) -> Ok(StopConfirmed)
    Ok(domain.StopConfirmedBefore) -> Ok(StopConfirmedBefore)
    Error(reason) -> Error(refused(reason))
  }
}

/// Close one stopped turn with a silent engine. Repeat until none remain.
pub fn close_stopped(store: TurnStore) -> Result(Option(String), Refusal) {
  close_handler.handle(store) |> result.map_error(refused)
}

pub const prior_exchanges = conversation.read

pub const find_summary = conversation.find

pub fn save_summary(
  tx: pog.Connection,
  turn_id: String,
  key: String,
  through: Int,
  text: String,
) -> Result(Nil, Refusal) {
  case conversation.save(tx, turn_id, key, through, text) {
    Ok(conversation.Saved) -> Ok(Nil)
    Ok(conversation.KeyReused) -> Error(RequestKeyReused)
    Ok(conversation.UnsafeCut) -> Error(InvalidSequence)
    Error(storage.Unavailable) -> Error(TryAgain)
    Error(storage.Constraint(name)) -> Error(StoreDefect(name))
    Error(storage.Defect(detail)) -> Error(StoreDefect(detail))
  }
}

/// Only the session owner may see the private draft in `Done`.
pub fn read_session(
  store: TurnStore,
  session_id session_id: String,
) -> Result(List(Entry), Refusal) {
  read_handler.handle(store, read_handler.Command(session_id:))
  |> result.map(list.map(_, domain_entry_to_public))
  |> result.map_error(refused)
}

pub fn read_turn(
  db: pog.Connection,
  turn_id turn_id: String,
) -> Result(State, Refusal) {
  read_handler.turn(read_postgres.turn(db, _), turn_id)
  |> result.map(domain_state_to_public)
  |> result.map_error(refused)
}

fn domain_entry_to_public(row: domain.Entry) -> Entry {
  let turn =
    option.map(row.turn, fn(t) {
      Turn(t.turn_id, domain_state_to_public(t.state))
    })
  Entry(row.sequence, row.text, turn, row.correction_read)
}

fn domain_state_to_public(state: domain.State) -> State {
  case state {
    domain.Running -> Running
    domain.Waiting -> Waiting
    domain.Stopping -> Stopping
    domain.Stopped -> Stopped
    domain.Done(answer:, private_draft:) -> Done(answer:, private_draft:)
    domain.Failed(code:) -> Failed(code:)
  }
}

fn refused(reason: refusal.Refusal) -> Refusal {
  case reason {
    refusal.Rejected(invalid) -> rejected(invalid)
    refusal.RequestKeyReused -> RequestKeyReused
    refusal.UnknownMessage -> UnknownMessage
    refusal.TurnIdReused -> TurnIdReused
    refusal.UnknownTurn -> UnknownTurn
    refusal.UnknownSession -> UnknownSession
    refusal.NotClaimed -> NotClaimed
    refusal.ClaimLost -> ClaimLost
    refusal.ClaimFinished -> ClaimFinished
    refusal.TurnFinished -> TurnFinished
    refusal.TurnStopped -> TurnStopped
    refusal.StopNotRequested -> StopNotRequested
    refusal.TryAgain -> TryAgain
    refusal.StoreDefect(detail:) -> StoreDefect(detail)
  }
}

fn rejected(invalid: domain.Invalid) -> Refusal {
  case invalid {
    domain.InvalidSessionId -> InvalidSessionId
    domain.InvalidRequestKey -> InvalidRequestKey
    domain.InvalidTurnId -> InvalidTurnId
    domain.InvalidClaimKey -> InvalidClaimKey
    domain.InvalidCode -> InvalidCode
    domain.InvalidSandboxName -> InvalidSandboxName
    domain.InvalidClaimNumber -> InvalidClaimNumber
    domain.InvalidLease -> InvalidLease
    domain.InvalidSequence -> InvalidSequence
    domain.EmptyText -> EmptyText
    domain.EmptyAnswer -> EmptyAnswer
    domain.NullCharacter -> NullCharacter
    domain.TextTooLong(limit:) -> TextTooLong(limit)
  }
}

pub type Inbox =
  steering.Inbox
