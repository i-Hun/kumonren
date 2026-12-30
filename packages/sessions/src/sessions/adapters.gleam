//// The PostgreSQL adapters of all slices of a turn, as one store.

import pog
import sessions/accept_message/postgres as message
import sessions/claim_turn/postgres as claim
import sessions/close_stopped/postgres as close
import sessions/complete_turn/postgres as complete
import sessions/confirm_stop/postgres as confirm
import sessions/domain
import sessions/end_unfinished/postgres as end_unfinished
import sessions/fail_turn/postgres as fail
import sessions/open_turn/postgres as open
import sessions/ports
import sessions/read_session/postgres as read
import sessions/renew_claim/postgres as renew
import sessions/stop_turn/postgres as stop
import sessions/store

/// Every step runs in a transaction of its own.
pub fn turns(database: pog.Connection) -> ports.TurnStore {
  turns_limited(database, turns_per_person: domain.turns_per_person)
}

pub fn turns_limited(
  database: pog.Connection,
  turns_per_person turns_per_person: Int,
) -> ports.TurnStore {
  turns_telling(
    database,
    turns_per_person:,
    pending: fn(_, _) { Ok(False) },
    tell: store.tell_nobody,
  )
}

/// The same, and `tell` hears of every turn that ends.
pub fn turns_telling(
  database: pog.Connection,
  turns_per_person turns_per_person: Int,
  pending pending: store.Pending,
  tell tell: store.Tell,
) -> ports.TurnStore {
  ports.TurnStore(
    open: open.adapter(database),
    claim: claim.adapter(database, turns_per_person:),
    renew: renew.adapter(database),
    complete: complete.adapter(database, pending, tell),
    fail: fail.adapter(database, tell),
    read: read.adapter(database),
    stop: stop.adapter(database, tell),
    confirm_stop: confirm.adapter(database, tell),
    close_stopped: close.adapter(database, tell),
    end_unfinished: fn() { end_unfinished.end_all(database) },
  )
}

/// Acceptance and opening share one commit, including a replay after a lost response.
pub fn inbox(
  transaction: pog.Connection,
  automated: Bool,
) -> #(ports.MessageStore, ports.TurnStore) {
  inbox_for(transaction, automated, False)
}

pub fn next_inbox(
  transaction: pog.Connection,
) -> #(ports.MessageStore, ports.TurnStore) {
  inbox_for(transaction, False, True)
}

pub fn next_automation_inbox(
  transaction: pog.Connection,
) -> #(ports.MessageStore, ports.TurnStore) {
  inbox_for(transaction, True, True)
}

fn inbox_for(
  transaction: pog.Connection,
  automated: Bool,
  next_only: Bool,
) -> #(ports.MessageStore, ports.TurnStore) {
  #(
    ports.MessageStore(append: message.append(
      transaction,
      _,
      automated:,
      next_only:,
    )),
    ports.TurnStore(..turns(transaction), open: open.within(transaction, _)),
  )
}

/// The same store, but a renewal belongs to the open transaction of the caller,
/// who knows the session.
pub fn turns_within(
  transaction: pog.Connection,
  session_id: String,
) -> ports.TurnStore {
  ports.TurnStore(..turns(transaction), renew: renew.renew_within(
    transaction,
    session_id,
    _,
  ))
}
