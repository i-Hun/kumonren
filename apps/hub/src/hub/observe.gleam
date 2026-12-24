//// What the hub tells the operator. Turns and money come from the database at
//// each request, so every hub says the same and a restart loses nothing. Only
//// the errors of the model are counted here.

import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import metrics.{type Family, type Tally, Counter, Family, Gauge, Sample}
import pog
import sessions
import usage

/// A request to the model that did not go well.
pub type ModelError {
  /// Nobody knows whether the provider answered; the turn got no answer.
  OutcomeUnknown
  /// An interrupted request that was sent again.
  Repeated
  /// Another model than the allowed one answered.
  Mismatch
}

const errors = [OutcomeUnknown, Repeated, Mismatch]

fn word(error: ModelError) -> String {
  case error {
    OutcomeUnknown -> "outcome_unknown"
    Repeated -> "repeated"
    Mismatch -> "model_mismatch"
  }
}

pub fn count(tally: Tally, error: ModelError, times: Int) -> Nil {
  metrics.add(tally, word(error), times)
}

/// The hub cannot work without its database.
pub fn ready(db: pog.Connection) -> Bool {
  result.is_ok(sessions.reachable(db))
}

pub fn families(
  db: pog.Connection,
  account account: String,
  period period: String,
  counted counted: Dict(String, Int),
) -> List(Family) {
  let database = case sessions.load(db) {
    Ok(load) -> [up(1), ..turns(load)]
    Error(_) -> [up(0)]
  }
  let budget = case usage.budget(db, account:, period:) {
    Ok(Some(budget)) -> [
      money("limit", "What may be spent.", budget.limit_micro),
      money("spent", "Cost of settled requests.", budget.settled_micro),
      money(
        "reserved",
        "Held for requests without a price yet.",
        budget.reserved_micro,
      ),
    ]
    Ok(None) | Error(_) -> []
  }
  let model =
    Family(
      "kumoren_model_errors_total",
      "Requests to the model that did not go well.",
      Counter,
      {
        use error <- list.map(errors)
        Sample([#("kind", word(error))], metrics.value(counted, word(error)))
      },
    )
  list.flatten([database, budget, [model]])
}

fn up(value: Int) -> Family {
  metrics.single(
    "kumoren_database_up",
    "Whether the database answers.",
    Gauge,
    value,
  )
}

fn turns(load: sessions.Load) -> List(Family) {
  let states = [
    #("queued", load.queued),
    #("running", load.claimed),
    #("waiting", load.waiting),
    #("done", load.done),
    #("failed", load.failed),
    #("stopped", load.stopped),
  ]
  [
    Family("kumoren_turns", "Turns in the database by state.", Gauge, {
      use #(state, count) <- list.map(states)
      Sample([#("state", state)], count)
    }),
    metrics.single(
      "kumoren_turn_queue_age_seconds",
      "How long the oldest queued turn has waited for an engine.",
      Gauge,
      load.queue_age_seconds,
    ),
  ]
}

fn money(name: String, help: String, micro: Int) -> Family {
  metrics.single("kumoren_budget_" <> name <> "_microusd", help, Gauge, micro)
}
