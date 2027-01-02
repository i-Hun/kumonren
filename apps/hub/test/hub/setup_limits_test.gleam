//// A limit that the operator wrote holds over a saved model.

import gleam/dict
import gleam/erlang/process
import gleam/http.{Get}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/context
import hub/router
import hub/setup/draft
import hub/setup/environment
import hub/setup/flow
import hub/setup_support
import hub/support
import pog
import wisp/simulate

const budget = "KUMONREN_BUDGET_MICRO"

const requests = "KUMONREN_TURN_REQUEST_LIMIT"

const turn = "KUMONREN_TURN_LIMIT_MICRO"

fn operator(
  budget_micro: String,
  request_limit: String,
) -> fn(String) -> Option(String) {
  environment.over(
    dict.from_list([#(budget, budget_micro), #(requests, request_limit)]),
    setup_support.settings(),
  )
}

/// What is saved goes to the subject: the names that go and the values.
fn setup(
  environment: fn(String) -> Option(String),
  stored: List(#(String, String)),
  saved: process.Subject(#(List(String), List(#(String, String)))),
) -> flow.Setup {
  flow.Setup(
    environment:,
    load: fn() { Ok(flow.Stored(dict.from_list(stored), [], 1, 1)) },
    store_checked: fn(_, replaced, values) {
      process.send(saved, #(replaced, values))
      Ok(2)
    },
    probe: fn(_) { Ok(Nil) },
    probe_langfuse: fn(_) { panic as "not a Langfuse check" },
    restart: fn() { Nil },
  )
}

fn wanted(numbers: List(#(String, Option(Int)))) -> draft.Model {
  draft.Model(
    url: "https://models.example.com/v1",
    model: "m-new",
    key: Some("sk-new"),
    profile: None,
    numbers: [
      #("input_price", Some(1_000_000)),
      #("output_price", Some(1_000_000)),
      ..numbers
    ],
  )
}

pub fn a_limit_changed_in_the_environment_holds_after_a_save_test() -> Nil {
  let saved = process.new_subject()
  let setup = setup(operator("1000000000", "50"), [], saved)
  assert flow.save_model(
      setup,
      wanted([#("budget_micro", Some(1_000_000_000))]),
    )
    == Ok(2)
  let assert Ok(#(replaced, values)) = process.receive(saved, 0)
  // An amount of the environment is not kept beside it, nor an older save.
  assert list.contains(replaced, budget)
  assert list.key_find(values, budget) == Error(Nil)
  use #(budget_micro, request_limit) <- list.each([
    #("500000000", "20"),
    #("2000000000", "80"),
  ])
  let assert Ok(found) =
    environment.use_stored(
      operator(budget_micro, request_limit),
      dict.from_list(values),
      fn() { Nil },
    )
  assert found.model == "m-new"
  assert string.inspect(found.budget_micro) == budget_micro
  assert string.inspect(found.turn_request_limit) == request_limit
}

/// An earlier release stored both with each model.
pub fn stored_limits_never_loosen_those_of_the_environment_test() -> Nil {
  let stored = dict.from_list([#(budget, "1000000000000"), #(requests, "1000")])
  let effective = environment.effective(stored, operator("20000000", "12"))
  assert effective(budget) == Some("20000000")
  assert effective(requests) == Some("12")
}

pub fn a_lower_budget_may_be_saved_and_a_higher_one_is_refused_test() -> Nil {
  let saved = process.new_subject()
  let environment = operator("1000000000", "50")
  let setup = setup(environment, [], saved)
  assert flow.save_model(
      setup,
      wanted([#("budget_micro", Some(1_000_000_001))]),
    )
    == Error(flow.Invalid(budget))
  assert process.receive(saved, 0) == Error(Nil)
  assert flow.save_model(setup, wanted([#("budget_micro", Some(900_000_000))]))
    == Ok(2)
  let assert Ok(#(replaced, values)) = process.receive(saved, 0)
  assert !list.contains(replaced, budget)
  assert environment.effective(dict.from_list(values), environment)(budget)
    == Some("900000000")
}

/// An earlier release stored the limit of a turn with each model too.
pub fn a_turn_limit_of_the_environment_holds_over_a_saved_one_test() -> Nil {
  let under = fn(limit, stored) {
    let get =
      environment.over(dict.from_list([#(turn, limit)]), operator("9", "9"))
    environment.effective(dict.from_list([#(turn, stored)]), get)(turn)
  }
  assert under("2000000", "90000000") == Some("2000000")
  assert under("2000000", "") == Some("2000000")
  assert under("2000000", "1000000") == Some("1000000")
  // Without a limit there, the saved one holds.
  assert under("", "1000000") == Some("1000000")
}

pub fn a_turn_limit_is_saved_only_below_that_of_the_environment_test() -> Nil {
  let saved = process.new_subject()
  let get =
    environment.over(
      dict.from_list([#(turn, "2000000")]),
      operator("1000000000", "50"),
    )
  let save = fn(limit) {
    flow.save_model(
      setup(get, [], saved),
      wanted([#("turn_limit_micro", limit)]),
    )
  }
  assert save(Some(2_000_001)) == Error(flow.Invalid(turn))
  assert save(None) == Error(flow.Invalid(turn))
  assert process.receive(saved, 0) == Error(Nil)
  assert save(Some(2_000_000)) == Ok(2)
  let assert Ok(#(replaced, values)) = process.receive(saved, 0)
  assert list.contains(replaced, turn)
  assert list.key_find(values, turn) == Error(Nil)
}

pub fn the_page_reads_which_budget_holds_and_what_allows_it_test() -> Nil {
  let setup =
    setup(
      operator("20000000", "50"),
      [#(budget, "30000000")],
      process.new_subject(),
    )
  let database = pog.named_connection(process.new_name("no_limits_database"))
  let hub =
    context.Context(
      ..context.build(database, support.configuration(), None),
      record: fn(_) { Ok(Nil) },
      refused_before: fn(_, _, _) { Ok(False) },
      kept_providers: fn() { Ok([]) },
    )
  let response =
    simulate.request(Get, "/api/v1/setup")
    |> simulate.header("authorization", "Bearer " <> support.access_token)
    |> router.handle(setup_support.with_setup(hub, setup))
  assert response.status == 200
  let body = simulate.read_body(response)
  assert string.contains(body, "\"budget_micro\":20000000,")
  assert string.contains(body, "\"budget_limit_micro\":20000000")
}
