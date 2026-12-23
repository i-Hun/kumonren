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
import sessions/confirm_stop/handler as confirm_handler
import sessions/conversation
import sessions/domain
import sessions/fail_turn/handler as fail_handler
import sessions/open_turn/handler as open_handler
import sessions/ports
import sessions/read_session/handler as read_handler
import sessions/read_session/postgres as read_postgres
import sessions/renew_claim/handler as renew
import sessions/renew_claim/postgres as renewal
import sessions/sandbox_operation/postgres as operations
import sessions/steering
import sessions/stop_turn/handler as stop_handler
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

pub const in_transaction = adapters.inbox

/// Operations of sandboxes, and the sandboxes of one turn left to remove.
pub const sandbox_operations = operations.operations

pub const per_turn_sandbox = domain.per_turn_sandbox

pub const turn_sandbox_name = domain.turn_sandbox_name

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
    Error(handler.Rejected(invalid)) -> Error(rejected(invalid))
    Error(handler.RequestKeyReused) -> Error(RequestKeyReused)
    Error(handler.TryAgain) -> Error(TryAgain)
    Error(handler.Failed(detail:)) -> Error(StoreDefect(detail))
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
    Error(open_handler.Rejected(invalid)) -> Error(rejected(invalid))
    Error(open_handler.UnknownMessage) -> Error(UnknownMessage)
    Error(open_handler.TurnIdReused) -> Error(TurnIdReused)
    Error(open_handler.TryAgain) -> Error(TryAgain)
    Error(open_handler.StoreDefect(detail:)) -> Error(StoreDefect(detail))
  }
}

/// A live key replays its claim, unless sandboxes were switched on or off.
pub fn claim_turn(
  store: TurnStore,
  claim_key key: String,
  lease_seconds seconds: Int,
  sandboxed on: Bool,
) -> Result(Claim, Refusal) {
  case claim_handler.handle(store, claim_handler.Command(key, seconds, on)) {
    Ok(domain.Claimed(t, s, q, n, name)) -> Ok(Claimed(t, s, q, n, name))
    Ok(domain.NothingToClaim) -> Ok(NothingToClaim)
    Error(claim_handler.Rejected(invalid)) -> Error(rejected(invalid))
    Error(claim_handler.ClaimFinished) -> Error(ClaimFinished)
    Error(claim_handler.TryAgain) -> Error(TryAgain)
    Error(claim_handler.StoreDefect(detail:)) -> Error(StoreDefect(detail))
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
  |> claim_result
}

pub fn release_claim(db: pog.Connection, id: String, number: Int) {
  renewal.release(db, id, number) |> claim_result
}

/// Lock a live claim in this transaction without extending its lease.
pub fn lock_claim(tx: pog.Connection, id: String, number: Int) {
  use _ <- result.map(renewal.check(tx, id, number) |> claim_result)
  steering.locked(tx, id)
}

fn claim_result(res: Result(Nil, renew.Refusal)) -> Result(Nil, Refusal) {
  use refusal <- result.map_error(res)
  case refusal {
    renew.Rejected(invalid) -> rejected(invalid)
    renew.NotClaimed -> NotClaimed
    renew.ClaimLost -> ClaimLost
    renew.TurnFinished -> TurnFinished
    renew.TurnStopped -> TurnStopped
    renew.UnknownTurn -> UnknownTurn
    renew.TryAgain -> TryAgain
    renew.StoreDefect(detail:) -> StoreDefect(detail)
  }
}

/// Ends the lease like a release. With a time the turn waits until then.
pub fn wait_claim(tx, turn_id, claim_number, until) {
  renewal.wait(tx, turn_id, claim_number, until) |> claim_result
}

/// Ends the wait of a running turn, in the transaction that stores the answer.
pub fn wake_turn(tx, session_id, turn_id) {
  renewal.wake(tx, session_id, turn_id) |> claim_result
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
    Error(complete.Rejected(invalid)) -> Error(rejected(invalid))
    Error(complete.NotClaimed) -> Error(NotClaimed)
    Error(complete.ClaimLost) -> Error(ClaimLost)
    Error(complete.TurnFinished) -> Error(TurnFinished)
    Error(complete.TurnStopped) -> Error(TurnStopped)
    Error(complete.UnknownTurn) -> Error(UnknownTurn)
    Error(complete.TryAgain) -> Error(TryAgain)
    Error(complete.StoreDefect(detail:)) -> Error(StoreDefect(detail))
  }
}

pub fn fail_turn(store, turn_id turn_id, claim_number claim_number, code code) {
  let command = fail_handler.Command(turn_id:, claim_number:, code:)
  case fail_handler.handle(store, command) {
    Ok(domain.TurnFailed) -> Ok(TurnFailed)
    Ok(domain.TurnFailedBefore) -> Ok(TurnFailedBefore)
    Error(fail_handler.Rejected(invalid)) -> Error(rejected(invalid))
    Error(fail_handler.NotClaimed) -> Error(NotClaimed)
    Error(fail_handler.ClaimLost) -> Error(ClaimLost)
    Error(fail_handler.TurnFinished) -> Error(TurnFinished)
    Error(fail_handler.TurnStopped) -> Error(TurnStopped)
    Error(fail_handler.UnknownTurn) -> Error(UnknownTurn)
    Error(fail_handler.TryAgain) -> Error(TryAgain)
    Error(fail_handler.StoreDefect(detail:)) -> Error(StoreDefect(detail))
  }
}

pub fn stop_turn(store, session_id session_id, turn_id turn_id) {
  case stop_handler.handle(store, stop_handler.Command(session_id:, turn_id:)) {
    Ok(domain.StopAsked) -> Ok(StopAsked)
    Ok(domain.StoppedNow) -> Ok(StoppedNow)
    Error(stop_handler.Rejected(invalid)) -> Error(rejected(invalid))
    Error(stop_handler.TurnFinished) -> Error(TurnFinished)
    Error(stop_handler.UnknownTurn) -> Error(UnknownTurn)
    Error(stop_handler.TryAgain) -> Error(TryAgain)
    Error(stop_handler.StoreDefect(detail:)) -> Error(StoreDefect(detail))
  }
}

pub fn confirm_stop(store, turn_id turn_id, claim_number claim_number) {
  let command = confirm_handler.Command(turn_id:, claim_number:)
  case confirm_handler.handle(store, command) {
    Ok(domain.StopConfirmed) -> Ok(StopConfirmed)
    Ok(domain.StopConfirmedBefore) -> Ok(StopConfirmedBefore)
    Error(confirm_handler.Rejected(invalid)) -> Error(rejected(invalid))
    Error(confirm_handler.NotClaimed) -> Error(NotClaimed)
    Error(confirm_handler.ClaimLost) -> Error(ClaimLost)
    Error(confirm_handler.StopNotRequested) -> Error(StopNotRequested)
    Error(confirm_handler.TurnFinished) -> Error(TurnFinished)
    Error(confirm_handler.UnknownTurn) -> Error(UnknownTurn)
    Error(confirm_handler.TryAgain) -> Error(TryAgain)
    Error(confirm_handler.StoreDefect(detail:)) -> Error(StoreDefect(detail))
  }
}

/// Close one stopped turn with a silent engine. Repeat until none remain.
pub fn close_stopped(store: TurnStore) -> Result(Option(String), Refusal) {
  use refusal <- result.map_error(close_handler.handle(store))
  case refusal {
    close_handler.TryAgain -> TryAgain
    close_handler.StoreDefect(detail:) -> StoreDefect(detail)
  }
}

pub const prior_exchanges = conversation.read

pub const find_summary = conversation.find

pub fn save_summary(tx, turn_id, key, through, text) -> Result(Nil, Refusal) {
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
  |> result.map(list.map(_, to_entry))
  |> result.map_error(read_refusal)
}

pub fn read_turn(db: pog.Connection, turn_id turn_id: String) {
  read_handler.turn(read_postgres.turn(db, _), turn_id)
  |> result.map(to_state)
  |> result.map_error(read_refusal)
}

fn read_refusal(reason: read_handler.Refusal) -> Refusal {
  case reason {
    read_handler.Rejected(invalid) -> rejected(invalid)
    read_handler.UnknownSession -> UnknownSession
    read_handler.UnknownTurn -> UnknownTurn
    read_handler.TryAgain -> TryAgain
    read_handler.StoreDefect(detail:) -> StoreDefect(detail)
  }
}

fn to_entry(row: domain.Entry) -> Entry {
  let turn = option.map(row.turn, fn(t) { Turn(t.turn_id, to_state(t.state)) })
  Entry(row.sequence, row.text, turn, row.correction_read)
}

fn to_state(state: domain.State) -> State {
  case state {
    domain.Running -> Running
    domain.Waiting -> Waiting
    domain.Stopping -> Stopping
    domain.Stopped -> Stopped
    domain.Done(answer:, private_draft:) -> Done(answer:, private_draft:)
    domain.Failed(code:) -> Failed(code:)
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
