//// What the operator sees of a hub: probes, values from the database and the
//// errors of the model.

import gleam/dict
import gleam/erlang/process
import gleam/http
import gleam/option.{None, Some}
import gleam/string
import hub/context.{type Context, Context}
import hub/observe
import hub/schema
import hub/support
import metrics
import models
import sessions
import wisp/simulate

fn get(context: Context, path: String) -> Int {
  support.send(context, simulate.request(http.Get, path)).0
}

fn text(context: Context) -> String {
  observe.families(
    context.database,
    account: context.account,
    period: context.period,
    sandboxes: sessions.with_sandboxes,
    turns_per_person: sessions.turns_per_person,
    counted: dict.from_list([#("outcome_unknown", 3)]),
  )
  |> metrics.render
}

pub fn without_a_database_the_hub_is_alive_but_not_ready_test() -> Nil {
  use nowhere <- support.nowhere
  let context = context.build(nowhere, support.configuration(), None)
  assert get(context, "/healthz") == 200
  assert !schema.ready(context.database, ended: fn(why) { panic as why })
  // Nobody outside the cluster asks the hub whether its database answers.
  assert get(context, "/readyz") == 404
  let text = text(context)
  assert string.contains(text, "\nkumonren_database_up 0\n")
  // Nothing old or made up stands in for what the database would say.
  assert !string.contains(text, "kumonren_turns{")
  assert !string.contains(text, "kumonren_budget_")
}

pub fn a_waiting_turn_and_the_money_are_read_from_the_database_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let session = support.fresh("s")
  let assert #(202, _) = support.message(context, session, "hello")
  assert schema.ready(context.database, ended: fn(why) { panic as why })
  let text = text(context)
  assert string.contains(text, "\nkumonren_database_up 1\n")
  assert string.contains(text, "kumonren_turns{state=\"queued\"} 1\n")
  assert string.contains(text, "kumonren_turns{state=\"blocked\"} ")
  assert string.contains(
    text,
    "kumonren_turns_finished_recent{state=\"done\"} ",
  )
  assert !string.contains(text, "kumonren_turns{state=\"done\"}")
  assert string.contains(text, "in the last 15 minutes")
  assert string.contains(text, "\nkumonren_turn_queue_age_seconds ")
  assert string.contains(text, "\nkumonren_budget_limit_microusd 1000000000\n")
  assert string.contains(
    text,
    "kumonren_model_errors_total{kind=\"outcome_unknown\"} 3\n",
  )
  // No label carries a session, a person or a turn.
  assert !string.contains(text, session)
  support.drain(context)
}

pub fn an_interrupted_model_request_is_counted_test() -> Nil {
  let interrupted =
    models.provider(fn(_) {
      Error(models.Interrupted(failure: models.Lost("timeout")))
    })
  use database <- support.with_database
  let counted = process.new_subject()
  let context =
    Context(
      ..support.hub(database, Some(interrupted)),
      model_failed: fn(error, times) { process.send(counted, #(error, times)) },
    )
  let turn = support.claimed(context, support.fresh("s"))
  let assert #(502, _) =
    support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "m",
      support.model_body(support.model),
    )
  let assert Ok(#(observe.OutcomeUnknown, 1)) = process.receive(counted, 0)
  Nil
}
