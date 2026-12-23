import gleam/list
import gleam/option.{type Option}
import gleam/result
import pog
import sessions/accept_message/handler
import sessions/accept_message/postgres as message_postgres
import sessions/adapters
import sessions/claim_turn/handler as claim_handler
import sessions/close_stopped/handler as close_handler
import sessions/complete_turn/handler as complete_handler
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

pub fn postgres(db: pog.Connection) -> MessageStore {
  message_postgres.store(db)
}

pub fn postgres_turns(db: pog.Connection) -> TurnStore {
  adapters.turns(db)
}

pub fn in_transaction(tx: pog.Connection) -> #(MessageStore, TurnStore) {
  adapters.inbox(tx)
}

pub fn accept_message(
  store: MessageStore,
  session_id session_id: String,
  request_key request_key: String,
  text text: String,
) -> Result(Receipt, Refusal) {
  let command = handler.Command(session_id, request_key, text)
  case handler.handle(store, command) {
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

/// A live key replays its claim; expiry starts a new lease.
pub fn claim_turn(
  store: TurnStore,
  claim_key claim_key: String,
  lease_seconds lease_seconds: Int,
) -> Result(Claim, Refusal) {
  let command = claim_handler.Command(claim_key:, lease_seconds:)
  case claim_handler.handle(store, command) {
    Ok(domain.Claimed(turn_id:, session_id:, question:, claim_number:)) ->
      Ok(Claimed(turn_id:, session_id:, question:, claim_number:))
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

/// Lock a live claim in this transaction without extending its lease.
pub fn lock_claim(
  tx: pog.Connection,
  id: String,
  number: Int,
) -> Result(steering.Inbox, Refusal) {
  use _ <- result.map(renewal.check(tx, id, number) |> claim_result)
  steering.locked(tx, id)
}

fn claim_result(res: Result(Nil, renew.Refusal)) -> Result(Nil, Refusal) {
  case res {
    Ok(Nil) -> Ok(Nil)
    Error(renew.Rejected(invalid)) -> Error(rejected(invalid))
    Error(renew.NotClaimed) -> Error(NotClaimed)
    Error(renew.ClaimLost) -> Error(ClaimLost)
    Error(renew.TurnFinished) -> Error(TurnFinished)
    Error(renew.TurnStopped) -> Error(TurnStopped)
    Error(renew.UnknownTurn) -> Error(UnknownTurn)
    Error(renew.TryAgain) -> Error(TryAgain)
    Error(renew.StoreDefect(detail:)) -> Error(StoreDefect(detail))
  }
}

/// Renew and lock until commit. Roll back on refusal.
pub fn hold_claim(
  tx: pog.Connection,
  turn_id turn_id: String,
  claim_number claim_number: Int,
  lease_seconds lease_seconds: Int,
) -> Result(steering.Inbox, Refusal) {
  let store = adapters.turns_within(tx)
  use _ <- result.map(renew_claim(
    store,
    turn_id:,
    claim_number:,
    lease_seconds:,
  ))
  steering.locked(tx, turn_id)
}

pub fn complete_turn(
  store: TurnStore,
  turn_id turn_id: String,
  claim_number claim_number: Int,
  answer answer: String,
  private_draft private_draft: String,
) -> Result(Completed, Refusal) {
  let command =
    complete_handler.Command(turn_id, claim_number, answer, private_draft)
  case complete_handler.handle(store, command) {
    Ok(domain.Completed) -> Ok(Completed)
    Ok(domain.CompletedBefore) -> Ok(CompletedBefore)
    Ok(domain.SteeringPending) -> Ok(SteeringPending)
    Error(complete_handler.Rejected(invalid)) -> Error(rejected(invalid))
    Error(complete_handler.NotClaimed) -> Error(NotClaimed)
    Error(complete_handler.ClaimLost) -> Error(ClaimLost)
    Error(complete_handler.TurnFinished) -> Error(TurnFinished)
    Error(complete_handler.TurnStopped) -> Error(TurnStopped)
    Error(complete_handler.UnknownTurn) -> Error(UnknownTurn)
    Error(complete_handler.TryAgain) -> Error(TryAgain)
    Error(complete_handler.StoreDefect(detail:)) -> Error(StoreDefect(detail))
  }
}

pub fn fail_turn(
  store: TurnStore,
  turn_id turn_id: String,
  claim_number claim_number: Int,
  code code: String,
) -> Result(Failed, Refusal) {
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

pub fn stop_turn(
  store: TurnStore,
  session_id session_id: String,
  turn_id turn_id: String,
) -> Result(StopOutcome, Refusal) {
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

pub fn confirm_stop(
  store: TurnStore,
  turn_id turn_id: String,
  claim_number claim_number: Int,
) -> Result(StopConfirmed, Refusal) {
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
  case close_handler.handle(store) {
    Ok(closed) -> Ok(closed)
    Error(close_handler.TryAgain) -> Error(TryAgain)
    Error(close_handler.StoreDefect(detail:)) -> Error(StoreDefect(detail))
  }
}

pub fn prior_exchanges(db: pog.Connection, turn_id: String) {
  conversation.read(db, turn_id)
}

pub fn find_summary(tx: pog.Connection, turn_id: String, key: String) {
  conversation.find(tx, turn_id, key)
}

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
  |> result.map(list.map(_, to_entry))
  |> result.map_error(read_refusal)
}

pub fn read_turn(
  db: pog.Connection,
  turn_id turn_id: String,
) -> Result(State, Refusal) {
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

fn to_entry(entry: domain.Entry) -> Entry {
  let turn =
    option.map(entry.turn, fn(turn) { Turn(turn.turn_id, to_state(turn.state)) })
  Entry(entry.sequence, entry.text, turn, entry.correction_read)
}

fn to_state(state: domain.State) -> State {
  case state {
    domain.Running -> Running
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
