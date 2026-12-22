//// A paid model request on a real PostgreSQL. `DATABASE_URL` must point at a
//// disposable database with every migration applied.

import envoy
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{type Option, Some}
import models
import models/domain
import pog
import storage
import usage

const input = "{\"messages\":[]}"

const period = "2026-12"

const turn_limit_micro = 1_000_000_000

const turn_request_limit = 2

fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) =
    storage.pool(process.new_name("models_test_pool"), url, 4)
  let assert Ok(started) = pog.start(config)
  run(started.data)
}

fn fresh(prefix: String) -> String {
  prefix <> "-" <> int.to_string(int.random(1_000_000_000))
}

fn numbers(count: Int) -> List(Int) {
  int.range(from: 1, to: count + 1, with: [], run: list.prepend)
  |> list.reverse
}

fn at_once(jobs: List(fn() -> a)) -> List(a) {
  let inbox: Subject(a) = process.new_subject()
  list.each(jobs, fn(job) { process.spawn(fn() { process.send(inbox, job()) }) })
  list.map(jobs, fn(_) {
    let assert Ok(value) = process.receive(inbox, within: 20_000)
    value
  })
}

fn calls(inbox: Subject(String)) -> List(String) {
  case process.receive(inbox, within: 0) {
    Ok(call) -> [call, ..calls(inbox)]
    Error(Nil) -> []
  }
}

fn allowed_route() -> models.Route {
  let assert Ok(route) =
    models.route(
      name: "model-a",
      price_version: "v1",
      input_price: 500_000,
      output_price: 2_000_000,
      max_output_tokens: 100,
    )
  route
}

fn maximum(route: models.Route) -> Int {
  domain.maximum_micro(route, input)
}

fn answer() -> models.Answer {
  models.Answer(
    model: "model-a",
    output: "hi",
    input_tokens: 5,
    output_tokens: 7,
  )
}

fn scripted(
  inbox: Subject(String),
  reply: Result(models.Answer, models.Interrupted),
) -> models.Provider {
  models.provider(fn(_request) {
    process.send(inbox, "send")
    reply
  })
}

fn budget_of(
  db: pog.Connection,
  account: String,
  period: String,
) -> Option(usage.Budget) {
  let assert Ok(found) = usage.budget(db, account: account, period: period)
  found
}

fn drift_of(db: pog.Connection, account: String) -> List(usage.Drift) {
  let assert Ok(drift) = usage.drift(db)
  list.filter(drift, fn(entry) { entry.account == account })
}

fn complete(
  meter: models.Meter,
  provider: models.Provider,
  route: models.Route,
  request_id: String,
  account: String,
  turn_id: String,
) -> Result(models.Completion, models.Refusal) {
  models.complete(
    meter,
    provider,
    route,
    request_id: request_id,
    turn_id: turn_id,
    account: account,
    period: period,
    route: "model-a",
    input: input,
    turn_limit_micro: turn_limit_micro,
    turn_request_limit: turn_request_limit,
  )
}

pub fn quota_exhausted_before_transport_test() {
  use db <- with_db
  let store = usage.postgres(db)
  let meter = models.meter(store)
  let route = allowed_route()
  let account = fresh("a")
  let limit_micro = maximum(route) - 1
  assert usage.set_budget(
      store,
      account: account,
      period: period,
      limit_micro: limit_micro,
    )
    == Ok(Nil)
  let inbox: Subject(String) = process.new_subject()
  let provider = scripted(inbox, Ok(answer()))
  assert complete(meter, provider, route, fresh("r"), account, fresh("t"))
    == Error(models.BudgetExhausted)
  assert calls(inbox) == []
  assert budget_of(db, account, period)
    == Some(usage.Budget(
      limit_micro: limit_micro,
      reserved_micro: 0,
      settled_micro: 0,
    ))
  assert drift_of(db, account) == []
}

pub fn transport_failure_provisional_test() {
  use db <- with_db
  let store = usage.postgres(db)
  let meter = models.meter(store)
  let route = allowed_route()
  let account = fresh("a")
  let limit_micro = 10 * maximum(route)
  let id = fresh("r")
  let turn = fresh("t")
  assert usage.set_budget(
      store,
      account: account,
      period: period,
      limit_micro: limit_micro,
    )
    == Ok(Nil)
  let inbox: Subject(String) = process.new_subject()
  let provider = scripted(inbox, Error(models.Interrupted(code: "timeout")))
  assert complete(meter, provider, route, id, account, turn)
    == Error(models.OutcomeUnknown(code: "timeout"))
  assert budget_of(db, account, period)
    == Some(usage.Budget(
      limit_micro: limit_micro,
      reserved_micro: maximum(route),
      settled_micro: 0,
    ))
  assert complete(meter, provider, route, id, account, turn)
    == Error(models.AlreadyRequested)
  assert calls(inbox) == ["send"]
}

pub fn answer_with_usage_is_charged_test() {
  use db <- with_db
  let store = usage.postgres(db)
  let meter = models.meter(store)
  let route = allowed_route()
  let account = fresh("a")
  let limit_micro = 10 * maximum(route)
  assert usage.set_budget(
      store,
      account: account,
      period: period,
      limit_micro: limit_micro,
    )
    == Ok(Nil)
  let inbox: Subject(String) = process.new_subject()
  let provider = scripted(inbox, Ok(answer()))
  let expected = domain.cost_micro(route, 5, 7)
  assert complete(meter, provider, route, fresh("r"), account, fresh("t"))
    == Ok(models.Completion(
      model: "model-a",
      output: "hi",
      billing: models.Charged(cost_micro: expected),
    ))
  assert budget_of(db, account, period)
    == Some(usage.Budget(
      limit_micro: limit_micro,
      reserved_micro: 0,
      settled_micro: expected,
    ))
  assert calls(inbox) == ["send"]
  assert drift_of(db, account) == []
}

pub fn equal_requests_send_once_test() {
  use db <- with_db
  let store = usage.postgres(db)
  let meter = models.meter(store)
  let route = allowed_route()
  let account = fresh("a")
  let limit_micro = 10 * maximum(route)
  let id = fresh("r")
  let turn = fresh("t")
  let expected = domain.cost_micro(route, 5, 7)
  assert usage.set_budget(
      store,
      account: account,
      period: period,
      limit_micro: limit_micro,
    )
    == Ok(Nil)
  let inbox: Subject(String) = process.new_subject()
  let provider = scripted(inbox, Ok(answer()))
  let jobs =
    numbers(20)
    |> list.map(fn(_) {
      fn() { complete(meter, provider, route, id, account, turn) }
    })
  let results = at_once(jobs)
  assert list.count(results, fn(result) {
      result
      == Ok(models.Completion(
        model: "model-a",
        output: "hi",
        billing: models.Charged(cost_micro: expected),
      ))
    })
    == 1
  assert list.count(results, fn(result) {
      result == Error(models.AlreadyRequested)
    })
    == 19
  assert calls(inbox) == ["send"]
  assert budget_of(db, account, period)
    == Some(usage.Budget(
      limit_micro: limit_micro,
      reserved_micro: 0,
      settled_micro: expected,
    ))
}

pub fn only_five_of_twenty_different_requests_fit_test() {
  use db <- with_db
  let store = usage.postgres(db)
  let meter = models.meter(store)
  let route = allowed_route()
  let account = fresh("a")
  let limit_micro = 5 * maximum(route)
  assert usage.set_budget(
      store,
      account: account,
      period: period,
      limit_micro: limit_micro,
    )
    == Ok(Nil)
  let inbox: Subject(String) = process.new_subject()
  let provider = scripted(inbox, Error(models.Interrupted(code: "timeout")))
  let jobs =
    numbers(20)
    |> list.map(fn(_) {
      fn() { complete(meter, provider, route, fresh("r"), account, fresh("t")) }
    })
  let results = at_once(jobs)
  assert list.count(results, fn(result) {
      result == Error(models.OutcomeUnknown(code: "timeout"))
    })
    == 5
  assert list.count(results, fn(result) {
      result == Error(models.BudgetExhausted)
    })
    == 15
  assert list.length(calls(inbox)) == 5
  assert budget_of(db, account, period)
    == Some(usage.Budget(
      limit_micro: limit_micro,
      reserved_micro: limit_micro,
      settled_micro: 0,
    ))
  assert drift_of(db, account) == []
}

/// An interrupted request may have been paid, so it still counts.
pub fn a_turn_without_requests_left_sends_nothing_test() {
  use db <- with_db
  let store = usage.postgres(db)
  let meter = models.meter(store)
  let route = allowed_route()
  let account = fresh("a")
  let turn = fresh("t")
  assert usage.set_budget(
      store,
      account: account,
      period: period,
      limit_micro: 10 * maximum(route),
    )
    == Ok(Nil)
  let inbox: Subject(String) = process.new_subject()
  let interrupted = scripted(inbox, Error(models.Interrupted(code: "timeout")))
  assert complete(meter, interrupted, route, fresh("r"), account, turn)
    == Error(models.OutcomeUnknown(code: "timeout"))
  let provider = scripted(inbox, Ok(answer()))
  let assert Ok(_) = complete(meter, provider, route, fresh("r"), account, turn)
  assert complete(meter, provider, route, fresh("r"), account, turn)
    == Error(models.TurnRequestsExhausted)
  assert calls(inbox) == ["send", "send"]
}
