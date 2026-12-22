//// The charge journal on a real PostgreSQL. The trigger must refuse every
//// change, like the audit journal.

import gleam/option.{Some}
import gleam/result
import pog
import storage
import usage
import usage/db.{budget, fresh, mark_sent, reserve, settle, with_db}
import usage/sql

fn refused_change(
  db: pog.Connection,
  change: fn(pog.Connection) -> Result(pog.Returned(Nil), pog.QueryError),
) -> storage.Failure {
  let assert Error(failure) =
    storage.transaction(db, on_failure: fn(failure) { failure }, run: fn(tx) {
      change(tx)
      |> result.map(fn(_) { Nil })
      |> result.map_error(storage.failure)
    })
  failure
}

pub fn the_charge_journal_is_append_only_test() {
  use db <- with_db
  let store = usage.postgres(db)
  let account = fresh("a")
  let period = "2026-12"
  let turn = fresh("t")
  let id = fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  assert reserve(store, id, turn, account, period, 300, 10_000)
    == Ok(usage.Done)
  assert mark_sent(store, id) == Ok(Nil)
  assert settle(store, id, 120) == Ok(usage.Done)
  let refused = storage.Defect(detail: "P0001 raise_exception")
  assert refused_change(db, fn(tx) { sql.change_charge(tx, id) }) == refused
  assert refused_change(db, fn(tx) { sql.delete_charge(tx, id) }) == refused
  assert refused_change(db, fn(tx) { sql.truncate_charges(tx) }) == refused
  // The trigger fires even when the statement touches no row of the request.
  let empty = fresh("r")
  assert refused_change(db, fn(tx) { sql.change_charge(tx, empty) }) == refused
  assert refused_change(db, fn(tx) { sql.delete_charge(tx, empty) }) == refused
  assert budget(db, account, period)
    == Some(usage.Budget(
      limit_micro: 1000,
      reserved_micro: 0,
      settled_micro: 120,
    ))
}
