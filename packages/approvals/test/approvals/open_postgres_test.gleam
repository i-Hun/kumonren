//// The open requests of many turns at once, on a real PostgreSQL.

import approval_batches.{Open}
import approvals
import approvals/db
import gleam/dict

pub fn only_open_requests_of_the_asked_turns_are_found_test() -> Nil {
  use conn <- db.with_db
  let store = approvals.postgres(conn)
  let #(open, decided, other) = #(
    db.fresh("turn"),
    db.fresh("turn"),
    db.fresh("turn"),
  )
  let #(first, second) = #(db.fresh("open"), db.fresh("open"))
  let _ = db.ask(store, first, open)
  let digest = db.ask(store, second, decided)
  let assert Ok(_) = db.decide(store, second, "ann", digest, approvals.Deny)
  let _ = db.ask(store, db.fresh("open"), other)
  assert approval_batches.open(conn, [open, decided, "none"])
    == Ok(dict.from_list([#(open, Open(first, "mail.send"))]))
}
