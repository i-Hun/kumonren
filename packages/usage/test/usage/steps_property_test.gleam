//// Random steps of one turn on a real PostgreSQL. The steps come in any order
//// and repeat, as they do when a caller stops at any point and starts again.
//// After every step the counters must equal a plain model of the turn.

import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{Some}
import gleam/result
import pog
import qcheck.{type Generator}
import usage
import usage/database

const period = "2026-12"

type Step {
  Reserve(request: Int, maximum: Int)
  MarkSent(request: Int)
  Settle(request: Int, cost: Int)
  Release(request: Int)
  Refund(request: Int)
}

type Limits {
  Limits(budget: Int, turn: Int, requests: Int)
}

type State {
  Reserved
  Sent
  Settled(cost: Int)
  Released
  Refunded
}

type Known {
  Known(maximum: Int, state: State)
}

type Model =
  Dict(Int, Known)

type Answer =
  Result(usage.Outcome, usage.Refusal)

fn limits() -> Generator(Limits) {
  use budget, turn, requests <- qcheck.map3(
    qcheck.bounded_int(100, 500),
    qcheck.bounded_int(100, 500),
    qcheck.bounded_int(1, 4),
  )
  Limits(budget:, turn:, requests:)
}

/// Few requests and few amounts, so that steps meet and equal steps repeat. A
/// cost may be above the maximum.
fn step() -> Generator(Step) {
  let request = qcheck.bounded_int(1, 6)
  let amount = qcheck.map(qcheck.bounded_int(1, 5), int.multiply(_, 30))
  qcheck.from_generators(qcheck.map2(request, amount, Reserve), [
    qcheck.map(request, MarkSent),
    qcheck.map2(request, amount, Settle),
    qcheck.map(request, Release),
    qcheck.map(request, Refund),
  ])
}

/// EUnit reads this tuple as a test with its own time limit, in seconds. The
/// property makes thousands of queries, and the common limit is short on a busy
/// computer.
pub type Timed {
  Timeout(seconds: Int, run: fn() -> Nil)
}

/// The `_` at the end tells EUnit that the function returns a test.
pub fn counters_equal_the_model_after_every_step_test_() -> Timed {
  use <- Timeout(60)
  use database <- database.with_db
  let config =
    qcheck.default_config()
    |> qcheck.with_test_count(40)
    |> qcheck.with_seed(qcheck.seed(50))
  let steps = qcheck.generic_list(step(), qcheck.bounded_int(1, 40))
  use #(limits, steps) <- qcheck.run(config, qcheck.tuple2(limits(), steps))
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let turn = database.fresh("t")
  let prefix = database.fresh("r") <> "-"
  assert usage.set_budget(store, account:, period:, limit_micro: limits.budget)
    == Ok(Nil)
  list.fold(steps, dict.new(), fn(model, step) {
    let answer = run(store, step, prefix, turn, account, limits)
    let model = follow(model, step, answer, limits)
    check(database, model, account, turn, limits)
    model
  })
  Nil
}

fn run(
  store: usage.Store,
  step: Step,
  prefix: String,
  turn: String,
  account: String,
  limits: Limits,
) -> Answer {
  let id = prefix <> int.to_string(step.request)
  case step {
    Reserve(maximum:, ..) ->
      database.reserve_counted(
        store,
        id,
        turn,
        account,
        period,
        maximum,
        limits.turn,
        limits.requests,
      )
    MarkSent(_) -> database.mark_sent(store, id) |> result.replace(usage.Done)
    Settle(cost:, ..) -> database.settle(store, id, cost)
    Release(_) -> database.release(store, id)
    Refund(_) -> database.refund(store, id)
  }
}

/// The model after the step. It knows every answer but one: whether a new
/// request fits. An admitted one is checked by `check`, a refused one here.
fn follow(model: Model, step: Step, answer: Answer, limits: Limits) -> Model {
  let same = fn(expected: Answer) {
    assert answer == expected
    model
  }
  let move = fn(known: Known, state: State) {
    assert answer == Ok(usage.Done)
    dict.insert(model, step.request, Known(..known, state:))
  }
  case step, dict.get(model, step.request) {
    Reserve(maximum:, ..), Error(Nil) ->
      case answer {
        Ok(usage.Done) ->
          dict.insert(model, step.request, Known(maximum:, state: Reserved))
        Ok(usage.Repeated) | Error(_) -> {
          let used = settled(model) + held(model)
          let reached = case answer {
            Error(usage.BudgetExhausted) -> used + maximum > limits.budget
            Error(usage.TurnLimitReached) -> used + maximum > limits.turn
            Error(usage.TurnRequestsExhausted) -> live(model) >= limits.requests
            Ok(_)
            | Error(usage.Invalid(_))
            | Error(usage.UnknownBudget)
            | Error(usage.LimitReached(_))
            | Error(usage.RequestIdReused)
            | Error(usage.UnknownRequest)
            | Error(usage.NotSent)
            | Error(usage.AlreadySent)
            | Error(usage.AlreadySettled)
            | Error(usage.AlreadyReleased)
            | Error(usage.SettledDifferently)
            | Error(usage.TryAgain)
            | Error(usage.Failed(_)) -> False
          }
          assert reached
          model
        }
      }
    Reserve(maximum:, ..), Ok(known) if maximum == known.maximum ->
      same(Ok(usage.Repeated))
    Reserve(..), Ok(Known(..)) -> same(Error(usage.RequestIdReused))
    MarkSent(_), Error(Nil)
    | Settle(..), Error(Nil)
    | Release(_), Error(Nil)
    | Refund(_), Error(Nil)
    -> same(Error(usage.UnknownRequest))

    MarkSent(_), Ok(Known(state: Reserved, ..) as known) -> move(known, Sent)
    Release(_), Ok(Known(state: Reserved, ..) as known) -> move(known, Released)
    Settle(..), Ok(Known(state: Reserved, ..))
    | Refund(_), Ok(Known(state: Reserved, ..))
    -> same(Error(usage.NotSent))

    Settle(cost:, ..), Ok(Known(state: Sent, ..) as known) ->
      move(known, Settled(cost:))
    Refund(_), Ok(Known(state: Sent, ..) as known) -> move(known, Refunded)
    MarkSent(_), Ok(Known(state: Sent, ..))
    | Release(_), Ok(Known(state: Sent, ..))
    -> same(Error(usage.AlreadySent))

    Settle(cost:, ..), Ok(Known(state: Settled(cost: stored), ..))
      if cost == stored
    -> same(Ok(usage.Repeated))
    Settle(..), Ok(Known(state: Settled(_), ..)) ->
      same(Error(usage.SettledDifferently))
    MarkSent(_), Ok(Known(state: Settled(_), ..))
    | Release(_), Ok(Known(state: Settled(_), ..))
    | Refund(_), Ok(Known(state: Settled(_), ..))
    -> same(Error(usage.AlreadySettled))

    Release(_), Ok(Known(state: Released, ..))
    | Release(_), Ok(Known(state: Refunded, ..))
    | Refund(_), Ok(Known(state: Released, ..))
    | Refund(_), Ok(Known(state: Refunded, ..))
    -> same(Ok(usage.Repeated))
    MarkSent(_), Ok(Known(state: Released, ..))
    | MarkSent(_), Ok(Known(state: Refunded, ..))
    | Settle(..), Ok(Known(state: Released, ..))
    | Settle(..), Ok(Known(state: Refunded, ..))
    -> same(Error(usage.AlreadyReleased))
  }
}

fn check(
  database: pog.Connection,
  model: Model,
  account: String,
  turn: String,
  limits: Limits,
) -> Nil {
  let settled_micro = settled(model)
  let held_micro = held(model)
  assert database.drift_for(database, account) == []
  assert database.budget(database, account, period)
    == Some(usage.Budget(
      limit_micro: limits.budget,
      reserved_micro: held_micro,
      settled_micro:,
    ))
  let assert Ok(costs) = usage.turn_costs(database, ["no-such-turn", turn])
  let cost = case dict.is_empty(model) {
    True -> []
    False -> [#(turn, usage.TurnCost(settled_micro:, held_micro:))]
  }
  assert costs == cost
  assert usage.turn_used(database, turn, "")
    == Ok(#(settled_micro + held_micro, live(model)))
  assert live(model) <= limits.requests
  // Only a cost above its maximum can take the turn over its limit.
  let within_maximum =
    list.all(dict.values(model), fn(known) {
      case known.state {
        Settled(cost:) -> cost <= known.maximum
        Reserved | Sent | Released | Refunded -> True
      }
    })
  assert !within_maximum || settled_micro + held_micro <= limits.turn
}

fn settled(model: Model) -> Int {
  use total, _, known <- dict.fold(model, 0)
  case known.state {
    Settled(cost:) -> total + cost
    Reserved | Sent | Released | Refunded -> total
  }
}

fn held(model: Model) -> Int {
  use total, _, known <- dict.fold(model, 0)
  case known.state {
    Reserved | Sent -> total + known.maximum
    Settled(_) | Released | Refunded -> total
  }
}

/// A refunded request was made, so it still takes one of the turn.
fn live(model: Model) -> Int {
  list.count(dict.values(model), fn(known) { known.state != Released })
}
