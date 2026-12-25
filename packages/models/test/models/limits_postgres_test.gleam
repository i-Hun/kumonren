//// The shares that the admission check names reach the reservation, and a full
//// cap refuses before the request is sent.

import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{Some}
import models
import models/ports
import pog
import storage
import usage

fn fresh(prefix: String) -> String {
  prefix <> "-" <> int.to_string(int.random(1_000_000_000))
}

pub fn a_full_cap_of_a_share_refuses_the_reservation_test() -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("limit_pool"), url, 2)
  let assert Ok(started) = pog.start(config)
  let db = started.data
  let store = usage.postgres(db)
  let account = fresh("a")
  let assert Ok(Nil) =
    usage.set_budget(store, account:, period: "all", limit_micro: 1000)

  use #(share, refusal, code) <- list.each([
    #(fresh("person/p"), ports.PersonLimitReached, "person_limit_reached"),
    #(fresh("team/t"), ports.TeamLimitReached, "team_limit_reached"),
    #(fresh("key/k"), ports.KeyLimitReached, "key_limit_reached"),
  ])
  let assert Ok(Nil) =
    usage.set_limit(
      store,
      account: share,
      period: "all",
      limit_micro: Some(100),
    )
  let codes = process.new_subject()
  let meter =
    models.guarded_meter(
      db,
      fn(_) { Ok([share]) },
      fn(_) { Ok(Nil) },
      process.send(codes, _),
    )
  let request = fn() {
    let id = fresh("r")
    ports.Reserve(
      request_id: id,
      turn_id: "turn-" <> id,
      account:,
      period: "all",
      route: "chat",
      request_digest: "sha256:" <> id,
      price_version: "v1",
      maximum_micro: 100,
      turn_limit_micro: 1000,
      turn_request_limit: 10,
    )
  }
  assert meter.reserve(request()) == Ok(Nil)
  assert meter.reserve(request()) == Error(refusal)
  // Only the refused reservation is reported, by its fixed code.
  assert process.receive(codes, 0) == Ok(code)
  assert process.receive(codes, 0) == Error(Nil)
}
