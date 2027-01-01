//// The person's choice of the model that reads facts for their wiki, with a
//// real inbox, collector and meter. Both providers are synthetic.

import exception
import gleam/erlang/process.{type Subject}
import gleam/http.{Get}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support.{type Browser} as session
import hub/company_people
import hub/context.{type Context, Context}
import hub/model_choice_test
import hub/model_setting
import hub/support
import hub/team_board_support as board
import hub/video_support
import hub/wiki_collector
import hub/wiki_queue_support as queue
import hub/wiki_route
import models
import pog
import storage
import task_models
import usage_requests
import wiki
import wiki_collection

const said = "Atlas ships Friday."

const studio = "studio"

type World {
  World(
    hub: Context,
    browser: Browser,
    person: String,
    operator: Subject(String),
    chosen: Subject(String),
  )
}

/// Reports each send, finds the one fact and answers under the given name.
fn provider(sends: Subject(String), answering: String) -> models.Provider {
  models.provider(fn(request) {
    process.send(sends, request.request_id)
    let content =
      "{\"facts\":[{\"kind\":\"project\",\"title\":\"Atlas\",\"text\":\""
      <> said
      <> "\",\"topic\":\"deadline\"}]}"
    Ok(models.Answer(
      model: answering,
      output: json.object([
        #("content", json.string(content)),
        #("tool_calls", json.preprocessed_array([])),
      ])
        |> json.to_string,
      input_tokens: 81,
      output_tokens: 20,
      cached_input_tokens: 0,
      cache_write_tokens: 0,
    ))
  })
}

/// The hub with a second model, as two settings of the operator give it.
fn with_studio(hub: Context, chosen: Subject(String)) -> Context {
  let assert [model] = model_choice_test.settings().additional_models
  let model =
    model_setting.Model(
      ..model,
      provider: provider(chosen, studio),
      // Room for the sends of an outage.
      turn_limit_micro: 1_000_000,
      turn_request_limit: 12,
    )
  Context(..hub, additional_models: [model])
}

fn world(run: fn(World) -> Nil) -> Nil {
  use database <- support.with_database
  queue.only_this_test(database)
  let operator = process.new_subject()
  let chosen = process.new_subject()
  let hub = support.hub(database, Some(provider(operator, support.model)))
  let #(hub, browser, person) =
    session.company(with_studio(hub, chosen), "Private reader")
  let switches = fn(on) {
    let assert Ok(Nil) = wiki.switch(database, "installation", on)
    let assert Ok(Nil) = wiki.switch(database, "personal/" <> person, on)
    Nil
  }
  switches(True)
  use <- exception.defer(fn() { switches(False) })
  run(World(hub, browser, person, operator, chosen))
}

fn say(world: World) -> Nil {
  let message =
    session.message(world.browser, support.fresh("facts"), said)
    |> session.with_key(world.browser.form_key)
  let assert #(202, _) = support.send(world.hub, message)
  Nil
}

fn choose(world: World, model: String) -> Nil {
  let assert Ok(_) =
    task_models.configure_purpose(
      world.hub.database,
      "person/" <> world.person,
      wiki_route.kind,
      Some(model),
      support.fresh("setting"),
    )
  Nil
}

fn settings(world: World) -> String {
  let assert #(200, body) =
    support.send(
      world.hub,
      session.ask(world.browser, Get, "/api/v1/model-purposes"),
    )
  body
}

/// A claim hides an item for some minutes. Let them pass.
fn later(world: World) -> Nil {
  let assert Ok(_) =
    pog.query(
      "update wiki.evidence set available_at = clock_timestamp() where scope = $1",
    )
    |> pog.parameter(pog.text("personal/" <> world.person))
    |> pog.execute(world.hub.database)
  Nil
}

pub fn the_chosen_model_reads_the_facts_and_its_cost_is_shown_test() -> Nil {
  use world <- world
  assert string.contains(
    settings(world),
    "\"purpose\":\"extraction\",\"model\":null,\"effective_model\":\"synthetic-model\",\"source\":\"operator\"",
  )
  let put =
    support.post("/api/v1/model-purposes", "", support.fresh("choose"), [
      #("purpose", json.string("extraction")),
      #("model", json.string(studio)),
    ])
    |> session.with_cookie(world.browser.cookie)
    |> session.with_key(world.browser.form_key)
  let assert #(200, _) = support.send(world.hub, put)
  say(world)
  assert wiki_collector.pass(world.hub) == Ok(1)
  assert support.count(world.chosen) == 1
  assert support.count(world.operator) == 0
  let assert Ok([paid]) =
    usage_requests.operations(world.hub.database, "person/" <> world.person)
  assert paid.purpose == "extraction"
  assert paid.source == "extraction"
  assert paid.model == studio
  assert paid.actual_model == Some(studio)
  let assert Some(_) = paid.cost_micro
  // The conversation itself stays on its own model.
  assert string.contains(
    settings(world),
    "\"purpose\":\"chat\",\"model\":null,",
  )
}

pub fn a_choice_of_one_person_does_not_route_another_test() -> Nil {
  use world <- world
  choose(world, studio)
  let #(hub, browser, person) = session.company(world.hub, "Another reader")
  let assert Ok(Nil) = wiki.switch(hub.database, "personal/" <> person, True)
  use <- exception.defer(fn() {
    let assert Ok(Nil) = wiki.switch(hub.database, "personal/" <> person, False)
  })
  say(World(..world, hub:, browser:, person:))
  assert wiki_collector.pass(hub) == Ok(1)
  assert support.count(world.operator) == 1
  assert support.count(world.chosen) == 0
}

pub fn an_unavailable_choice_waits_and_nothing_answers_for_it_test() -> Nil {
  use world <- world
  choose(world, "retired")
  say(world)
  assert wiki_collector.pass(world.hub) == Ok(0)
  assert support.count(world.operator) == 0
  assert support.count(world.chosen) == 0
  assert string.contains(
    settings(world),
    "\"purpose\":\"extraction\",\"model\":\"retired\"",
  )
  // The text is still there for the model that the person chooses next.
  choose(world, studio)
  later(world)
  assert wiki_collector.pass(world.hub) == Ok(1)
  assert support.count(world.chosen) == 1
  assert support.count(world.operator) == 0
}

pub fn an_answer_under_another_name_gives_no_fact_test() -> Nil {
  use world <- world
  let assert [model] = world.hub.additional_models
  let other =
    model_setting.Model(..model, provider: provider(world.chosen, "other"))
  choose(world, studio)
  say(world)
  assert wiki_collector.pass(Context(..world.hub, additional_models: [other]))
    == Ok(0)
  assert support.count(world.chosen) == 1
  assert support.count(world.operator) == 0
}

/// The chosen model reports each send and fails it as `failing` says.
fn down(world: World, failing: fn(String) -> models.Failure) -> Context {
  let assert [model] = world.hub.additional_models
  let provider =
    models.provider(fn(request) {
      process.send(world.chosen, request.request_id)
      Error(models.Interrupted(failure: failing(request.request_id)))
    })
  Context(..world.hub, additional_models: [
    model_setting.Model(..model, provider:),
  ])
}

fn overloaded(_: String) -> models.Failure {
  models.Refused(503, models.NotAsked)
}

/// Lets the lease of the item end and its unanswered sends be passed over.
fn much_later(world: World, key: String) -> Nil {
  later(world)
  video_support.sent_before(world.hub.database, key, 3_600_000)
}

fn wait_through_two_refused_passes(world: World) -> String {
  choose(world, studio)
  say(world)
  assert wiki_collector.pass(down(world, overloaded))
    == Error(storage.Unavailable)
  let assert Ok(key) = process.receive(world.chosen, within: 0)
  assert support.count(world.chosen) == 2
  much_later(world, key)
  assert wiki_collector.pass(down(world, overloaded))
    == Error(storage.Unavailable)
  assert support.count(world.chosen) == 3
  key
}

pub fn a_text_waits_out_an_outage_of_the_chosen_model_test() -> Nil {
  use world <- world
  let key = wait_through_two_refused_passes(world)
  much_later(world, key)
  assert wiki_collector.pass(world.hub) == Ok(1)
  assert support.count(world.chosen) == 1
  assert support.count(world.operator) == 0
  let assert Ok(operations) =
    usage_requests.operations(world.hub.database, "person/" <> world.person)
  let assert [paid] =
    list.filter(operations, fn(paid) { paid.actual_model != None })
  assert paid.model == studio
}

pub fn a_longer_outage_is_asked_about_less_often_test() -> Nil {
  use world <- world
  let key = wait_through_two_refused_passes(world)
  let assert Ok(pog.Returned(count: 1, ..)) =
    pog.query(
      "select 1 from wiki.evidence where scope = $1 and available_at > clock_timestamp() + interval '30 minutes'",
    )
    |> pog.parameter(pog.text("personal/" <> world.person))
    |> pog.execute(world.hub.database)
  much_later(world, key)
  assert wiki_collector.pass(world.hub) == Ok(1)
}

pub fn a_text_that_may_be_paid_for_is_not_sent_again_test() -> Nil {
  use world <- world
  choose(world, studio)
  // Every send is lost, only the first and the others are refused, or each
  // gets the page of a proxy in place of a refusal.
  let lost = fn(_) { models.Lost("timeout") }
  let lost_first = fn(id) {
    case string.contains(id, "/") {
      True -> overloaded(id)
      False -> models.Lost("timeout")
    }
  }
  let unproven = fn(_) { models.Unproven(503, models.NotAsked) }
  use failing <- list.each([lost, lost_first, unproven])
  say(world)
  assert wiki_collector.pass(down(world, failing)) == Ok(0)
  assert support.count(world.chosen) == 3
  later(world)
  assert wiki_collector.pass(world.hub) == Ok(0)
  assert support.count(world.chosen) == 0
  assert support.count(world.operator) == 0
}

pub fn an_outage_ends_the_wait_when_the_requests_of_the_key_are_spent_test() -> Nil {
  use world <- world
  choose(world, studio)
  say(world)
  let outage = down(world, overloaded)
  let assert [model] = outage.additional_models
  let outage =
    Context(..outage, additional_models: [
      model_setting.Model(..model, turn_request_limit: 3),
    ])
  assert wiki_collector.pass(outage) == Error(storage.Unavailable)
  let assert Ok(key) = process.receive(world.chosen, within: 0)
  assert support.count(world.chosen) == 2
  much_later(world, key)
  assert wiki_collector.pass(outage) == Ok(0)
  assert support.count(world.chosen) == 0
  later(world)
  assert wiki_collector.pass(world.hub) == Ok(0)
  assert support.count(world.chosen) == 0
  assert support.count(world.operator) == 0
}

pub fn an_unproven_send_left_in_flight_ends_the_wait_despite_later_refusals_test() -> Nil {
  use world <- world
  choose(world, studio)
  say(world)
  let crash = down(world, fn(_) { panic as "collector died during a send" })
  let assert Error(exception.Errored(_)) =
    exception.rescue(fn() { wiki_collector.pass(crash) })
  let assert Ok(key) = process.receive(world.chosen, within: 0)
  much_later(world, key)
  assert wiki_collector.pass(down(world, overloaded)) == Ok(0)
  assert support.count(world.chosen) == 3
  later(world)
  assert wiki_collection.claim(world.hub.database) == Ok(None)
  assert wiki_collector.pass(world.hub) == Ok(0)
  assert support.count(world.chosen) == 0
  assert support.count(world.operator) == 0
}

/// A hub that fixed the model of the next item and died before it finished.
fn start_and_die(world: World) -> Nil {
  let assert Ok(Some(job)) = wiki_collection.claim(world.hub.database)
  let assert Ok(wiki_route.Ask(_)) = wiki_route.choose(world.hub, job)
  later(world)
}

pub fn a_retry_keeps_the_model_of_the_first_start_test() -> Nil {
  use world <- world
  say(world)
  start_and_die(world)
  choose(world, studio)
  assert wiki_collector.pass(world.hub) == Ok(1)
  assert support.count(world.operator) == 1
  assert support.count(world.chosen) == 0
}

pub fn a_started_text_whose_model_is_gone_is_left_and_the_next_one_read_test() -> Nil {
  use world <- world
  choose(world, studio)
  say(world)
  start_and_die(world)
  // The operator took the model away and the person chose nothing.
  let assert Ok(_) =
    task_models.configure_purpose(
      world.hub.database,
      "person/" <> world.person,
      wiki_route.kind,
      None,
      support.fresh("clear"),
    )
  say(world)
  let without = Context(..world.hub, additional_models: [])
  assert wiki_collector.pass(without) == Ok(0)
  assert support.count(world.operator) == 0
  assert wiki_collector.pass(without) == Ok(1)
  assert support.count(world.operator) == 1
  assert support.count(world.chosen) == 0
  assert wiki_collection.claim(world.hub.database) == Ok(None)
}

pub fn a_team_and_a_hub_without_the_wiki_offer_no_such_choice_test() -> Nil {
  use world <- board.with_world
  let path = "/api/v1/teams/" <> world.team <> "/model-purposes"
  company_people.lead(world.database, world.admin, world.team, "local")
  let put = fn(path) {
    board.post(world, path, support.fresh("choose"), [
      #("purpose", json.string("extraction")),
      #("model", json.string(support.model)),
    ]).0
  }
  let assert #(200, team) = board.get(world, path)
  assert !string.contains(team, "\"purpose\":\"extraction\"")
  assert put(path) == 422
  let assert Ok(Nil) = wiki.switch(world.database, "installation", False)
  let assert #(200, own) = board.get(world, "/api/v1/model-purposes")
  assert !string.contains(own, "\"purpose\":\"extraction\"")
  assert put("/api/v1/model-purposes") == 422
}
