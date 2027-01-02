//// Connection and caller-transaction routing for the session stores.

import pog
import sessions/domain
import sessions/store

pub type MessageStore {
  MessagePool(database: pog.Connection)
  MessageWithin(transaction: pog.Connection, automated: Bool, next_only: Bool)
}

/// A caller transaction changes only the step it was opened for.
pub type TurnRoute {
  Default
  InboxOpen
  ClaimRenewal(session_id: String)
}

pub type TurnStore {
  TurnStore(
    database: pog.Connection,
    route: TurnRoute,
    limit: Int,
    people_only: Bool,
    pending: store.Pending,
    tell: store.Tell,
  )
}

/// Every message is stored in a transaction of its own.
pub fn messages(database: pog.Connection) -> MessageStore {
  MessagePool(database)
}

/// Every step runs in a transaction of its own.
pub fn turns(database: pog.Connection) -> TurnStore {
  default_turns(database, Default, domain.turns_per_person)
}

pub fn turns_limited(
  database: pog.Connection,
  turns_per_person limit: Int,
) -> TurnStore {
  default_turns(database, Default, limit)
}

pub fn for_people(store: TurnStore) -> TurnStore {
  TurnStore(..store, people_only: True)
}

/// The same, and `tell` hears of every turn that ends.
pub fn turns_telling(
  database: pog.Connection,
  turns_per_person limit: Int,
  pending pending: store.Pending,
  tell tell: store.Tell,
) -> TurnStore {
  TurnStore(..default_turns(database, Default, limit), pending:, tell:)
}

fn default_turns(
  database: pog.Connection,
  route: TurnRoute,
  limit: Int,
) -> TurnStore {
  TurnStore(
    database:,
    route:,
    limit:,
    people_only: False,
    pending: fn(_, _) { Ok(False) },
    tell: store.tell_nobody,
  )
}

/// Acceptance and opening share one commit, including a replay after a lost response.
pub fn inbox(
  transaction: pog.Connection,
  automated: Bool,
) -> #(MessageStore, TurnStore) {
  inbox_for(transaction, automated:, next_only: False)
}

pub fn next_inbox(transaction: pog.Connection) -> #(MessageStore, TurnStore) {
  inbox_for(transaction, automated: False, next_only: True)
}

pub fn next_automation_inbox(
  transaction: pog.Connection,
) -> #(MessageStore, TurnStore) {
  inbox_for(transaction, automated: True, next_only: True)
}

fn inbox_for(
  transaction: pog.Connection,
  automated automated: Bool,
  next_only next_only: Bool,
) -> #(MessageStore, TurnStore) {
  #(
    MessageWithin(transaction, automated:, next_only:),
    default_turns(transaction, InboxOpen, domain.turns_per_person),
  )
}

/// The same store, but a renewal belongs to the open transaction of the caller,
/// who knows the session.
pub fn turns_within(
  transaction: pog.Connection,
  session_id: String,
) -> TurnStore {
  default_turns(transaction, ClaimRenewal(session_id), domain.turns_per_person)
}
