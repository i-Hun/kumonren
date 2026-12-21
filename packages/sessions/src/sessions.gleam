//// Public entry of the sessions module. Other packages import only this file.

import pog
import sessions/accept_message/handler
import sessions/accept_message/postgres
import sessions/domain
import sessions/ports

pub type MessageStore =
  ports.MessageStore

pub type Receipt {
  Accepted(sequence: Int)
  Replayed(sequence: Int)
}

pub type Refusal {
  InvalidSessionId
  InvalidRequestKey
  EmptyText
  NullCharacter
  TextTooLong(limit: Int)
  RequestKeyReused
  TryAgain
  Failed(detail: String)
}

pub fn postgres(db: pog.Connection) -> MessageStore {
  postgres.store(db)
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
    Error(handler.Failed(detail:)) -> Error(Failed(detail))
  }
}

fn rejected(invalid: domain.Invalid) -> Refusal {
  case invalid {
    domain.InvalidSessionId -> InvalidSessionId
    domain.InvalidRequestKey -> InvalidRequestKey
    domain.EmptyText -> EmptyText
    domain.NullCharacter -> NullCharacter
    domain.TextTooLong(limit:) -> TextTooLong(limit)
  }
}
