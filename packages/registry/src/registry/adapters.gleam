//// The PostgreSQL adapters of all slices, as one store.

import pog
import registry/change_state/postgres as change_state
import registry/domain
import registry/list_labelled/postgres as list_labelled
import registry/list_newest/postgres as list_newest
import registry/move_label/postgres as move_label
import registry/ports
import registry/postgres as shared
import registry/read_history/postgres as read_history
import registry/read_version/postgres as read_version
import registry/save_draft/postgres as save_draft
import storage

type Write =
  Result(domain.Outcome, ports.StoreError)

/// Every write is a transaction of its own.
pub fn postgres(database: pog.Connection) -> ports.Store {
  store(database, storage.transaction(
    database,
    on_failure: shared.store_error,
    run: _,
  ))
}

/// Every write belongs to the open transaction of the caller.
pub fn in_transaction(transaction: pog.Connection) -> ports.Store {
  store(transaction, fn(write) { write(transaction) })
}

fn store(
  database: pog.Connection,
  run: fn(fn(pog.Connection) -> Write) -> Write,
) -> ports.Store {
  ports.Store(
    save_draft: fn(target, draft) { run(save_draft.save(_, target, draft)) },
    change_state: fn(target, change) {
      run(change_state.change(_, target, change))
    },
    move_label: fn(target, move) { run(move_label.move(_, target, move)) },
    read_version: fn(target, selector) {
      read_version.read(database, target, selector)
    },
    list_labelled: list_labelled.list(database, _),
    list_newest: fn(scopes, kind) { list_newest.list(database, scopes, kind) },
    read_history: read_history.read(database, _),
  )
}
