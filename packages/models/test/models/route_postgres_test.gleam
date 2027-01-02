//// The marks of a chain on a real PostgreSQL. `DATABASE_URL` must point at a
//// disposable database with every migration applied.

import envoy
import gleam/dict
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import model_routes
import models/domain
import models/input
import models/ports
import models/sql
import pog
import storage
import usage

fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) =
    storage.pool(process.new_name("models_route_test_pool"), url, 1)
  let assert Ok(started) = pog.start(config)
  run(started.data)
}

pub fn a_skip_or_a_refused_send_marks_a_request_as_touched_test() -> Nil {
  use db <- with_db
  let id = "touched-" <> int.to_string(int.random(1_000_000_000))
  let sends = model_routes.send_ids(id, 0)
  let assert Ok(False) = model_routes.touched(db, id, sends)

  let assert Ok(_) =
    model_routes.record_skip(db, model_routes.skip(id, "a", 0, "quota", ""))
  let assert Ok(True) = model_routes.touched(db, id, [])

  let other = id <> "-other"
  let assert [send, ..] = model_routes.send_ids(other, 1)
  let #(observed, _) = model_routes.observed(refusing(), db)
  let assert Error(_) = observed.send(request(send))
  let assert Ok(True) =
    model_routes.touched(db, other, model_routes.send_ids(other, 1))
  let assert Ok(False) =
    model_routes.touched(db, other, model_routes.send_ids(other, 0))
  Nil
}

/// A chain may leave a model whose sends were all refused for free.
pub fn a_send_whose_money_returned_does_not_bind_the_request_test() -> Nil {
  use db <- with_db
  let id = "returned-" <> int.to_string(int.random(1_000_000_000))
  let store = usage.postgres(db)
  let assert Ok(Nil) =
    usage.set_budget(store, account: id, period: "all", limit_micro: 1000)
  let send = fn(send_id) {
    let assert Ok(usage.Done) =
      usage.reserve(
        store,
        request_id: send_id,
        turn_id: id,
        account: id,
        period: "all",
        route: "a",
        request_digest: "digest",
        price_version: "test-1",
        maximum_micro: 10,
        turn_limit_micro: 1000,
        turn_request_limit: 10,
        shares: [],
      )
    assert usage.mark_sent(store, request_id: send_id) == Ok(Nil)
  }
  assert model_routes.claimed(db, id) == Ok(False)
  send(id)
  assert model_routes.claimed(db, id) == Ok(True)
  assert usage.refund(store, request_id: id, code: "connect") == Ok(usage.Done)
  assert model_routes.claimed(db, id) == Ok(False)
  send(id <> "/2")
  assert model_routes.claimed(db, id) == Ok(True)
}

pub fn old_marks_are_forgotten_and_young_ones_stay_test() -> Nil {
  use db <- with_db
  let id = "forgotten-" <> int.to_string(int.random(1_000_000_000))
  let assert [send, ..] = model_routes.send_ids(id, 0)
  let assert Ok(_) =
    model_routes.record_skip(db, model_routes.skip(id, "a", 0, "quota", ""))
  let #(observed, _) = model_routes.observed(refusing(), db)
  let assert Error(_) = observed.send(request(send))
  let assert Ok(_) = model_routes.forget_marks(db, 3600)
  assert model_routes.is_refused(db, send) == Ok(True)
  let assert Ok([_]) = model_routes.skips(db, [id])
  process.sleep(1100)
  let assert Ok(forgotten) = model_routes.forget_marks(db, 1)
  assert forgotten >= 2
  assert model_routes.is_refused(db, send) == Ok(False)
  assert model_routes.skips(db, [id]) == Ok([])
}

fn refusing() -> ports.Provider {
  ports.Provider(send: fn(_) {
    Error(ports.Interrupted(domain.Refused(429, domain.NotAsked)))
  })
}

fn request(id: String) -> ports.Request {
  let assert Ok(input) = input.parse("{\"messages\":[]}")
  ports.Request(
    request_id: id,
    route: "a",
    input:,
    images: dict.new(),
    max_output_tokens: 10,
    cache_hints: False,
    show: None,
  )
}

fn sleeping(db: pog.Connection, turn: String) -> sql.MoneySleepRow {
  let assert Ok(pog.Returned(rows: [row], ..)) = sql.money_sleep(db, turn)
  row
}

pub fn a_turn_without_money_sleeps_longer_each_time_but_not_past_the_day_test() -> Nil {
  use db <- with_db
  let id = "poor-" <> int.to_string(int.random(1_000_000_000))
  // Each look right after the one before finds no money again.
  let pauses = [20, 40]
  use wanted <- list.each([[20, 40, 40], [20]])
  list.each(wanted, fn(pause) {
    let assert Ok(Nil) = model_routes.park_for_money(db, id, pauses)
    let sleep = sleeping(db, id)
    assert sleep.seconds == int.min(pause, sleep.left_of_day + 1)
  })
  let assert Ok(Some(_)) = model_routes.money_wait(db, ["other", id])
  // After a change of a limit the pauses begin anew.
  let assert Ok(woken) = model_routes.end_money_waits(db)
  assert list.contains(woken, id)
  assert model_routes.money_wait(db, [id]) == Ok(None)
  let assert Ok(Nil) = model_routes.park_for_money(db, id <> "-long", [200_000])
  let sleep = sleeping(db, id <> "-long")
  assert sleep.today
}

pub fn a_change_of_a_limit_wakes_only_a_turn_without_money_test() -> Nil {
  use db <- with_db
  let id = "away-" <> int.to_string(int.random(1_000_000_000))
  let assert Ok(Nil) = model_routes.park_for_money(db, id, [20])
  // Its provider fails next: that is a first resume, whatever came before.
  let assert Ok(1) = model_routes.park(db, id, 60_000)
  let assert Ok(woken) = model_routes.end_money_waits(db)
  assert !list.contains(woken, id)
  assert model_routes.money_wait(db, [id]) == Ok(None)
  let assert Ok(Some(_)) = model_routes.parked(db, id)
  model_routes.unpark(db, id) |> result.unwrap(Nil)
}
