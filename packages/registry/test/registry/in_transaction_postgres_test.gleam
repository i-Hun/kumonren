//// Writes inside the transaction of a caller, on a real PostgreSQL.
//// `DATABASE_URL` must point at a disposable database with every migration
//// applied.

import pog
import registry
import registry/db.{fresh, move, moves, publish, start, states, with_db}

pub fn the_caller_decides_whether_it_counts_test() {
  use db <- with_db
  let store = registry.postgres(db)
  let record = fresh()
  let work = fn(end: Result(Nil, String)) {
    pog.transaction(db, fn(tx) {
      let inside = registry.in_transaction(tx)
      publish(inside, record, 1, "a")
      let assert Ok(_) = move(inside, record, 1, 0, "ann")
      let assert Ok(_) = start(inside, record, 2, "b")
      end
    })
  }
  assert work(Error("changed my mind"))
    == Error(pog.TransactionRolledBack("changed my mind"))
  assert registry.read_history(store, scopes: [record.scope], record:)
    == Error(registry.NotFound)
  assert work(Ok(Nil)) == Ok(Nil)
  assert states(store, record)
    == [#(1, registry.Published), #(2, registry.Draft)]
  assert moves(store, record) == [#(1, "ann")]
}
