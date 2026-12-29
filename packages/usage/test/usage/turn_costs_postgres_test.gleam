//// The cost of many turns at once, on a real PostgreSQL.

import gleam/dict
import turn_costs
import usage
import usage/database

const period = "2026-12"

pub fn each_turn_has_the_sum_that_it_has_alone_test() -> Nil {
  use conn <- database.with_db
  let store = usage.postgres(conn)
  let account = database.fresh("a")
  let #(first, second, none) = #(
    database.fresh("t"),
    database.fresh("t"),
    database.fresh("t"),
  )
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  let reserve = fn(turn, micro) {
    let assert Ok(_) =
      database.reserve_counted(
        store,
        database.fresh("r"),
        turn,
        account,
        period,
        micro,
        1000,
        10,
      )
    Nil
  }
  reserve(first, 10)
  reserve(first, 20)
  reserve(second, 5)
  assert turn_costs.read(conn, [first, second, none])
    == Ok(
      dict.from_list([
        #(first, usage.TurnCost(0, 30)),
        #(second, usage.TurnCost(0, 5)),
      ]),
    )
}
