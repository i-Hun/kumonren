//// The open requests of many turns at once, on a real PostgreSQL.

import approval_batches.{Open}
import approvals
import approvals/database
import gleam/dict

pub fn only_open_requests_of_the_asked_turns_are_found_test() -> Nil {
  use conn <- database.with_db
  let store = approvals.postgres(conn)
  let #(open, decided, other) = #(
    database.fresh("turn"),
    database.fresh("turn"),
    database.fresh("turn"),
  )
  let #(first, second) = #(database.fresh("open"), database.fresh("open"))
  let _ = database.ask(store, first, open)
  let digest = database.ask(store, second, decided)
  let assert Ok(_) =
    database.decide(store, second, "ann", digest, approvals.Deny)
  let _ = database.ask(store, database.fresh("open"), other)
  assert approval_batches.open(conn, [open, decided, "none"])
    == Ok(dict.from_list([#(open, Open(first, "mail.send"))]))
  assert approval_batches.used(conn, [first, second]) == Ok([])
}
