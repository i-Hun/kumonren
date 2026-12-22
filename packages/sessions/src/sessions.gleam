//// Public entry of the sessions module. Other packages import only this file.

import gleam/list
import gleam/option.{type Option, None, Some}
import pog
import sessions/accept_message/handler
import sessions/accept_message/postgres as message_postgres
import sessions/claim_turn/handler as claim_handler
import sessions/claim_turn/postgres as claim_postgres
import sessions/complete_turn/handler as complete_handler
import sessions/complete_turn/postgres as complete_postgres
import sessions/domain
import sessions/fail_turn/handler as fail_handler
import sessions/fail_turn/postgres as fail_postgres
import sessions/open_turn/handler as open_handler
import sessions/open_turn/postgres as open_postgres
import sessions/ports
import sessions/read_session/handler as read_handler
import sessions/read_session/postgres as read_postgres
import sessions/renew_claim/handler as renew_handler
import sessions/renew_claim/postgres as renew_postgres

pub type MessageStore =
  ports.MessageStore

pub type TurnStore =
  ports.TurnStore

pub type Receipt {
  Accepted(sequence: Int)
  Replayed(sequence: Int)
}

pub type Opened {
  /// The turn is new.
  Opened(turn_id: String)
  /// The message already had a turn. Nothing was written.
  AlreadyOpen(turn_id: String)
}

pub type Claim {
  /// The engine holds the turn under this number until its lease runs out.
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
}

pub type Failed {
  TurnFailed
  TurnFailedBefore
}

/// What a turn is now.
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
  ClaimFinished
  TryAgain
  StoreDefect(detail: String)
}

pub fn postgres(db: pog.Connection) -> MessageStore {
  message_postgres.store(db)
}

pub fn postgres_turns(db: pog.Connection) -> TurnStore {
  ports.TurnStore(
    open: open_postgres.adapter(db),
    claim: claim_postgres.adapter(db),
    renew: renew_postgres.adapter(db),
    complete: complete_postgres.adapter(db),
    fail: fail_postgres.adapter(db),
    read: read_postgres.adapter(db),
  )
}

pub fn accept_message(
  store: MessageStore,
  session_id session_id: String,
  request_key request_key: String,
  text text: String,
) -> Result(Receipt, Refusal) {
  case
    handler.handle(store, handler.Command(session_id:, request_key:, text:))
  {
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
  case
    open_handler.handle(
      store,
      open_handler.Command(turn_id:, session_id:, message_sequence:),
    )
  {
    Ok(domain.Opened(turn_id:)) -> Ok(Opened(turn_id))
    Ok(domain.AlreadyOpen(turn_id:)) -> Ok(AlreadyOpen(turn_id))
    Error(open_handler.Rejected(invalid)) -> Error(rejected(invalid))
    Error(open_handler.UnknownMessage) -> Error(UnknownMessage)
    Error(open_handler.TurnIdReused) -> Error(TurnIdReused)
    Error(open_handler.TryAgain) -> Error(TryAgain)
    Error(open_handler.StoreDefect(detail:)) -> Error(StoreDefect(detail))
  }
}

/// Takes the oldest turn that no engine holds: a waiting one, or one whose lease
/// ran out. An engine keeps its claim key until it gets a turn: a repeat with
/// the same key returns that turn if the first reply was lost, and a repeat sent
/// while the first claim still runs may see nothing. After the lease ran out the
/// same key is a new claim with the next number.
pub fn claim_turn(
  store: TurnStore,
  claim_key claim_key: String,
  lease_seconds lease_seconds: Int,
) -> Result(Claim, Refusal) {
  case
    claim_handler.handle(
      store,
      claim_handler.Command(claim_key:, lease_seconds:),
    )
  {
    Ok(domain.Claimed(turn_id:, session_id:, question:, claim_number:)) ->
      Ok(Claimed(turn_id:, session_id:, question:, claim_number:))
    Ok(domain.NothingToClaim) -> Ok(NothingToClaim)
    Error(claim_handler.Rejected(invalid)) -> Error(rejected(invalid))
    Error(claim_handler.ClaimFinished) -> Error(ClaimFinished)
    Error(claim_handler.TryAgain) -> Error(TryAgain)
    Error(claim_handler.StoreDefect(detail:)) -> Error(StoreDefect(detail))
  }
}

/// Extends the lease of a claim that still holds its turn. It never shortens
/// the lease, and an expired one stays lost.
pub fn renew_claim(
  store: TurnStore,
  turn_id turn_id: String,
  claim_number claim_number: Int,
  lease_seconds lease_seconds: Int,
) -> Result(Nil, Refusal) {
  case
    renew_handler.handle(
      store,
      renew_handler.Command(turn_id:, claim_number:, lease_seconds:),
    )
  {
    Ok(Nil) -> Ok(Nil)
    Error(renew_handler.Rejected(invalid)) -> Error(rejected(invalid))
    Error(renew_handler.NotClaimed) -> Error(NotClaimed)
    Error(renew_handler.ClaimLost) -> Error(ClaimLost)
    Error(renew_handler.TurnFinished) -> Error(TurnFinished)
    Error(renew_handler.UnknownTurn) -> Error(UnknownTurn)
    Error(renew_handler.TryAgain) -> Error(TryAgain)
    Error(renew_handler.StoreDefect(detail:)) -> Error(StoreDefect(detail))
  }
}

/// `renew_claim` inside the transaction of the caller, as `audit.record` does
/// it: what the caller writes there is stored only while the claim holds. The
/// turn stays locked until that transaction ends. After a refusal the caller
/// must roll back.
pub fn hold_claim(
  tx: pog.Connection,
  turn_id turn_id: String,
  claim_number claim_number: Int,
  lease_seconds lease_seconds: Int,
) -> Result(Nil, Refusal) {
  let store =
    ports.TurnStore(..postgres_turns(tx), renew: renew_postgres.renew(tx, _))
  renew_claim(store, turn_id:, claim_number:, lease_seconds:)
}

pub fn complete_turn(
  store: TurnStore,
  turn_id turn_id: String,
  claim_number claim_number: Int,
  answer answer: String,
  private_draft private_draft: String,
) -> Result(Completed, Refusal) {
  case
    complete_handler.handle(
      store,
      complete_handler.Command(turn_id:, claim_number:, answer:, private_draft:),
    )
  {
    Ok(domain.Completed) -> Ok(Completed)
    Ok(domain.CompletedBefore) -> Ok(CompletedBefore)
    Error(complete_handler.Rejected(invalid)) -> Error(rejected(invalid))
    Error(complete_handler.NotClaimed) -> Error(NotClaimed)
    Error(complete_handler.ClaimLost) -> Error(ClaimLost)
    Error(complete_handler.TurnFinished) -> Error(TurnFinished)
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
  case
    fail_handler.handle(
      store,
      fail_handler.Command(turn_id:, claim_number:, code:),
    )
  {
    Ok(domain.TurnFailed) -> Ok(TurnFailed)
    Ok(domain.TurnFailedBefore) -> Ok(TurnFailedBefore)
    Error(fail_handler.Rejected(invalid)) -> Error(rejected(invalid))
    Error(fail_handler.NotClaimed) -> Error(NotClaimed)
    Error(fail_handler.ClaimLost) -> Error(ClaimLost)
    Error(fail_handler.TurnFinished) -> Error(TurnFinished)
    Error(fail_handler.UnknownTurn) -> Error(UnknownTurn)
    Error(fail_handler.TryAgain) -> Error(TryAgain)
    Error(fail_handler.StoreDefect(detail:)) -> Error(StoreDefect(detail))
  }
}

/// Entries in message order. `Done` carries the answer and the private draft;
/// the draft belongs to the owner of the session only, so the caller decides
/// who may see it.
pub fn read_session(
  store: TurnStore,
  session_id session_id: String,
) -> Result(List(Entry), Refusal) {
  case read_handler.handle(store, read_handler.Command(session_id:)) {
    Ok(entries) -> Ok(list.map(entries, to_entry))
    Error(read_handler.Rejected(invalid)) -> Error(rejected(invalid))
    Error(read_handler.UnknownSession) -> Error(UnknownSession)
    Error(read_handler.TryAgain) -> Error(TryAgain)
    Error(read_handler.StoreDefect(detail:)) -> Error(StoreDefect(detail))
  }
}

fn to_entry(entry: domain.Entry) -> Entry {
  Entry(sequence: entry.sequence, text: entry.text, turn: case entry.turn {
    Some(turn) -> Some(to_turn(turn))
    None -> None
  })
}

fn to_turn(turn: domain.Turn) -> Turn {
  Turn(turn.turn_id, state: to_state(turn.state))
}

fn to_state(state: domain.State) -> State {
  case state {
    domain.Running -> Running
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
