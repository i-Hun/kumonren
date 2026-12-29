//// Writes inside the transaction of a caller, on a real PostgreSQL.
//// `DATABASE_URL` must point at a disposable database with every migration
//// applied.

import pog
import registry
import registry/database

type Decision {
  ChangedMind
}

pub fn the_caller_decides_whether_it_counts_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  let work = fn(end: Result(Nil, Decision)) {
    pog.transaction(database, fn(transaction) {
      let inside = registry.in_transaction(transaction)
      database.publish(inside, record, 1, "a")
      let assert Ok(_) = database.move(inside, record, 1, 0, "ann")
      let assert Ok(_) = database.start(inside, record, 2, "b")
      end
    })
  }
  assert work(Error(ChangedMind))
    == Error(pog.TransactionRolledBack(ChangedMind))
  assert registry.read_history(store, scopes: [record.scope], record:)
    == Error(registry.NotFound)
  assert work(Ok(Nil)) == Ok(Nil)
  assert database.states(store, record)
    == [#(1, registry.Published), #(2, registry.Draft)]
  assert database.moves(store, record) == [#(1, "ann")]
}

pub fn the_resource_identity_belongs_to_one_lifetime_test() -> Nil {
  use database <- database.with_db
  let record = database.fresh()
  let scopes = [record.scope]
  let assert Ok(original) =
    pog.transaction(database, fn(transaction) {
      let store = registry.in_transaction(transaction)
      database.publish(store, record, 1, "a")
      registry.resource_id(transaction, scopes:, record:)
    })
  assert registry.resource_id(database, scopes: [], record:)
    == Error(registry.NotFound)
  let store = registry.postgres(database)
  let assert Ok(registry.Done) = database.move(store, record, 1, 0, "ann")
  let assert Ok(registry.Done) = database.start(store, record, 2, "b")
  assert registry.resource_id(database, scopes:, record:) == Ok(original)
  let assert Ok(_) =
    pog.transaction(database, registry.erase_scope(_, scope: record.scope))
  assert registry.resource_id(database, scopes:, record:)
    == Error(registry.NotFound)
  database.publish(store, record, 1, "a")
  let assert Ok(recreated) = registry.resource_id(database, scopes:, record:)
  assert recreated != original
}
