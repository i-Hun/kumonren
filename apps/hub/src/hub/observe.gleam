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
pub fn ready(database: pog.Connection) -> Bool {
  result.is_ok(sessions.measures.reachable(database))
}

pub fn families(
  database: pog.Connection,
  account account: String,
  period period: String,
  sandboxes sandboxes: sessions.Sandboxes,
  turns_per_person turns_per_person: Int,
  counted counted: Dict(String, Int),
) -> List(Family) {
  // A database that did not answer is not asked again: a second wait would take
  // the scrape past the time Prometheus gives it.
  let stored = case
    sessions.measures.load(database, sandboxes, turns_per_person)
  {
    Ok(load) ->
      list.flatten([[up(1)], turns(load), budget(database, account, period)])
    Error(_) -> [up(0)]
  }
  let model =
    Family(
      "kumonren_model_errors_total",
      "Requests to the model that did not go well.",
      Counter,
      {
        use error <- list.map(errors)
        Sample([#("kind", word(error))], metrics.value(counted, word(error)))
      },
    )
  list.append(stored, [model])
}

/// Nothing for a period without a budget.
fn budget(
  database: pog.Connection,
  account: String,
  period: String,
) -> List(Family) {
  case usage.budget(database, account:, period:) {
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
}

fn up(value: Int) -> Family {
  metrics.single(
    "kumonren_database_up",
    "Whether the database answers.",
    Gauge,
    value,
  )
}

fn turns(load: sessions.Load) -> List(Family) {
  [
    by_state("kumonren_turns", "Running turns by state.", [
      #("queued", load.queued),
      #("running", load.claimed),
      #("waiting", load.waiting),
      #("blocked", load.blocked),
    ]),
    by_state(
      "kumonren_turns_finished_recent",
      "Turns that ended in the last 15 minutes.",
      [
        #("done", load.done),
        #("failed", load.failed),
        #("stopped", load.stopped),
      ],
    ),
    metrics.single(
      "kumonren_turn_queue_age_seconds",
      "How long the oldest queued turn has waited for an engine.",
      Gauge,
      load.queue_age_seconds,
    ),
  ]
}

fn by_state(
  name: String,
  help: String,
  states: List(#(String, Int)),
) -> Family {
  Family(name, help, Gauge, {
    use #(state, count) <- list.map(states)
    Sample([#("state", state)], count)
  })
}

fn money(name: String, help: String, micro: Int) -> Family {
  metrics.single("kumonren_budget_" <> name <> "_microusd", help, Gauge, micro)
}
