//// Writes inside the transaction of a caller, on a real PostgreSQL.
//// `DATABASE_URL` must point at a disposable database with every migration
//// applied.

import pog
import registry
import registry/db

type Decision {
  ChangedMind
}

pub fn the_caller_decides_whether_it_counts_test() -> Nil {
  use db <- db.with_db
  let store = registry.postgres(db)
  let record = db.fresh()
  let work = fn(end: Result(Nil, Decision)) {
    pog.transaction(db, fn(tx) {
      let inside = registry.in_transaction(tx)
      db.publish(inside, record, 1, "a")
      let assert Ok(_) = db.move(inside, record, 1, 0, "ann")
      let assert Ok(_) = db.start(inside, record, 2, "b")
      end
    })
  }
  assert work(Error(ChangedMind))
    == Error(pog.TransactionRolledBack(ChangedMind))
  assert registry.read_history(store, scopes: [record.scope], record:)
    == Error(registry.NotFound)
  assert work(Ok(Nil)) == Ok(Nil)
  assert db.states(store, record)
    == [#(1, registry.Published), #(2, registry.Draft)]
  assert db.moves(store, record) == [#(1, "ann")]
}
