import envoy
import gleam/erlang/process
import gleam/option.{Some}
import pog
import storage
import usage
import usage/database

pub fn writes_can_be_retried_when_the_pool_has_no_free_connection_test() -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) =
    storage.fail_fast_pool(process.new_name("busy_usage"), url, 1)
  let assert Ok(started) = pog.start(config)
  let pool = started.data
  let store = usage.postgres(pool)
  let account = database.fresh("a")
  let turn = database.fresh("t")
  let id = database.fresh("r")
  let period = "all"
  let assert Ok(Nil) =
    pog.transaction(pool, fn(_) {
      // The outer transaction holds the only connection until every caller
      // receives its refusal.
      let _ =
        database.at_once([
          fn() {
            assert usage.set_budget(store, account:, period:, limit_micro: 500)
              == Error(usage.TryAgain)
          },
          fn() {
            assert usage.set_limit(
                store,
                account:,
                period:,
                limit_micro: Some(500),
              )
              == Error(usage.TryAgain)
          },
          fn() {
            assert database.reserve(store, id, turn, account, period, 100, 500)
              == Error(usage.TryAgain)
          },
          fn() {
            assert database.mark_sent(store, id) == Error(usage.TryAgain)
          },
          fn() {
            assert database.release(store, id) == Error(usage.TryAgain)
          },
          fn() {
            assert database.settle(store, id, 50) == Error(usage.TryAgain)
          },
        ])
      Ok(Nil)
    })
  process.send_exit(started.pid)
}
